import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:meta/meta.dart';

import '../../core/can_bitrate.dart';
import '../../core/can_bus.dart';
import '../../core/can_frame.dart';
import '../../core/exceptions.dart';
import '../exceptions.dart';
import '../isotp/isotp_frame.dart';
import '../isotp/isotp_options.dart';
import '../isotp/isotp_receiver.dart';
import '../serial_lock.dart';
import 'obd_addressing.dart';
import 'obd_dtc.dart';
import 'obd_pids.dart';
import 'obd_responses.dart';

/// Result of [ObdClient.autoDetect].
///
/// ```dart
/// final d = await ObdClient.autoDetect(openBus);
/// if (d != null) print('${d.bitrate.label} ${d.addressing.name} ECUs: ${d.ecus}');
/// ```
@immutable
final class ObdDetection {
  /// Creates a detection result.
  ///
  /// ```dart
  /// ObdDetection(bitrate: CanBitrate.k500, addressing: ObdAddressing.standard11Bit,
  ///     bus: bus, ecus: {0x7E8});
  /// ```
  const ObdDetection({
    required this.bitrate,
    required this.addressing,
    required this.bus,
    required this.ecus,
  });

  /// Bitrate the vehicle answered on.
  final CanBitrate bitrate;

  /// Addressing the vehicle answered with.
  final ObdAddressing addressing;

  /// The open bus (normal mode) at [bitrate]. The caller owns it and must close it.
  final CanBus bus;

  /// Responding CAN IDs.
  final Set<int> ecus;
}

/// OBD-II (SAE J1979 / ISO 15765-4) client on any [CanBus].
///
/// Requests are sent to the functional address; every ECU that answers within
/// [responseTimeout] is collected (plus [collectWindow] after the first answer), and
/// results are grouped by responding CAN ID. Multi-frame responses (VIN, DTC lists)
/// are reassembled per ECU with flow control sent to that ECU's physical address.
/// Requests run one at a time.
///
/// Reading is safe. Only [clearDtcs] changes vehicle state and needs
/// `allowWrites: true`.
///
/// Connect in listen-only mode first to confirm the bitrate, or use [autoDetect],
/// which probes listen-only before it transmits.
///
/// ```dart
/// final obd = ObdClient(bus);
/// final rpm = await obd.readPid(0x0C);
/// print(rpm.first); // Engine speed: 1726 rpm
/// await obd.close();
/// ```
final class ObdClient {
  /// Creates a client and starts listening on [bus].
  ///
  /// ```dart
  /// final obd = ObdClient(bus, addressing: ObdAddressing.extended29Bit);
  /// ```
  ObdClient(
    this.bus, {
    this.addressing = ObdAddressing.standard11Bit,
    this.responseTimeout = const Duration(milliseconds: 1000),
    this.collectWindow = const Duration(milliseconds: 100),
    this.responsePendingTimeout = const Duration(milliseconds: 5000),
    this.isoTp = const IsoTpOptions(),
    this.allowWrites = false,
    this.maxResponsePending = 20,
  }) {
    _subscription = bus.frames.listen(
      _onFrame,
      onDone: () => unawaited(close()),
    );
  }

  /// Bus the client runs on.
  final CanBus bus;

  /// 11-bit or 29-bit addressing.
  final ObdAddressing addressing;

  /// Time to wait for the first response.
  final Duration responseTimeout;

  /// Extra time to collect answers from other ECUs after the first one.
  final Duration collectWindow;

  /// Time to wait after an ECU reports "response pending" (NRC 0x78).
  final Duration responsePendingTimeout;

  /// ISO-TP settings for multi-frame responses (padding, block size, N_Cr).
  final IsoTpOptions isoTp;

  /// Whether [clearDtcs] is allowed.
  final bool allowWrites;

  /// "Response pending" (NRC 0x78) answers accepted per request before the request
  /// ends; protects against an ECU that keeps answering 0x78.
  final int maxResponsePending;

  /// Whether [close] was called or the bus closed.
  ///
  /// ```dart
  /// if (!obd.isClosed) await obd.readPid(0x0C);
  /// ```
  bool get isClosed => _closed;

  late final StreamSubscription<CanFrame> _subscription;
  final Map<int, IsoTpReceiver> _receivers = {};
  final SerialLock _lock = SerialLock();
  _Query? _current;
  bool _closed = false;

  /// Tries 500 kbit/s and 250 kbit/s with 11-bit and 29-bit addressing and returns
  /// the first combination a vehicle answers on, or null.
  ///
  /// [openBus] opens the adapter at a bitrate; the helper calls it once per attempt
  /// and closes every bus it does not return. Each bitrate is first opened
  /// listen-only for [listenWindow]: a bitrate that only produces error frames is
  /// skipped without transmitting. Bitrates with valid traffic are tried first, then
  /// silent ones (gateways that keep the OBD port quiet).
  ///
  /// Transmitting at the wrong bitrate on a live vehicle network causes error frames
  /// until the adapter goes error-passive; the listen-only probe avoids that in the
  /// common case.
  ///
  /// ```dart
  /// final d = await ObdClient.autoDetect(
  ///   (bitrate, {required listenOnly}) => CanUsb.open(device,
  ///       config: CanConfig(bitrate: bitrate, listenOnly: listenOnly)),
  /// );
  /// ```
  static Future<ObdDetection?> autoDetect(
    Future<CanBus> Function(CanBitrate bitrate, {required bool listenOnly})
    openBus, {
    List<CanBitrate> bitrates = const [CanBitrate.k500, CanBitrate.k250],
    Duration listenWindow = const Duration(milliseconds: 300),
    Duration attemptTimeout = const Duration(milliseconds: 500),
    IsoTpOptions isoTp = const IsoTpOptions(),
  }) async {
    final withTraffic = <CanBitrate>[];
    final silent = <CanBitrate>[];
    for (final bitrate in bitrates) {
      final probe = await openBus(bitrate, listenOnly: true);
      var valid = 0;
      var errors = 0;
      final sub = probe.frames.listen((f) => f.isError ? errors++ : valid++);
      await Future<void>.delayed(listenWindow);
      unawaited(sub.cancel());
      await probe.close();
      if (valid > 0) {
        withTraffic.add(bitrate);
      } else if (errors == 0) {
        silent.add(bitrate);
      }
    }
    for (final bitrate in [...withTraffic, ...silent]) {
      final bus = await openBus(bitrate, listenOnly: false);
      var keep = false;
      try {
        for (final addressing in ObdAddressing.values) {
          final client = ObdClient(
            bus,
            addressing: addressing,
            responseTimeout: attemptTimeout,
            isoTp: isoTp,
          );
          try {
            final r = await client.readPid(0x00);
            keep = true;
            return ObdDetection(
              bitrate: bitrate,
              addressing: addressing,
              bus: bus,
              ecus: r.byEcu.keys.toSet(),
            );
          } on CanTimeoutException {
            // Nothing answered with this addressing.
          } finally {
            await client.close();
          }
        }
      } finally {
        // Any failure (bus-off, detach, config) must not leave the adapter open.
        if (!keep) await bus.close();
      }
    }
    return null;
  }

  /// Supported mode 01 PIDs per ECU, walking the 0x00, 0x20, ... 0xC0 bitmaps while
  /// an ECU reports the next range as supported. Range PIDs themselves are omitted.
  ///
  /// ```dart
  /// final supported = (await obd.supportedPids()).first ?? {};
  /// ```
  Future<ObdEcuResponses<Set<int>>> supportedPids() async {
    final result = <int, Set<int>>{};
    var wanted = <int>{};
    for (final range in ObdPids.supportedPidRanges) {
      if (range != 0 && wanted.isEmpty) break;
      final Map<int, Uint8List> answers;
      try {
        answers = await _query(
          [0x01, range],
          _pidMatcher(0x41, range),
          'PID 0x00',
        );
      } on CanTimeoutException {
        if (range == 0) rethrow;
        break;
      }
      final next = <int>{};
      for (final e in answers.entries) {
        if (range != 0 && !wanted.contains(e.key)) continue;
        if (e.value.length < 6) continue;
        final pids = ObdPids.supportedFromBitmap(range, e.value.sublist(2, 6));
        final set = result.putIfAbsent(e.key, () => <int>{});
        set.addAll(pids.where((p) => !_isRangePid(p)));
        if (pids.contains(range + 0x20)) next.add(e.key);
      }
      wanted = next;
    }
    return ObdEcuResponses(_sorted(result));
  }

  /// Reads one mode 01 PID from every ECU that supports it.
  ///
  /// ```dart
  /// final speed = (await obd.readPid(0x0D)).first; // Vehicle speed: 42 km/h
  /// ```
  Future<ObdEcuResponses<ObdPidValue>> readPid(int pid) async {
    _checkPid(pid);
    final answers = await _query(
      [0x01, pid],
      _pidMatcher(0x41, pid),
      'PID 0x${_hex(pid)}',
    );
    return ObdEcuResponses(
      _sorted({
        for (final e in answers.entries)
          e.key: ObdPids.decode(pid, e.value.sublist(2)),
      }),
    );
  }

  /// Reads [pids] repeatedly, one request per PID, waiting [interval] between rounds.
  /// PIDs that no ECU answers are skipped in that round. Cancel the subscription to
  /// stop.
  ///
  /// ```dart
  /// final sub = obd.poll([0x0C, 0x0D, 0x05]).listen((s) => print(s.value));
  /// ```
  Stream<ObdPidSample> poll(
    List<int> pids, {
    Duration interval = const Duration(milliseconds: 500),
  }) {
    pids.forEach(_checkPid);
    return _poll(List.of(pids), interval);
  }

  Stream<ObdPidSample> _poll(List<int> pids, Duration interval) async* {
    while (!_closed) {
      for (final pid in pids) {
        final ObdEcuResponses<ObdPidValue> r;
        try {
          r = await readPid(pid);
        } on CanTimeoutException {
          continue;
        }
        final now = clock.now();
        for (final e in r.byEcu.entries) {
          yield ObdPidSample(ecu: e.key, value: e.value, time: now);
        }
      }
      await Future<void>.delayed(interval);
    }
  }

  /// Reads a PID from freeze frame [frame] (mode 02).
  ///
  /// ```dart
  /// final rpmAtFault = (await obd.readFreezeFrame(0x0C)).first;
  /// ```
  Future<ObdEcuResponses<ObdPidValue>> readFreezeFrame(
    int pid, {
    int frame = 0,
  }) async {
    _checkPid(pid);
    if (frame < 0 || frame > 0xFF) throw ArgumentError.value(frame, 'frame');
    final answers = await _query(
      [0x02, pid, frame],
      (p) => p.length >= 3 && p[0] == 0x42 && p[1] == pid && p[2] == frame,
      'freeze frame PID 0x${_hex(pid)}',
    );
    return ObdEcuResponses(
      _sorted({
        for (final e in answers.entries)
          e.key: ObdPids.decode(pid, e.value.sublist(3)),
      }),
    );
  }

  /// Stored (confirmed) DTCs, mode 03.
  ///
  /// ```dart
  /// for (final dtc in (await obd.readStoredDtcs()).first ?? []) print(dtc.code);
  /// ```
  Future<ObdEcuResponses<List<Dtc>>> readStoredDtcs() => _readDtcs(0x03);

  /// Pending DTCs (detected in the current or last drive cycle), mode 07.
  ///
  /// ```dart
  /// final pending = await obd.readPendingDtcs();
  /// ```
  Future<ObdEcuResponses<List<Dtc>>> readPendingDtcs() => _readDtcs(0x07);

  /// Permanent DTCs (cannot be cleared with mode 04), mode 0A.
  ///
  /// ```dart
  /// final permanent = await obd.readPermanentDtcs();
  /// ```
  Future<ObdEcuResponses<List<Dtc>>> readPermanentDtcs() => _readDtcs(0x0A);

  /// Clears DTCs, freeze frames and readiness monitors (mode 04).
  ///
  /// **Warning:** this changes the vehicle state. Readiness monitors reset, which can
  /// fail an emissions inspection until the vehicle has completed its drive cycles.
  /// Only use with the engine off and ignition on, and only if you understand the
  /// consequences. Requires `allowWrites: true`.
  ///
  /// ```dart
  /// final obd = ObdClient(bus, allowWrites: true);
  /// await obd.clearDtcs();
  /// ```
  Future<ObdEcuResponses<bool>> clearDtcs() async {
    if (!allowWrites) {
      throw CanWriteNotAllowedException(
        'clearDtcs (mode 04) needs ObdClient(allowWrites: true)',
      );
    }
    final answers = await _query(
      [0x04],
      (p) => p.isNotEmpty && p[0] == 0x44,
      'mode 04',
    );
    return ObdEcuResponses(_sorted({for (final id in answers.keys) id: true}));
  }

  /// Vehicle identification number (mode 09 PID 02).
  ///
  /// ```dart
  /// print((await obd.readVin()).first); // TESTVIN0000000001
  /// ```
  Future<ObdEcuResponses<String>> readVin() async {
    final answers = await _query([0x09, 0x02], _mode09Matcher(0x02), 'VIN');
    return ObdEcuResponses(
      _sorted({for (final e in answers.entries) e.key: _vinFrom(e.value)}),
    );
  }

  /// Calibration IDs (mode 09 PID 04), up to 16 characters each.
  ///
  /// ```dart
  /// final cals = (await obd.readCalibrationIds()).first;
  /// ```
  Future<ObdEcuResponses<List<String>>> readCalibrationIds() async {
    final answers = await _query(
      [0x09, 0x04],
      _mode09Matcher(0x04),
      'calibration IDs',
    );
    return ObdEcuResponses(
      _sorted({
        for (final e in answers.entries)
          e.key: _chunks(e.value.sublist(3), 16).map(_ascii).toList(),
      }),
    );
  }

  /// ECU name (mode 09 PID 0A), for example `ECM-EngineControl`.
  ///
  /// ```dart
  /// final name = (await obd.readEcuName()).first;
  /// ```
  Future<ObdEcuResponses<String>> readEcuName() async {
    final answers = await _query(
      [0x09, 0x0A],
      _mode09Matcher(0x0A),
      'ECU name',
    );
    return ObdEcuResponses(
      _sorted({
        for (final e in answers.entries) e.key: _ascii(e.value.sublist(3)),
      }),
    );
  }

  /// Stops listening. Pending requests fail with [CanBusClosedException].
  ///
  /// ```dart
  /// await obd.close();
  /// ```
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final r in _receivers.values) {
      r.reset();
    }
    _current?.fail(CanBusClosedException('ObdClient closed'));
    unawaited(_subscription.cancel());
  }

  Future<ObdEcuResponses<List<Dtc>>> _readDtcs(int mode) async {
    final answers = await _query(
      [mode],
      (p) => p.isNotEmpty && p[0] == mode + 0x40,
      'mode ${_hex(mode)}',
    );
    return ObdEcuResponses(
      _sorted({for (final e in answers.entries) e.key: _dtcsFrom(e.value)}),
    );
  }

  Future<Map<int, Uint8List>> _query(
    List<int> request,
    bool Function(Uint8List) match,
    String what,
  ) {
    if (_closed) return Future.error(CanBusClosedException('ObdClient closed'));
    return _lock.run(() async {
      if (_closed) throw CanBusClosedException('ObdClient closed');
      final q = _current = _Query(
        sid: request[0],
        match: match,
        responseTimeout: responseTimeout,
        collectWindow: collectWindow,
        pendingTimeout: responsePendingTimeout,
        maxPending: maxResponsePending,
        hardStop: isoTp.nCr,
        isReceiving: () => _receivers.values.any((r) => r.isReceiving),
      );
      try {
        await bus.send(
          CanFrame(
            id: addressing.functionalRequestId,
            data: IsoTpPci.pad([request.length, ...request], isoTp),
            isExtended: addressing.isExtended,
          ),
        );
        final answers = await q.result;
        if (answers.isEmpty) {
          throw CanTimeoutException('No ECU responded to $what');
        }
        return answers;
      } finally {
        q.cancel();
        if (identical(_current, q)) _current = null;
        for (final r in _receivers.values) {
          r.reset();
        }
      }
    });
  }

  void _onFrame(CanFrame f) {
    // Idle: do not answer other testers' multi-frame responses with flow control.
    if (_current == null) return;
    if (f.direction != CanDirection.rx || f.isError || f.isRtr) return;
    if (f.isExtended != addressing.isExtended ||
        !addressing.isResponseId(f.id)) {
      return;
    }
    final ecu = f.id;
    final receiver = _receivers.putIfAbsent(
      ecu,
      () => IsoTpReceiver(
        options: isoTp,
        sendFlowControl: (fc) => unawaited(
          bus
              .send(
                CanFrame(
                  id: addressing.physicalRequestId(ecu),
                  data: fc,
                  isExtended: addressing.isExtended,
                ),
              )
              .catchError((Object _) {}),
        ),
        onMessage: (p) => _current?.onPayload(ecu, p),
        onError: (_) => _current?.onReceiverIdle(),
      ),
    );
    receiver.handle(f.data);
  }

  static bool Function(Uint8List) _pidMatcher(int sid, int pid) =>
      (p) => p.length >= 2 && p[0] == sid && p[1] == pid;

  /// Mode 09 answers carry SID, info type and at least one more byte.
  static bool Function(Uint8List) _mode09Matcher(int infoType) =>
      (p) => p.length >= 3 && p[0] == 0x49 && p[1] == infoType;

  static bool _isRangePid(int pid) => pid % 0x20 == 0;

  static void _checkPid(int pid) {
    if (pid < 0 || pid > 0xFF) {
      throw ArgumentError.value(pid, 'pid', 'must be 0-255');
    }
  }

  static Map<int, T> _sorted<T>(Map<int, T> m) {
    final keys = m.keys.toList()..sort();
    return Map.unmodifiable({for (final k in keys) k: m[k] as T});
  }

  static List<Dtc> _dtcsFrom(Uint8List p) {
    // ISO 15765-4: <SID+40> <count> <DTC hi lo>...; tolerate a missing count byte.
    final hasCount = p.length >= 2 && p[1] * 2 == p.length - 2;
    final start = hasCount || (p.length - 1).isOdd ? 2 : 1;
    final out = <Dtc>[];
    for (var i = start; i + 1 < p.length; i += 2) {
      final raw = (p[i] << 8) | p[i + 1];
      if (raw != 0) out.add(Dtc(raw));
    }
    return out;
  }

  static String _vinFrom(Uint8List p) {
    // 49 02 <items=01> <17 ASCII>; some ECUs omit the item count or pad with zeros.
    final body = p.length == 19 ? p.sublist(2) : p.sublist(3);
    final text = _ascii(body);
    return text.length > 17 ? text.substring(text.length - 17) : text;
  }

  static String _ascii(List<int> bytes) =>
      String.fromCharCodes(bytes.where((b) => b >= 0x20 && b < 0x7F)).trim();

  static Iterable<List<int>> _chunks(List<int> data, int size) sync* {
    for (var i = 0; i + size <= data.length; i += size) {
      yield data.sublist(i, i + size);
    }
  }

  static String _hex(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');
}

/// One outstanding functional request.
final class _Query {
  _Query({
    required this.sid,
    required this.match,
    required Duration responseTimeout,
    required this.collectWindow,
    required this.pendingTimeout,
    required this.maxPending,
    required this.hardStop,
    required this.isReceiving,
  }) {
    _completer.future.ignore();
    _deadline = Timer(responseTimeout, _onDeadline);
  }

  final int sid;
  final bool Function(Uint8List) match;
  final Duration collectWindow;
  final Duration pendingTimeout;
  final int maxPending;
  final Duration hardStop;
  final bool Function() isReceiving;
  final Map<int, Uint8List> _answers = {};
  final Completer<Map<int, Uint8List>> _completer = Completer();
  Timer? _deadline;
  Timer? _collect;
  Timer? _hardStop;
  bool _finishing = false;
  int _pendingCount = 0;

  Future<Map<int, Uint8List>> get result => _completer.future;

  void onPayload(int ecu, Uint8List p) {
    if (_completer.isCompleted) return;
    if (p.length >= 3 && p[0] == 0x7F && p[1] == sid) {
      if (p[2] == 0x78 && ++_pendingCount <= maxPending) {
        // Response pending: give this ECU more time and wait for it again.
        _collect?.cancel();
        _collect = null;
        _deadline?.cancel();
        _hardStop?.cancel();
        _hardStop = null;
        _finishing = false;
        _deadline = Timer(pendingTimeout, _onDeadline);
        return;
      }
    } else if (match(p)) {
      _answers[ecu] = p;
      _collect ??= Timer(collectWindow, _onDeadline);
    }
    if (_finishing) _tryFinish();
  }

  void onReceiverIdle() {
    if (_finishing) _tryFinish();
  }

  void fail(Object error) {
    cancel();
    if (!_completer.isCompleted) _completer.completeError(error);
  }

  void cancel() {
    _deadline?.cancel();
    _collect?.cancel();
    _hardStop?.cancel();
  }

  void _onDeadline() {
    _finishing = true;
    _tryFinish();
  }

  void _tryFinish({bool force = false}) {
    if (_completer.isCompleted) return;
    // Let a multi-frame response that is still arriving complete, but never wait
    // longer than one N_Cr period past the deadline.
    if (!force && isReceiving()) {
      _hardStop ??= Timer(hardStop, () => _tryFinish(force: true));
      return;
    }
    cancel();
    _completer.complete(Map.of(_answers));
  }
}
