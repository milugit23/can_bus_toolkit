import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'dbc_signal.dart';

/// Bit extraction and insertion for DBC signals.
///
/// Intel (`@1`): bit `n` is bit `n % 8` of byte `n ~/ 8`; the start bit is the LSB
/// and the signal grows to higher bit numbers. Motorola (`@0`): the start bit is the
/// MSB; moving towards the LSB goes down within a byte and continues at bit 7 of the
/// next byte (start bit numbering `byte * 8 + bit`).
@internal
abstract final class SignalCodec {
  static final Expando<List<int>> _positions = Expando();

  /// Bit positions of [s] from MSB to LSB (computed once per signal).
  static List<int> bitPositions(DbcSignal s) =>
      _positions[s] ??= _computePositions(s);

  static List<int> _computePositions(DbcSignal s) {
    final out = List<int>.filled(s.length, 0);
    if (s.byteOrder == DbcByteOrder.intel) {
      for (var k = 0; k < s.length; k++) {
        out[s.length - 1 - k] = s.startBit + k;
      }
    } else {
      var pos = s.startBit;
      for (var k = 0; k < s.length; k++) {
        out[k] = pos;
        pos = pos % 8 == 0 ? pos + 15 : pos - 1;
      }
    }
    return out;
  }

  /// Whether every bit of [s] lies inside [byteLength] bytes.
  static bool fits(DbcSignal s, int byteLength) {
    final max = byteLength * 8;
    return bitPositions(s).every((p) => p >= 0 && p < max);
  }

  /// Raw bits of [s] in [data] as an unsigned 64-bit pattern (Dart int).
  static int extractBits(DbcSignal s, List<int> data) {
    var v = 0;
    for (final p in bitPositions(s)) {
      v = (v << 1) | ((data[p >> 3] >> (p & 7)) & 1);
    }
    return v;
  }

  /// Writes the low [s.length] bits of [bits] into [data].
  static void insertBits(DbcSignal s, Uint8List data, int bits) {
    final positions = bitPositions(s);
    for (var k = 0; k < positions.length; k++) {
      final bit = (bits >> (positions.length - 1 - k)) & 1;
      final p = positions[k];
      if (bit == 1) {
        data[p >> 3] |= 1 << (p & 7);
      } else {
        data[p >> 3] &= ~(1 << (p & 7)) & 0xFF;
      }
    }
  }

  /// Raw value of [s]: sign-extended integer or IEEE float.
  static num decodeRaw(DbcSignal s, List<int> data) {
    final bits = extractBits(s, data);
    switch (s.valueType) {
      case DbcValueType.float32:
        return (ByteData(4)..setUint32(0, bits & 0xFFFFFFFF)).getFloat32(0);
      case DbcValueType.float64:
        return (ByteData(8)..setUint64(0, bits)).getFloat64(0);
      case DbcValueType.integer:
        if (s.isSigned && s.length < 64 && (bits >> (s.length - 1)) & 1 == 1) {
          return bits - (1 << s.length);
        }
        if (!s.isSigned && s.length == 64 && bits < 0) {
          return BigInt.from(bits).toUnsigned(64).toDouble();
        }
        return bits;
    }
  }

  /// Bit pattern for a raw value (integer, or IEEE value for float signals).
  static int encodeRaw(DbcSignal s, num raw) {
    switch (s.valueType) {
      case DbcValueType.float32:
        return (ByteData(4)..setFloat32(0, raw.toDouble())).getUint32(0);
      case DbcValueType.float64:
        return (ByteData(8)..setFloat64(0, raw.toDouble())).getUint64(0);
      case DbcValueType.integer:
        final v = raw.toInt();
        checkRawRange(v, s.length, isSigned: s.isSigned, name: s.name);
        return s.length == 64 ? v : v & ((1 << s.length) - 1);
    }
  }

  /// Throws [RangeError] if [raw] does not fit in [length] bits.
  static void checkRawRange(
    int raw,
    int length, {
    required bool isSigned,
    required String name,
  }) {
    if (length >= 64) return;
    final min = isSigned ? -(1 << (length - 1)) : 0;
    final max = isSigned ? (1 << (length - 1)) - 1 : (1 << length) - 1;
    if (raw < min || raw > max) {
      throw RangeError(
        '$name: raw value $raw does not fit in $length bits ($min..$max)',
      );
    }
  }
}
