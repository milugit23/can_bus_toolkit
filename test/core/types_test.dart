import 'package:can_bus_toolkit/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CanBitrate', () {
    test('bits per second and lookup', () {
      expect(CanBitrate.k500.bitsPerSecond, 500000);
      expect(CanBitrate.fromBitsPerSecond(10000), CanBitrate.k10);
      expect(CanBitrate.fromBitsPerSecond(1000000), CanBitrate.m1);
      expect(
        () => CanBitrate.fromBitsPerSecond(33333),
        throwsA(isA<CanConfigException>()),
      );
      expect(CanBitrate.values, hasLength(9));
    });

    test('labels', () {
      expect(CanBitrate.k125.label, '125k');
      expect(CanBitrate.m1.label, '1M');
    });
  });

  group('CanConfig', () {
    test('defaults, copyWith, equality, toString', () {
      const c = CanConfig();
      expect(c.bitrate, CanBitrate.k500);
      expect(c.listenOnly, isFalse);
      expect(c.loopback, isFalse);
      final l = c.copyWith(
        listenOnly: true,
        loopback: true,
        bitrate: CanBitrate.k250,
      );
      expect(
        l,
        const CanConfig(
          bitrate: CanBitrate.k250,
          listenOnly: true,
          loopback: true,
        ),
      );
      expect(l.hashCode, l.copyWith().hashCode);
      expect(l, isNot(c));
      expect(c.toString(), 'CanConfig(500k)');
      expect(l.toString(), 'CanConfig(250k, listen-only, loopback)');
    });
  });

  group('CanBusStatus', () {
    test('isOnline per state', () {
      final online = {
        for (final s in CanBusState.values) s: CanBusStatus(s).isOnline,
      };
      expect(online, {
        CanBusState.connecting: false,
        CanBusState.active: true,
        CanBusState.errorWarning: true,
        CanBusState.errorPassive: true,
        CanBusState.busOff: false,
        CanBusState.disconnected: false,
      });
    });

    test('equality and toString', () {
      const a = CanBusStatus(
        CanBusState.errorPassive,
        errorCounters: CanErrorCounters(tx: 128, rx: 3),
        reason: 'no ACK',
      );
      const b = CanBusStatus(
        CanBusState.errorPassive,
        errorCounters: CanErrorCounters(tx: 128, rx: 3),
        reason: 'no ACK',
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(const CanBusStatus(CanBusState.errorPassive)));
      expect(a.toString(), 'CanBusStatus(errorPassive, TEC=128 REC=3, no ACK)');
      expect(
        const CanBusStatus(CanBusState.active).toString(),
        'CanBusStatus(active)',
      );
      expect(
        const CanErrorCounters(tx: 1, rx: 2).hashCode,
        const CanErrorCounters(tx: 1, rx: 2).hashCode,
      );
    });
  });

  group('CanFilter', () {
    test('id/mask matching', () {
      const f = CanFilter(id: 0x7E8, mask: 0x7F8);
      expect(f.matches(CanFrame.standard(0x7E8, [])), isTrue);
      expect(f.matches(CanFrame.standard(0x7EF, [])), isTrue);
      expect(f.matches(CanFrame.standard(0x7F0, [])), isFalse);
      expect(f.matches(CanFrame.extended(0x7E8, [])), isFalse);
    });

    test('exact filters', () {
      const s = CanFilter.exact(0x123);
      expect(s.mask, 0x7FF);
      const e = CanFilter.exact(0x18DAF110, isExtended: true);
      expect(e.mask, 0x1FFFFFFF);
      expect(e.matches(CanFrame.extended(0x18DAF110, [])), isTrue);
      expect(e.matches(CanFrame.extended(0x18DAF111, [])), isFalse);
    });

    test('error frames always pass; empty list accepts all', () {
      const f = CanFilter.exact(0x1);
      expect(f.matches(CanFrame(id: 4, isError: true)), isTrue);
      expect(CanFilter.matchesAny(const [], CanFrame.standard(5, [])), isTrue);
      expect(
        CanFilter.matchesAny(const [
          CanFilter.exact(1),
          CanFilter.exact(5),
        ], CanFrame.standard(5, [])),
        isTrue,
      );
      expect(
        CanFilter.matchesAny(const [f], CanFrame.standard(5, [])),
        isFalse,
      );
    });

    test('validate, equality, toString', () {
      expect(
        () => const CanFilter(id: 0x800, mask: 0x7FF).validate(),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => const CanFilter(id: 0, mask: 0xFFF).validate(),
        throwsA(isA<CanConfigException>()),
      );
      const CanFilter(id: 0x7E8, mask: 0x7F8).validate();
      expect(const CanFilter.exact(1), const CanFilter(id: 1, mask: 0x7FF));
      expect(
        const CanFilter.exact(1).hashCode,
        const CanFilter(id: 1, mask: 0x7FF).hashCode,
      );
      expect(
        const CanFilter(id: 0x7E8, mask: 0x7F8).toString(),
        'CanFilter(7E8/7F8)',
      );
    });
  });

  group('CanBusStatistics', () {
    test('defaults and toString', () {
      const s = CanBusStatistics(
        interval: Duration(seconds: 1),
        framesPerSecond: 12.34,
        busLoadPercent: 5,
      );
      expect(s.perIdRate, isEmpty);
      expect(s.droppedFrames, 0);
      expect(s.toString(), contains('12.3 fps'));
      expect(s.toString(), contains('5.0 %'));
    });
  });

  group('exceptions', () {
    test('toString includes type, message and cause', () {
      expect(CanException('boom').toString(), 'CanException: boom');
      expect(
        CanTimeoutException('late', cause: 'x').toString(),
        'CanTimeoutException: late (x)',
      );
      final all = <CanException>[
        CanPermissionDeniedException('a'),
        CanDeviceDisconnectedException('b'),
        CanConfigException('c'),
        CanBusClosedException('d'),
      ];
      for (final e in all) {
        expect(e, isA<CanException>());
        expect(e.toString(), startsWith(e.runtimeType.toString()));
      }
    });
  });
}
