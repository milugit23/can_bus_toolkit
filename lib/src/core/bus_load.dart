import 'can_bitrate.dart';
import 'can_frame.dart';

/// Bus-load estimation from frame bit lengths.
///
/// Bits per frame: SOF, arbitration, control, data, CRC with delimiter, ACK slot
/// and delimiter, 7 EOF bits and 3 IFS bits, giving `47 + 8n` (11-bit) and
/// `67 + 8n` (29-bit) for `n` data bytes. Stuff bits are estimated with the worst
/// case `floor((s - 1) / 4)` over the `s` stuffable bits (SOF to CRC), so the
/// result is deterministic and errs on the high side.
///
/// The same formula runs natively for USB buses.
///
/// ```dart
/// final bits = CanBusLoad.frameBits(CanFrame.standard(0x123, List.filled(8, 0)));
/// print(bits); // 135
/// ```
abstract final class CanBusLoad {
  /// Estimated on-wire bits for a frame with the given layout.
  ///
  /// ```dart
  /// CanBusLoad.bitsFor(isExtended: true, dataLength: 8); // 160
  /// ```
  static int bitsFor({required bool isExtended, required int dataLength}) {
    final dataBits = 8 * dataLength;
    final base = (isExtended ? 67 : 47) + dataBits;
    final stuffable = (isExtended ? 54 : 34) + dataBits;
    return base + (stuffable - 1) ~/ 4;
  }

  /// Estimated on-wire bits for [frame]. Remote frames have no data field;
  /// error frames are counted as a standard frame without data.
  ///
  /// ```dart
  /// CanBusLoad.frameBits(CanFrame.remote(0x7DF, dlc: 8)); // 55
  /// ```
  static int frameBits(CanFrame frame) {
    if (frame.isError) return bitsFor(isExtended: false, dataLength: 0);
    return bitsFor(
      isExtended: frame.isExtended,
      dataLength: frame.isRtr ? 0 : frame.data.length,
    );
  }

  /// Load in percent for [bits] transmitted during [window] at [bitrate],
  /// clamped to 0-100.
  ///
  /// ```dart
  /// CanBusLoad.percent(250000, CanBitrate.k500, const Duration(seconds: 1)); // 50.0
  /// ```
  static double percent(int bits, CanBitrate bitrate, Duration window) {
    if (window <= Duration.zero) return 0;
    final capacity = bitrate.bitsPerSecond * window.inMicroseconds / 1e6;
    final p = bits / capacity * 100;
    return p.clamp(0, 100).toDouble();
  }
}
