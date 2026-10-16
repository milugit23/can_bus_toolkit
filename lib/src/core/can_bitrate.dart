import 'exceptions.dart';

/// Classic CAN bitrates supported by the toolkit's adapters.
///
/// ```dart
/// const config = CanConfig(bitrate: CanBitrate.k250);
/// print(CanBitrate.k250.bitsPerSecond); // 250000
/// ```
enum CanBitrate {
  /// 10 kbit/s.
  k10(10000),

  /// 20 kbit/s.
  k20(20000),

  /// 50 kbit/s.
  k50(50000),

  /// 100 kbit/s.
  k100(100000),

  /// 125 kbit/s.
  k125(125000),

  /// 250 kbit/s (J1939, many trucks and some cars).
  k250(250000),

  /// 500 kbit/s (most passenger car OBD-II networks).
  k500(500000),

  /// 800 kbit/s.
  k800(800000),

  /// 1 Mbit/s.
  m1(1000000);

  const CanBitrate(this.bitsPerSecond);

  /// Bitrate in bits per second.
  final int bitsPerSecond;

  /// Returns the enum value for [bps]. Throws [CanConfigException] if unsupported.
  ///
  /// ```dart
  /// CanBitrate.fromBitsPerSecond(500000); // CanBitrate.k500
  /// ```
  static CanBitrate fromBitsPerSecond(int bps) {
    for (final b in values) {
      if (b.bitsPerSecond == bps) return b;
    }
    throw CanConfigException('Unsupported bitrate: $bps bit/s');
  }

  /// Short label such as `500k` or `1M`.
  ///
  /// ```dart
  /// CanBitrate.m1.label; // '1M'
  /// ```
  String get label => bitsPerSecond >= 1000000
      ? '${bitsPerSecond ~/ 1000000}M'
      : '${bitsPerSecond ~/ 1000}k';
}
