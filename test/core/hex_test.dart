import 'package:can_bus_toolkit/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CanHex', () {
    test('encode uses upper case and separator', () {
      expect(CanHex.encode([0xDE, 0xAD, 0x01]), 'DE AD 01');
      expect(CanHex.encode([0xAB, 0xCD], separator: ''), 'ABCD');
      expect(CanHex.encode([]), '');
    });

    test('byte masks to 8 bits', () {
      expect(CanHex.byte(0x0A), '0A');
      expect(CanHex.byte(0x1FF), 'FF');
    });

    test('decode accepts separators and mixed case', () {
      expect(CanHex.decode('de ad.BE:ef-01'), [0xDE, 0xAD, 0xBE, 0xEF, 0x01]);
      expect(CanHex.decode(''), isEmpty);
    });

    test('decode rejects odd length and invalid digits', () {
      expect(() => CanHex.decode('ABC'), throwsFormatException);
      expect(() => CanHex.decode('ZZ'), throwsFormatException);
      expect(() => CanHex.decode('0x12'), throwsFormatException);
    });
  });
}
