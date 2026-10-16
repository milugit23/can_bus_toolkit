import 'dart:typed_data';

/// Hex encoding helpers for CAN payloads.
///
/// ```dart
/// CanHex.encode([0xDE, 0xAD]);   // 'DE AD'
/// CanHex.decode('de ad be ef');  // [0xDE, 0xAD, 0xBE, 0xEF]
/// ```
abstract final class CanHex {
  static const _digits = '0123456789ABCDEF';

  /// Encodes [bytes] as upper-case hex, two digits per byte, joined by [separator].
  ///
  /// ```dart
  /// CanHex.encode([1, 0xAB], separator: ''); // '01AB'
  /// ```
  static String encode(List<int> bytes, {String separator = ' '}) {
    final buffer = StringBuffer();
    for (var i = 0; i < bytes.length; i++) {
      if (i > 0) buffer.write(separator);
      buffer.write(byte(bytes[i]));
    }
    return buffer.toString();
  }

  /// Formats a single byte as two upper-case hex digits.
  ///
  /// ```dart
  /// CanHex.byte(10); // '0A'
  /// ```
  static String byte(int value) {
    final v = value & 0xFF;
    return '${_digits[v >> 4]}${_digits[v & 0xF]}';
  }

  /// Decodes a hex string into bytes.
  ///
  /// Spaces, `.`, `:` and `-` between digits are ignored. A `0x` prefix is not
  /// accepted. Throws [FormatException] for odd digit counts or non-hex characters.
  ///
  /// ```dart
  /// CanHex.decode('01.02.03'); // [1, 2, 3]
  /// ```
  static Uint8List decode(String text) {
    final digits = text.replaceAll(RegExp(r'[\s.:\-]'), '');
    if (digits.length.isOdd) {
      throw FormatException('Odd number of hex digits', text);
    }
    final out = Uint8List(digits.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final hi = _nibble(digits.codeUnitAt(i * 2));
      final lo = _nibble(digits.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) {
        throw FormatException('Invalid hex digit', text);
      }
      out[i] = (hi << 4) | lo;
    }
    return out;
  }

  static int _nibble(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    return -1;
  }
}
