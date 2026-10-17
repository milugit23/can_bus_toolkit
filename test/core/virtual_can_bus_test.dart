import 'dart:async';

import 'package:can_bus_toolkit/core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late VirtualCanNetwork network;

  setUp(() => network = VirtualCanNetwork());
  tearDown(() => network.close());

  group('delivery', () {
    test(
      'frame sent on one bus arrives as rx on peers and tx on sender',
      () async {
        final a = network.createBus(name: 'a');
        final b = network.createBus(name: 'b');
        final c = network.createBus(name: 'c');
        final frame = CanFrame.standard(0x123, [1, 2]);

        final onA = a.frames.first;
        final onB = b.frames.first;
        final onC = c.frames.first;
        await a.send(frame);

        expect((await onA).direction, CanDirection.tx);
        expect(await onB, frame);
        expect((await onB).direction, CanDirection.rx);
        expect((await onC).direction, CanDirection.rx);
        expect(network.buses, hasLength(3));
      },
    );

    test('peer at another bitrate receives an error frame', () async {
      final a = network.createBus();
      final slow = network.createBus(
        config: const CanConfig(bitrate: CanBitrate.k250),
      );
      final got = slow.frames.first;
      await a.send(CanFrame.standard(1, []));
      final f = await got;
      expect(f.isError, isTrue);
      expect(f.direction, CanDirection.rx);
    });

    test('loopback echoes own frames as rx', () async {
      final bus = VirtualCanBus(config: const CanConfig(loopback: true));
      final frames = bus.frames.take(2).toList();
      await bus.send(CanFrame.standard(1, [9]));
      final got = await frames;
      expect(got.map((f) => f.direction), [CanDirection.tx, CanDirection.rx]);
      await bus.close();
    });

    test('inject delivers rx without a peer', () async {
      final bus = VirtualCanBus();
      final got = bus.frames.first;
      bus.inject(CanFrame.standard(0x7E8, [1]));
      expect((await got).direction, CanDirection.rx);
      await bus.close();
    });

    test('timestamps grow with elapsed time', () {
      fakeAsync((async) {
        final bus = network.createBus();
        final got = <CanFrame>[];
        bus.frames.listen(got.add);
        async.elapse(const Duration(milliseconds: 250));
        bus.inject(CanFrame.standard(1, []));
        async.flushMicrotasks();
        expect(got.single.timestamp, const Duration(milliseconds: 250));
        expect(bus.elapsed, const Duration(milliseconds: 250));
      });
    });
  });

  group('send rules', () {
    test('listen-only bus receives but cannot send', () async {
      final a = network.createBus();
      final quiet = network.createBus(
        config: const CanConfig(listenOnly: true),
      );
      expect(
        () => quiet.send(CanFrame.standard(1, [])),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => quiet.sendPeriodic(
          CanFrame.standard(1, []),
          const Duration(seconds: 1),
        ),
        throwsA(isA<CanConfigException>()),
      );
      final got = quiet.frames.first;
      await a.send(CanFrame.standard(2, []));
      expect((await got).id, 2);
    });

    test('error frames cannot be sent', () {
      final a = network.createBus();
      expect(
        () => a.send(CanFrame(id: 4, isError: true)),
        throwsA(isA<CanConfigException>()),
      );
    });

    test('send fails while bus-off', () {
      final a = network.createBus();
      a.setState(const CanBusStatus(CanBusState.busOff));
      expect(
        () => a.send(CanFrame.standard(1, [])),
        throwsA(isA<CanException>()),
      );
    });

    test(
      'requireAck: no acknowledging peer makes sender error-passive',
      () async {
        final net = VirtualCanNetwork(requireAck: true);
        final a = net.createBus();
        net.createBus(config: const CanConfig(listenOnly: true));
        final states = a.state.first;
        final echoes = <CanFrame>[];
        a.frames.listen(echoes.add);
        await a.send(CanFrame.standard(1, []));
        final s = await states;
        expect(s.state, CanBusState.errorPassive);
        expect(s.errorCounters, const CanErrorCounters(tx: 128, rx: 0));
        expect(echoes, isEmpty);

        final b = net.createBus();
        final got = b.frames.first;
        await a.send(CanFrame.standard(2, []));
        expect((await got).id, 2);
        await net.close();
      },
    );
  });

  group('filters', () {
    test('apply to rx only', () async {
      final a = network.createBus();
      final b = network.createBus();
      await b.setFilters([const CanFilter(id: 0x7E8, mask: 0x7F8)]);
      final got = b.frames.take(2).toList();
      await a.send(CanFrame.standard(0x100, []));
      await a.send(CanFrame.standard(0x7E9, []));
      await b.send(CanFrame.standard(0x200, []));
      final frames = await got;
      expect(frames.map((f) => f.id), [0x7E9, 0x200]);
    });

    test('invalid filter is rejected', () {
      final a = network.createBus();
      expect(
        () => a.setFilters([const CanFilter(id: 0x800, mask: 0x7FF)]),
        throwsA(isA<CanConfigException>()),
      );
    });
  });

  group('state', () {
    test('setState emits changes once, close emits disconnected', () async {
      final a = network.createBus();
      expect(a.currentState.state, CanBusState.active);
      final states = a.state.toList();
      a.setState(const CanBusStatus(CanBusState.errorWarning));
      a.setState(const CanBusStatus(CanBusState.errorWarning));
      await a.close();
      a.setState(const CanBusStatus(CanBusState.active));
      expect((await states).map((s) => s.state), [
        CanBusState.errorWarning,
        CanBusState.disconnected,
      ]);
      expect(a.currentState.state, CanBusState.disconnected);
    });
  });

  group('periodic', () {
    test('sends at the period until cancelled', () {
      fakeAsync((async) {
        final a = network.createBus();
        final b = network.createBus();
        final got = <CanFrame>[];
        b.frames.listen(got.add);
        late PeriodicTask task;
        a
            .sendPeriodic(
              CanFrame.standard(0x10, [1]),
              const Duration(milliseconds: 100),
            )
            .then((t) => task = t);
        async.flushMicrotasks();
        expect(task.isActive, isTrue);
        expect(task.period, const Duration(milliseconds: 100));
        expect(task.frame.id, 0x10);
        async.elapse(const Duration(milliseconds: 350));
        expect(got, hasLength(3));
        task.cancel();
        task.cancel();
        async.elapse(const Duration(seconds: 1));
        expect(got, hasLength(3));
        expect(task.isActive, isFalse);
      });
    });

    test('rejects periods below 1 ms', () {
      final a = network.createBus();
      expect(
        () => a.sendPeriodic(CanFrame.standard(1, []), Duration.zero),
        throwsA(isA<CanConfigException>()),
      );
    });

    test('tasks stop on close and survive send failures', () {
      fakeAsync((async) {
        final a = network.createBus();
        late PeriodicTask task;
        a
            .sendPeriodic(
              CanFrame.standard(1, []),
              const Duration(milliseconds: 10),
            )
            .then((t) => task = t);
        async.flushMicrotasks();
        a.setState(const CanBusStatus(CanBusState.busOff));
        async.elapse(const Duration(milliseconds: 30));
        expect(task.isActive, isTrue);
        a.close();
        async.flushMicrotasks();
        expect(task.isActive, isFalse);
      });
    });
  });

  group('statistics', () {
    test('emits per interval while listened to', () {
      fakeAsync((async) {
        final a = network.createBus();
        final b = network.createBus();
        final stats = <CanBusStatistics>[];
        final sub = b.statistics.listen(stats.add);
        for (var i = 0; i < 10; i++) {
          a.send(CanFrame.standard(0x100, List.filled(8, 0)));
        }
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 1));
        expect(stats, hasLength(1));
        expect(stats.single.framesPerSecond, 10);
        expect(stats.single.rxFrames, 10);
        expect(stats.single.perIdRate[CanId.standard(0x100)], 10);
        expect(stats.single.busLoadPercent, closeTo(1350 / 500000 * 100, 1e-9));
        async.elapse(const Duration(seconds: 1));
        expect(stats.last.framesPerSecond, 0);
        sub.cancel();
        async.elapse(const Duration(seconds: 3));
        expect(stats, hasLength(2));
      });
    });

    test('counts frames removed by filters', () {
      fakeAsync((async) {
        final a = network.createBus();
        final b = network.createBus();
        b.setFilters([const CanFilter.exact(0x1)]);
        final stats = <CanBusStatistics>[];
        final frames = <CanFrame>[];
        b.statistics.listen(stats.add);
        b.frames.listen(frames.add);
        a.send(CanFrame.standard(0x1, []));
        a.send(CanFrame.standard(0x2, []));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 1));
        expect(frames.map((f) => f.id), [0x1]);
        expect(stats.single.rxFrames, 2);
      });
    });

    test('interval is configurable', () {
      fakeAsync((async) {
        final a = network.createBus()
          ..statisticsInterval = const Duration(milliseconds: 100);
        final stats = <CanBusStatistics>[];
        a.statistics.listen(stats.add);
        async.elapse(const Duration(milliseconds: 350));
        expect(stats, hasLength(3));
        expect(stats.first.interval, const Duration(milliseconds: 100));
      });
    });
  });

  group('close', () {
    test('is idempotent and blocks further use', () async {
      final a = network.createBus();
      final done = a.frames.toList();
      final f1 = a.close();
      final f2 = a.close();
      expect(identical(f1, f2), isTrue);
      await f1;
      expect(await done, isEmpty);
      expect(a.isClosed, isTrue);
      expect(network.buses, isEmpty);
      expect(
        () => a.send(CanFrame.standard(1, [])),
        throwsA(isA<CanBusClosedException>()),
      );
      expect(
        () => a.sendPeriodic(
          CanFrame.standard(1, []),
          const Duration(seconds: 1),
        ),
        throwsA(isA<CanBusClosedException>()),
      );
      expect(
        () => a.setFilters(const []),
        throwsA(isA<CanBusClosedException>()),
      );
      expect(
        () => a.inject(CanFrame.standard(1, [])),
        throwsA(isA<CanBusClosedException>()),
      );
    });

    test('closed peers receive nothing', () async {
      final a = network.createBus();
      final b = network.createBus();
      await b.close();
      await a.send(CanFrame.standard(1, []));
      expect(b.isClosed, isTrue);
    });

    test('network close closes all buses', () async {
      final a = network.createBus();
      final b = network.createBus();
      await network.close();
      expect(a.isClosed && b.isClosed, isTrue);
      expect(a.name, 'vcan0');
      expect(a.config, const CanConfig());
      unawaited(Future<void>.value());
    });
  });
}
