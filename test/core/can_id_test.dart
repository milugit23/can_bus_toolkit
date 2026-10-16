import 'package:can_bus_toolkit/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CanId', () {
    test('accepts boundary values', () {
      expect(CanId.standard(0).value, 0);
      expect(CanId.standard(0x7FF).value, 0x7FF);
      expect(CanId.extended(0x1FFFFFFF).isExtended, isTrue);
    });

    test('rejects out-of-range values', () {
      expect(() => CanId.standard(0x800), throwsA(isA<CanConfigException>()));
      expect(() => CanId.standard(-1), throwsA(isA<CanConfigException>()));
      expect(
        () => CanId.extended(0x20000000),
        throwsA(
          isA<CanConfigException>().having(
            (e) => e.message,
            'message',
            contains('29-bit'),
          ),
        ),
      );
    });

    test('hex pads to format width', () {
      expect(CanId.standard(0x12).hex, '012');
      expect(CanId.extended(0x123).hex, '00000123');
      expect(CanId.extended(0x123).toString(), '00000123');
    });

    test('equality distinguishes format', () {
      expect(CanId.standard(0x123), CanId(0x123));
      expect(CanId.standard(0x123), isNot(CanId.extended(0x123)));
      expect(CanId.standard(0x123).hashCode, CanId(0x123).hashCode);
    });

    test('sorts standard before extended, then by value', () {
      final ids = [CanId.extended(1), CanId.standard(0x7FF), CanId.standard(2)]
        ..sort();
      expect(ids, [
        CanId.standard(2),
        CanId.standard(0x7FF),
        CanId.extended(1),
      ]);
    });
  });
}
