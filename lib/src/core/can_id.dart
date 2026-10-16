import 'package:meta/meta.dart';

import 'exceptions.dart';

/// A CAN arbitration ID together with its format (11-bit or 29-bit).
///
/// Use it as a map key where standard and extended IDs with the same numeric value
/// must stay apart, for example in per-ID statistics or a trace view.
///
/// ```dart
/// final rpm = CanId.standard(0x7E8);
/// final j1939 = CanId.extended(0x18FEF100);
/// print(rpm.hex); // '7E8'
/// ```
@immutable
final class CanId implements Comparable<CanId> {
  /// Creates an ID. Throws [CanConfigException] if [value] is out of range for the
  /// format.
  ///
  /// ```dart
  /// CanId(0x123);                      // standard
  /// CanId(0x123, isExtended: true);    // extended
  /// ```
  CanId(this.value, {this.isExtended = false}) {
    validate(value, isExtended: isExtended);
  }

  /// Creates an 11-bit ID.
  ///
  /// ```dart
  /// CanId.standard(0x7DF);
  /// ```
  factory CanId.standard(int value) => CanId(value);

  /// Creates a 29-bit ID.
  ///
  /// ```dart
  /// CanId.extended(0x18DB33F1);
  /// ```
  factory CanId.extended(int value) => CanId(value, isExtended: true);

  /// Largest 11-bit ID (0x7FF).
  ///
  /// ```dart
  /// assert(0x7E8 <= CanId.maxStandard);
  /// ```
  static const int maxStandard = 0x7FF;

  /// Largest 29-bit ID (0x1FFFFFFF).
  ///
  /// ```dart
  /// assert(0x18DAF110 <= CanId.maxExtended);
  /// ```
  static const int maxExtended = 0x1FFFFFFF;

  /// Throws [CanConfigException] if [value] is not a valid ID for the format.
  ///
  /// ```dart
  /// CanId.validate(0x800); // throws: exceeds 0x7FF
  /// ```
  static void validate(int value, {required bool isExtended}) {
    final max = isExtended ? maxExtended : maxStandard;
    if (value < 0 || value > max) {
      final kind = isExtended ? '29-bit' : '11-bit';
      throw CanConfigException(
        'CAN ID 0x${value.toRadixString(16).toUpperCase()} is out of range for '
        '$kind (max 0x${max.toRadixString(16).toUpperCase()})',
      );
    }
  }

  /// Numeric ID value without flag bits.
  final int value;

  /// True for a 29-bit ID.
  final bool isExtended;

  /// Upper-case hex: 3 digits for standard IDs, 8 for extended IDs.
  ///
  /// ```dart
  /// CanId.extended(0x123).hex; // '00000123'
  /// ```
  String get hex => formatHex(value, isExtended: isExtended);

  /// Formats an ID like candump: 3 hex digits (standard) or 8 (extended).
  ///
  /// ```dart
  /// CanId.formatHex(0x12, isExtended: false); // '012'
  /// ```
  static String formatHex(int value, {required bool isExtended}) =>
      value.toRadixString(16).toUpperCase().padLeft(isExtended ? 8 : 3, '0');

  /// Orders standard IDs before extended ones, then by value.
  ///
  /// ```dart
  /// final sorted = ids.toList()..sort();
  /// ```
  @override
  int compareTo(CanId other) {
    if (isExtended != other.isExtended) return isExtended ? 1 : -1;
    return value.compareTo(other.value);
  }

  @override
  bool operator ==(Object other) =>
      other is CanId && other.value == value && other.isExtended == isExtended;

  @override
  int get hashCode => Object.hash(value, isExtended);

  @override
  String toString() => hex;
}
