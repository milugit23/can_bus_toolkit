import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../core/exceptions.dart';
import '../exceptions.dart';
import 'isotp_frame.dart';
import 'isotp_options.dart';

/// Reassembles ISO-TP messages from one sender and sends flow control.
///
/// Malformed frames are ignored. A new single or first frame aborts a reception in
/// progress (ISO 15765-2 6.7.3). Sequence errors and N_Cr timeouts are reported to
/// [onError] and reset the receiver.
@internal
final class IsoTpReceiver {
  /// Creates a receiver.
  IsoTpReceiver({
    required this.options,
    required this.sendFlowControl,
    required this.onMessage,
    required this.onError,
  });

  /// Transport settings (block size and STmin requested from the sender).
  final IsoTpOptions options;

  /// Sends a flow control frame body.
  final void Function(List<int> frame) sendFlowControl;

  /// Receives completed payloads.
  final void Function(Uint8List payload) onMessage;

  /// Receives transport errors.
  final void Function(CanException error) onError;

  Uint8List? _buffer;
  int _received = 0;
  int _expectedSn = 1;
  int _blockCount = 0;
  Timer? _timer;

  /// Whether a multi-frame message is being received.
  bool get isReceiving => _buffer != null;

  /// Processes the data bytes of one received CAN frame.
  void handle(List<int> data) {
    if (data.isEmpty) return;
    switch (data[0] >> 4) {
      case IsoTpPci.single:
        final len = data[0] & 0x0F;
        if (len == 0 || len > 7 || len > data.length - 1) return;
        _reset();
        onMessage(Uint8List.fromList(data.sublist(1, 1 + len)));
      case IsoTpPci.first:
        if (data.length < 8) return;
        final len = ((data[0] & 0x0F) << 8) | data[1];
        if (len < 8) return;
        _reset();
        final buffer = _buffer = Uint8List(len);
        buffer.setRange(0, 6, data, 2);
        _received = 6;
        _expectedSn = 1;
        _blockCount = 0;
        _sendContinue();
      case IsoTpPci.consecutive:
        final buffer = _buffer;
        if (buffer == null) return;
        final sn = data[0] & 0x0F;
        if (sn != _expectedSn) {
          _reset();
          onError(
            IsoTpException(
              'Consecutive frame $sn received, expected $_expectedSn',
            ),
          );
          return;
        }
        final take = (buffer.length - _received).clamp(0, data.length - 1);
        buffer.setRange(_received, _received + take, data, 1);
        _received += take;
        _expectedSn = (_expectedSn + 1) & 0x0F;
        if (_received >= buffer.length) {
          _reset();
          onMessage(buffer);
          return;
        }
        if (options.blockSize > 0 && ++_blockCount >= options.blockSize) {
          _blockCount = 0;
          _sendContinue();
        } else {
          _startTimer();
        }
      default:
        return;
    }
  }

  /// Aborts any reception in progress.
  void reset() => _reset();

  void _sendContinue() {
    sendFlowControl(
      IsoTpPci.flowControlFrame(
        IsoTpPci.fsContinue,
        options.blockSize,
        IsoTpPci.encodeStMin(options.stMin),
        options,
      ),
    );
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer(options.nCr, () {
      _buffer = null;
      onError(
        CanTimeoutException(
          'ISO-TP N_Cr timeout: no consecutive frame within ${options.nCr.inMilliseconds} ms',
        ),
      );
    });
  }

  void _reset() {
    _timer?.cancel();
    _timer = null;
    _buffer = null;
  }
}
