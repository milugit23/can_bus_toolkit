import 'package:meta/meta.dart';

import 'signal_codec.dart';

/// Bit order of a DBC signal.
///
/// ```dart
/// signal.byteOrder == DbcByteOrder.intel; // `@1` in the DBC file
/// ```
enum DbcByteOrder {
  /// Little endian (`@1`). The start bit is the least significant bit.
  intel,

  /// Big endian (`@0`). The start bit is the most significant bit, in the DBC
  /// "sawtooth" bit numbering.
  motorola,
}

/// How the raw bits of a signal are interpreted.
///
/// ```dart
/// if (signal.valueType == DbcValueType.float32) print('IEEE float');
/// ```
enum DbcValueType {
  /// Integer (`+` unsigned or `-` signed).
  integer,

  /// IEEE 754 single precision (`SIG_VALTYPE_ ... : 1`), 32 bits.
  float32,

  /// IEEE 754 double precision (`SIG_VALTYPE_ ... : 2`), 64 bits.
  float64,
}

/// Multiplexing role of a signal.
///
/// ```dart
/// switch (signal.multiplexing) {
///   case DbcMultiplexed(:final value): print('only when mux == $value');
///   case DbcMultiplexor(): print('selects the branch');
///   case DbcNotMultiplexed(): print('always present');
/// }
/// ```
sealed class DbcMultiplexing {
  const DbcMultiplexing();
}

/// The signal is always present.
///
/// ```dart
/// const DbcNotMultiplexed();
/// ```
final class DbcNotMultiplexed extends DbcMultiplexing {
  /// Creates the role.
  const DbcNotMultiplexed();

  @override
  bool operator ==(Object other) => other is DbcNotMultiplexed;

  @override
  int get hashCode => 0;
}

/// The signal (`M`) selects which multiplexed signals are present.
///
/// ```dart
/// const DbcMultiplexor();
/// ```
final class DbcMultiplexor extends DbcMultiplexing {
  /// Creates the role.
  const DbcMultiplexor();

  @override
  bool operator ==(Object other) => other is DbcMultiplexor;

  @override
  int get hashCode => 1;
}

/// The signal (`mN`) is present only when the multiplexor equals [value].
///
/// ```dart
/// const DbcMultiplexed(3);
/// ```
final class DbcMultiplexed extends DbcMultiplexing {
  /// Creates the role for multiplexor value [value].
  const DbcMultiplexed(this.value);

  /// Multiplexor value that selects this signal.
  final int value;

  @override
  bool operator ==(Object other) =>
      other is DbcMultiplexed && other.value == value;

  @override
  int get hashCode => Object.hash(2, value);
}

/// A signal definition (`SG_`).
///
/// ```dart
/// final rpm = db.messageByName('EngineData')!.signal('EngineSpeed')!;
/// print('${rpm.factor} ${rpm.unit}');
/// ```
@immutable
final class DbcSignal {
  /// Creates a signal. Normally produced by `DbcDatabase.parse`.
  ///
  /// ```dart
  /// const DbcSignal(name: 'Speed', startBit: 0, length: 16,
  ///     byteOrder: DbcByteOrder.intel, isSigned: false, factor: 0.01, offset: 0,
  ///     minimum: 0, maximum: 655.35, unit: 'km/h');
  /// ```
  const DbcSignal({
    required this.name,
    required this.startBit,
    required this.length,
    required this.byteOrder,
    required this.isSigned,
    required this.factor,
    required this.offset,
    required this.minimum,
    required this.maximum,
    required this.unit,
    this.receivers = const [],
    this.multiplexing = const DbcNotMultiplexed(),
    this.valueType = DbcValueType.integer,
    this.valueTable = const {},
    this.comment,
    this.attributes = const {},
  });

  /// Signal name.
  final String name;

  /// Start bit as written in the DBC file (see [DbcByteOrder]).
  final int startBit;

  /// Length in bits (1-64).
  final int length;

  /// Bit order.
  final DbcByteOrder byteOrder;

  /// Two's complement signed integer.
  final bool isSigned;

  /// Scale: physical = raw * factor + offset.
  final double factor;

  /// Offset: physical = raw * factor + offset.
  final double offset;

  /// Minimum physical value from the file.
  final double minimum;

  /// Maximum physical value from the file. min == max == 0 means unspecified.
  final double maximum;

  /// Unit, possibly empty.
  final String unit;

  /// Receiving nodes.
  final List<String> receivers;

  /// Multiplexing role.
  final DbcMultiplexing multiplexing;

  /// Integer or IEEE float.
  final DbcValueType valueType;

  /// Value descriptions from `VAL_`, raw value to text.
  final Map<int, String> valueTable;

  /// Comment from `CM_ SG_`.
  final String? comment;

  /// Attribute assignments from `BA_ ... SG_`, raw text.
  final Map<String, String> attributes;

  /// Whether [minimum] and [maximum] define a range (not both zero).
  bool get hasRange => minimum != 0 || maximum != 0;

  /// Physical value of a raw value.
  ///
  /// ```dart
  /// signal.rawToPhysical(6904); // 1726.0 for factor 0.25
  /// ```
  double rawToPhysical(num raw) => raw * factor + offset;

  /// Raw integer for a physical value, rounded to the nearest step. Throws
  /// [RangeError] if it does not fit in [length] bits or lies outside a defined
  /// [minimum]..[maximum] range (with half a step of tolerance).
  ///
  /// ```dart
  /// signal.physicalToRaw(1726); // 6904 for factor 0.25
  /// ```
  int physicalToRaw(num physical) {
    if (valueType != DbcValueType.integer) {
      throw StateError('$name is a float signal; use the frame encoder');
    }
    if (hasRange) {
      final tolerance = factor.abs() / 2;
      if (physical < minimum - tolerance || physical > maximum + tolerance) {
        throw RangeError('$name: $physical is outside $minimum..$maximum');
      }
    }
    final raw = ((physical - offset) / factor).round();
    SignalCodec.checkRawRange(raw, length, isSigned: isSigned, name: name);
    return raw;
  }

  @override
  String toString() =>
      'DbcSignal($name: $startBit|$length@${byteOrder == DbcByteOrder.intel ? 1 : 0}'
      '${isSigned ? '-' : '+'} ($factor,$offset) "$unit")';
}
