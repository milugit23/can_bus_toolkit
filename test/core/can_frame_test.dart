import 'package:can_bus_toolkit/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CanFrame construction', () {
    test('standard and extended factories', () {
      final s = CanFrame.standard(0x7DF, [2, 1, 0]);
      expect(s.isExtended, isFalse);
      expect(s.dlc, 3);
      expect(s.direction, CanDirection.tx);
      expect(s.timestamp, Duration.zero);
      final e = CanFrame.extended(0x18DB33F1, [1]);
      expect(e.isExtended, isTrue);
      expect(e.canId, CanId.extended(0x18DB33F1));
    });

    test('validates ID range per format', () {
      expect(
        () => CanFrame.standard(0x800, []),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => CanFrame.extended(0x20000000, []),
        throwsA(isA<CanConfigException>()),
      );
      expect(CanFrame.extended(0x1FFFFFFF, []).id, 0x1FFFFFFF);
    });

    test('validates data', () {
      expect(
        () => CanFrame.standard(1, List.filled(9, 0)),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => CanFrame.standard(1, [256]),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => CanFrame.standard(1, [-1]),
        throwsA(isA<CanConfigException>()),
      );
    });

    test('data is an unmodifiable copy', () {
      final source = [1, 2, 3];
      final frame = CanFrame.standard(1, source);
      source[0] = 9;
      expect(frame.data[0], 1);
      expect(() => frame.data[0] = 5, throwsUnsupportedError);
    });

    test('remote frames have DLC but no data', () {
      final r = CanFrame.remote(0x123, dlc: 8);
      expect(r.isRtr, isTrue);
      expect(r.dlc, 8);
      expect(r.data, isEmpty);
      expect(
        () => CanFrame(id: 1, isRtr: true, data: [1]),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => CanFrame.remote(1, dlc: 9),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => CanFrame.remote(1, dlc: -1),
        throwsA(isA<CanConfigException>()),
      );
    });

    test('data frame DLC must match data length', () {
      expect(
        () => CanFrame(id: 1, data: [1, 2], dlc: 3),
        throwsA(isA<CanConfigException>()),
      );
    });

    test('error frames allow 29-bit class values regardless of format', () {
      final e = CanFrame(id: 0x1FFFFFFF, isError: true);
      expect(e.idHex, '1FFFFFFF');
      expect(
        () => CanFrame(id: 0x20000000, isError: true),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => CanFrame(id: -1, isError: true),
        throwsA(isA<CanConfigException>()),
      );
    });
  });

  group('CanFrame formatting', () {
    test('hex helpers', () {
      final f = CanFrame.standard(0x7E8, [0x04, 0x41]);
      expect(f.idHex, '7E8');
      expect(f.dataHex, '04 41');
      expect(CanFrame.extended(0x10, []).idHex, '00000010');
    });

    test('toString is candump style', () {
      expect(
        CanFrame.standard(0x123, [0xDE, 0xAD, 0xBE, 0xEF]).toString(),
        '123   [4]  DE AD BE EF',
      );
      expect(CanFrame.standard(0x1, []).toString(), '001   [0]');
      expect(
        CanFrame.remote(0x1, dlc: 2).toString(),
        '001   [2]  remote request',
      );
      expect(
        CanFrame(id: 4, isError: true, data: [0, 4]).toString(),
        '00000004   [2]  00 04  ERRORFRAME',
      );
    });

    test('toCandumpString', () {
      expect(
        CanFrame.standard(0x123, [0xDE, 0xAD]).toCandumpString(),
        '123#DEAD',
      );
      expect(CanFrame.extended(0x18DAF110, []).toCandumpString(), '18DAF110#');
      expect(CanFrame.remote(0x123).toCandumpString(), '123#R');
      expect(CanFrame.remote(0x123, dlc: 4).toCandumpString(), '123#R4');
      expect(
        CanFrame(id: 0x4, isError: true, data: [0, 4]).toCandumpString(),
        '20000004#0004',
      );
    });
  });

  group('CanFrame.parse', () {
    test('standard, extended and separators', () {
      expect(
        CanFrame.parse('123#DEADBEEF'),
        CanFrame.standard(0x123, [0xDE, 0xAD, 0xBE, 0xEF]),
      );
      expect(
        CanFrame.parse('18DAF110#02.10.03'),
        CanFrame.extended(0x18DAF110, [2, 0x10, 3]),
      );
      expect(CanFrame.parse('7DF#'), CanFrame.standard(0x7DF, []));
    });

    test('remote frames', () {
      expect(CanFrame.parse('123#R'), CanFrame.remote(0x123));
      expect(CanFrame.parse('123#r8'), CanFrame.remote(0x123, dlc: 8));
      expect(
        CanFrame.parse('00000123#R2'),
        CanFrame.remote(0x123, dlc: 2, isExtended: true),
      );
    });

    test('error frames', () {
      final e = CanFrame.parse('20000004#0004000000000000');
      expect(e.isError, isTrue);
      expect(e.id, 4);
      expect(e.isExtended, isFalse);
      expect(e.toCandumpString(), '20000004#0004000000000000');
    });

    test('round trips through toCandumpString', () {
      for (final f in [
        CanFrame.standard(0, []),
        CanFrame.standard(0x7FF, List.filled(8, 0xFF)),
        CanFrame.extended(0x1FFFFFFF, [1, 2, 3]),
        CanFrame.remote(0x55, dlc: 3),
      ]) {
        expect(CanFrame.parse(f.toCandumpString()), f);
      }
    });

    test('rejects malformed text', () {
      for (final text in [
        '123DEAD',
        '12#00',
        '1234#00',
        'XYZ#00',
        '123#ABC',
        '123##1DEAD',
        '123#R12',
        '123#RX',
        '123#001122334455667788',
        '800#00',
        'C0000000#00',
      ]) {
        expect(() => CanFrame.parse(text), throwsFormatException, reason: text);
      }
    });
  });

  group('CanFrame equality and copyWith', () {
    test('ignores timestamp and direction', () {
      final a = CanFrame.standard(1, [1]);
      final b = a.copyWith(
        timestamp: const Duration(seconds: 1),
        direction: CanDirection.rx,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(b.direction, CanDirection.rx);
      expect(b.timestamp, const Duration(seconds: 1));
    });

    test('differs on id, format, flags, data', () {
      final a = CanFrame.standard(1, [1]);
      expect(a, isNot(CanFrame.standard(2, [1])));
      expect(a, isNot(CanFrame.extended(1, [1])));
      expect(a, isNot(CanFrame.standard(1, [2])));
      expect(a, isNot(CanFrame.standard(1, [1, 0])));
      expect(CanFrame.remote(1, dlc: 1), isNot(CanFrame.remote(1, dlc: 2)));
      expect(a, isNot(CanFrame(id: 1, data: [1], isError: true)));
      expect(a == Object(), isFalse);
    });

    test('copyWith keeps remote DLC and replaces fields', () {
      final r = CanFrame.remote(1, dlc: 5).copyWith(id: 2);
      expect(r.dlc, 5);
      expect(r.id, 2);
      final d = CanFrame.standard(1, [1, 2]).copyWith(data: [3]);
      expect(d.dlc, 1);
      expect(
        CanFrame.standard(
          1,
          [],
        ).copyWith(isExtended: true, id: 0x1000).isExtended,
        isTrue,
      );
      expect(CanFrame.standard(1, [1]).copyWith(isError: true).isError, isTrue);
      expect(CanFrame.standard(1, []).copyWith(isRtr: true, dlc: 2).dlc, 2);
    });
  });
}
