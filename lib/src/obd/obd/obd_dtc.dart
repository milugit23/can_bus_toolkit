import 'package:meta/meta.dart';

/// Diagnostic trouble code system, from the two top bits of the code.
///
/// ```dart
/// Dtc(0x0301).system; // DtcSystem.powertrain
/// ```
enum DtcSystem {
  /// P codes.
  powertrain('P'),

  /// C codes.
  chassis('C'),

  /// B codes.
  body('B'),

  /// U codes.
  network('U');

  const DtcSystem(this.letter);

  /// Code letter.
  final String letter;
}

/// A two-byte OBD-II (SAE J2012) diagnostic trouble code.
///
/// ```dart
/// final dtc = Dtc(0x0301);
/// print(dtc.code); // 'P0301'
/// ```
@immutable
final class Dtc {
  /// Creates a DTC from its 16-bit wire value.
  ///
  /// ```dart
  /// Dtc(0xC100).code; // 'U0100'
  /// ```
  const Dtc(this.raw);

  /// Parses a code such as `P0301`. Throws [FormatException] for invalid text.
  ///
  /// ```dart
  /// Dtc.parse('U0100').raw; // 0xC100
  /// ```
  factory Dtc.parse(String code) {
    final m = RegExp(
      r'^([PCBU])([0-3])([0-9A-Fa-f]{3})$',
    ).firstMatch(code.trim());
    if (m == null) throw FormatException('Invalid DTC', code);
    final system = 'PCBU'.indexOf(m.group(1)!);
    return Dtc(
      (system << 14) |
          (int.parse(m.group(2)!) << 12) |
          int.parse(m.group(3)!, radix: 16),
    );
  }

  /// 16-bit wire value.
  final int raw;

  /// System from the top two bits.
  DtcSystem get system => DtcSystem.values[(raw >> 14) & 0x3];

  /// Five-character code, for example `P0420`.
  String get code =>
      '${system.letter}${(raw >> 12) & 0x3}'
      '${(raw & 0xFFF).toRadixString(16).toUpperCase().padLeft(3, '0')}';

  @override
  bool operator ==(Object other) => other is Dtc && other.raw == raw;

  @override
  int get hashCode => raw.hashCode;

  @override
  String toString() => code;
}
