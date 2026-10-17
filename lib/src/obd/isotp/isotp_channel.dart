import 'dart:async';
import 'dart:typed_data';

import '../../core/can_bus.dart';
import '../../core/can_frame.dart';
import '../../core/exceptions.dart';
import '../exceptions.dart';
import '../serial_lock.dart';
import 'isotp_frame.dart';
import 'isotp_options.dart';
import 'isotp_receiver.dart';

/// An ISO 15765-2 (ISO-TP) connection between two CAN IDs on any [CanBus].
///
/// Sends payloads of 1-4095 bytes as single frames or first frame plus consecutive
/// frames, honouring the receiver's flow control (block size, STmin, WAIT, overflow).
/// Receives payloads from [rxId] and answers first frames with flow control on
/// [txId]. Works with 11-bit and 29-bit IDs (normal addressing).
///
/// Dart timers have millisecond resolution, so an STmin of 100-900 us is rounded up
/// to 1 ms when sending (allowed: STmin is a minimum).
///
/// ```dart
/// final tp = IsoTpChannel(bus, txId: 0x7E0, rxId: 0x7E8);
/// final response = await tp.request(Uint8List.fromList([0x22, 0xF1, 0x90]));
/// await tp.close();
/// ```
final class IsoTpChannel {
  /// Creates a channel and starts listening on [bus].
  ///
  /// ```dart
  /// IsoTpChannel(bus, txId: 0x18DA10F1, rxId: 0x18DAF110, isExtended: true);
  /// ```
  IsoTpChannel(
    this.bus, {
    required this.txId,
    required this.rxId,
    this.isExtended = false,
    this.options = const IsoTpOptions(),
  }) {
    if (options.blockSize < 0 || options.blockSize > 0xFF) {
      throw CanConfigException('blockSize must be 0-255');
    }
    if (options.paddingByte < 0 || options.paddingByte > 0xFF) {
      throw CanConfigException('paddingByte must be 0-255');
    }
    _receiver = IsoTpReceiver(
      options: options,
      sendFlowControl: _sendFlowControl,
      onMessage: _onMessage,
      onError: _onError,
    );
    // The channel closes itself when the bus closes, so pending requests fail at once.
    _subscription = bus.frames.listen(
      _onFrame,
      onDone: () => unawaited(close()),
    );
  }

  /// Bus the channel runs on.
  final CanBus bus;

  /// CAN ID this node transmits on.
  final int txId;

  /// CAN ID this node receives from.
  final int rxId;

  /// Whether [txId] and [rxId] are 29-bit.
  final bool isExtended;

  /// Transport settings.
  final IsoTpOptions options;

  late final IsoTpReceiver _receiver;
  late final StreamSubscription<CanFrame> _subscription;
  final StreamController<Uint8List> _messages = StreamController.broadcast();
  final SerialLock _sendLock = SerialLock();
  final SerialLock _requestLock = SerialLock();
  Completer<List<int>>? _flowControl;
  final List<List<int>> _queuedFlowControl = [];
  bool _transmitting = false;
  Completer<Uint8List>? _response;
  final List<Uint8List> _unclaimed = [];
  bool _closed = false;

  /// Messages kept for [receive] when nobody was waiting.
  static const _maxUnclaimed = 8;

  /// Payloads received from [rxId] that were not consumed by [request].
  ///
  /// ```dart
  /// tp.messages.listen((p) => print('unsolicited: $p'));
  /// ```
  Stream<Uint8List> get messages => _messages.stream;

  /// Sends [payload] (1-4095 bytes). Completes after the last frame was sent.
  ///
  /// Throws [CanTimeoutException] if flow control does not arrive within N_Bs,
  /// [IsoTpException] on overflow or too many WAIT frames.
  ///
  /// ```dart
  /// await tp.send(Uint8List.fromList([0x3E, 0x00]));
  /// ```
  Future<void> send(Uint8List payload) {
    // Async so validation errors reach the returned future, not the caller's stack.
    return Future.sync(() {
      _checkOpen();
      final frames = IsoTpPci.segment(payload, options);
      return _sendLock.run(() => _transmit(frames));
    });
  }

  /// Sends [payload] and returns the next message received from [rxId]. Concurrent
  /// calls run one after another, so each gets its own response.
  ///
  /// ```dart
  /// final vin = await tp.request(Uint8List.fromList([0x09, 0x02]));
  /// ```
  Future<Uint8List> request(
    Uint8List payload, {
    Duration timeout = const Duration(seconds: 1),
  }) => _requestLock.run(() async {
    _checkOpen();
    _unclaimed.clear();
    final completer = _response = Completer<Uint8List>();
    // Errors delivered while still sending must not count as unhandled.
    completer.future.ignore();
    try {
      await send(payload);
      return await _waitForResponse(completer, timeout);
    } finally {
      if (identical(_response, completer)) _response = null;
    }
  });

  /// Returns the next received message: one that arrived since the last [request]
  /// while nobody was waiting, or the next one to arrive. Used by clients that wait
  /// again after an intermediate response (UDS "response pending").
  ///
  /// ```dart
  /// final next = await tp.receive(timeout: const Duration(seconds: 5));
  /// ```
  Future<Uint8List> receive({
    Duration timeout = const Duration(seconds: 1),
  }) async {
    _checkOpen();
    if (_unclaimed.isNotEmpty) return _unclaimed.removeAt(0);
    final completer = _response = Completer<Uint8List>();
    completer.future.ignore();
    try {
      return await _waitForResponse(completer, timeout);
    } finally {
      if (identical(_response, completer)) _response = null;
    }
  }

  /// Whether [close] was called or the bus closed.
  ///
  /// ```dart
  /// if (!tp.isClosed) await tp.send(payload);
  /// ```
  bool get isClosed => _closed;

  /// Stops listening. Pending operations fail with [CanBusClosedException]. Called
  /// automatically when the bus closes.
  ///
  /// ```dart
  /// await tp.close();
  /// ```
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _receiver.reset();
    // Fail waiters first; cancelling the bus subscription does not need to finish
    // before the channel counts as closed.
    final closed = CanBusClosedException('ISO-TP channel closed');
    final fc = _flowControl;
    if (fc != null && !fc.isCompleted) fc.completeError(closed);
    final r = _response;
    if (r != null && !r.isCompleted) r.completeError(closed);
    unawaited(_subscription.cancel());
    unawaited(_messages.close());
  }

  Future<Uint8List> _waitForResponse(
    Completer<Uint8List> completer,
    Duration timeout,
  ) => completer.future.timeout(
    timeout,
    onTimeout: () => throw CanTimeoutException(
      'No ISO-TP response from 0x${rxId.toRadixString(16)} within ${timeout.inMilliseconds} ms',
    ),
  );

  Future<void> _transmit(List<List<int>> frames) async {
    if (frames.length == 1) {
      await _sendRaw(frames.first);
      return;
    }
    _queuedFlowControl.clear();
    _transmitting = true;
    try {
      await _transmitMulti(frames);
    } finally {
      _transmitting = false;
      _queuedFlowControl.clear();
    }
  }

  Future<void> _transmitMulti(List<List<int>> frames) async {
    // Arm the flow control wait before sending the frame that triggers it, so a fast
    // receiver cannot answer before we listen.
    var pendingFc = _expectFlowControl();
    await _sendRaw(frames.first);
    var next = 1;
    while (next < frames.length) {
      var fc = await _awaitFlowControl(pendingFc);
      var waits = 0;
      while ((fc[0] & 0x0F) == IsoTpPci.fsWait) {
        if (++waits > options.maxWaitFrames) {
          throw IsoTpException(
            'More than ${options.maxWaitFrames} flow control WAIT frames',
          );
        }
        fc = await _awaitFlowControl(_expectFlowControl());
      }
      final status = fc[0] & 0x0F;
      if (status == IsoTpPci.fsOverflow) {
        throw IsoTpException('Receiver reported overflow');
      }
      if (status != IsoTpPci.fsContinue) {
        throw IsoTpException('Invalid flow status $status');
      }
      final blockSize = fc.length > 1 ? fc[1] : 0;
      var gap = IsoTpPci.decodeStMin(fc.length > 2 ? fc[2] : 0);
      if (gap > Duration.zero && gap < const Duration(milliseconds: 1)) {
        gap = const Duration(milliseconds: 1);
      }
      var sent = 0;
      while (next < frames.length && (blockSize == 0 || sent < blockSize)) {
        if (sent > 0 && gap > Duration.zero) await Future<void>.delayed(gap);
        _checkOpen();
        final last = next == frames.length - 1;
        final endsBlock = blockSize != 0 && sent == blockSize - 1;
        if (!last && endsBlock) {
          // A duplicate FC queued during the block must not start the next block.
          _queuedFlowControl.clear();
          pendingFc = _expectFlowControl();
        }
        await _sendRaw(frames[next]);
        next++;
        sent++;
      }
    }
  }

  Future<List<int>> _expectFlowControl() {
    // Flow control that arrived back-to-back (for example WAIT followed by CTS).
    if (_queuedFlowControl.isNotEmpty) {
      return Future.value(_queuedFlowControl.removeAt(0));
    }
    final completer = _flowControl = Completer<List<int>>();
    completer.future.ignore();
    return completer.future;
  }

  Future<List<int>> _awaitFlowControl(
    Future<List<int>> pending,
  ) => pending.timeout(
    options.nBs,
    onTimeout: () {
      _flowControl = null;
      throw CanTimeoutException(
        'ISO-TP N_Bs timeout: no flow control from 0x${rxId.toRadixString(16)}',
      );
    },
  );

  Future<void> _sendRaw(List<int> data) =>
      bus.send(CanFrame(id: txId, data: data, isExtended: isExtended));

  void _sendFlowControl(List<int> frame) {
    unawaited(
      _sendRaw(frame).catchError((Object e) {
        // Listen-only, closed or detached bus: abort the reception now instead of
        // reporting a misleading N_Cr timeout later.
        _receiver.reset();
        _onError(
          e is CanException
              ? e
              : CanException('Flow control send failed', cause: e),
        );
      }),
    );
  }

  void _onFrame(CanFrame f) {
    if (f.direction != CanDirection.rx || f.isError || f.isRtr) return;
    if (f.id != rxId || f.isExtended != isExtended || f.data.isEmpty) return;
    if (f.data[0] >> 4 == IsoTpPci.flowControl) {
      final fc = _flowControl;
      if (fc != null && !fc.isCompleted) {
        _flowControl = null;
        fc.complete(f.data);
      } else if (_transmitting && _queuedFlowControl.length < 16) {
        _queuedFlowControl.add(f.data);
      }
      return;
    }
    _receiver.handle(f.data);
  }

  void _onMessage(Uint8List payload) {
    final r = _response;
    if (r != null && !r.isCompleted) {
      _response = null;
      r.complete(payload);
    } else {
      _unclaimed.add(payload);
      if (_unclaimed.length > _maxUnclaimed) _unclaimed.removeAt(0);
      if (!_messages.isClosed) _messages.add(payload);
    }
  }

  void _onError(CanException e) {
    final r = _response;
    if (r != null && !r.isCompleted) {
      _response = null;
      r.completeError(e);
    } else if (!_messages.isClosed) {
      _messages.addError(e);
    }
  }

  void _checkOpen() {
    if (_closed) throw CanBusClosedException('ISO-TP channel closed');
  }
}
