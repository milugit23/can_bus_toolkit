import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/usb/bus_router.dart';
import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:can_bus_toolkit/usb.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_usb_platform.dart';

void main() {
  late FakeUsbPlatform platform;

  setUp(() => UsbPlatform.instance = platform = FakeUsbPlatform());

  Future<UsbCanBus> open({
    CanConfig config = const CanConfig(),
    bool auto = false,
  }) => CanUsb.open(pcanDevice, config: config, autoReconnect: auto);

  group('open', () {
    test('passes device, config and auto-reconnect', () async {
      final bus = await open(
        config: const CanConfig(bitrate: CanBitrate.k250, listenOnly: true),
        auto: true,
      );
      expect(platform.opens.single, (
        '/dev/bus/usb/001/002',
        const CanConfig(bitrate: CanBitrate.k250, listenOnly: true),
        true,
      ));
      expect(bus.busId, 1);
      expect(bus.device, pcanDevice);
      expect(bus.autoReconnect, isTrue);
      expect(bus.capabilities.errorCounters, isTrue);
      expect(bus.currentState.state, CanBusState.connecting);
      expect(bus.toString(), contains('UsbCanBus(1, PEAK PCAN-USB, 250k'));
      await bus.close();
    });

    test('rejects unsupported options before calling native code', () async {
      await expectLater(
        CanUsb.open(slcanDevice, config: const CanConfig(loopback: true)),
        throwsA(isA<CanConfigException>()),
      );
      const noListen = UsbCanDevice(
        deviceName: 'x',
        vendorId: 1,
        productId: 1,
        adapterType: CanAdapterType.slcan,
        displayName: 'x',
        hasPermission: true,
      );
      // SLCAN supports listen-only, so this one reaches the platform.
      await (await CanUsb.open(
        noListen,
        config: const CanConfig(listenOnly: true),
      )).close();
      expect(platform.opens, hasLength(1));
    });

    test(
      'native errors propagate and release the stream subscription',
      () async {
        platform.openError = CanPermissionDeniedException('no');
        await expectLater(open(), throwsA(isA<CanPermissionDeniedException>()));
        expect(platform.listeners, 0);
      },
    );

    test('events that arrive before open returns are not lost', () async {
      platform.onOpen = (id) {
        platform
          ..pushState(id, const CanBusStatus(CanBusState.active))
          ..pushFrames(id, [
            CanFrame.standard(0x7E8, [1]).copyWith(direction: CanDirection.rx),
          ]);
      };
      final frames = <CanFrame>[];
      final bus = await open();
      bus.frames.listen(frames.add);
      await pumpEventQueue();
      expect(bus.currentState.state, CanBusState.active);
      expect(frames.single.id, 0x7E8);
      await bus.close();
    });
  });

  group('events', () {
    test('frames, states and statistics are routed by bus', () async {
      final a = await open();
      final b = await CanUsb.open(slcanDevice);
      final aFrames = <CanFrame>[];
      final bFrames = <CanFrame>[];
      final states = <CanBusStatus>[];
      final stats = <CanBusStatistics>[];
      a.frames.listen(aFrames.add);
      b.frames.listen(bFrames.add);
      a.state.listen(states.add);
      a.statistics.listen(stats.add);

      platform
        ..pushFrames(a.busId, [
          CanFrame.standard(0x100, [1]).copyWith(
            direction: CanDirection.rx,
            timestamp: const Duration(milliseconds: 5),
          ),
          CanFrame.standard(0x101, [2]),
        ])
        ..pushFrames(b.busId, [CanFrame.standard(0x200, [])])
        ..pushFrames(99, [CanFrame.standard(0x300, [])])
        ..pushState(a.busId, const CanBusStatus(CanBusState.active))
        ..pushState(a.busId, const CanBusStatus(CanBusState.active))
        ..pushState(
          a.busId,
          const CanBusStatus(
            CanBusState.errorPassive,
            errorCounters: CanErrorCounters(tx: 130, rx: 0),
          ),
        )
        ..pushStats(
          a.busId,
          const CanBusStatistics(
            interval: Duration(seconds: 1),
            framesPerSecond: 2,
          ),
        );
      await pumpEventQueue();

      expect(aFrames.map((f) => f.id), [0x100, 0x101]);
      expect(aFrames.map((f) => f.direction), [
        CanDirection.rx,
        CanDirection.tx,
      ]);
      expect(aFrames.first.timestamp, const Duration(milliseconds: 5));
      expect(bFrames.map((f) => f.id), [0x200]);
      expect(states.map((s) => s.state), [
        CanBusState.active,
        CanBusState.errorPassive,
      ]);
      expect(
        a.currentState.errorCounters,
        const CanErrorCounters(tx: 130, rx: 0),
      );
      expect(stats.single.framesPerSecond, 2);
      await a.close();
      await b.close();
      expect(platform.listeners, 0);
    });

    test('native disconnect closes the bus with the reason', () async {
      final bus = await open();
      final states = bus.state.toList();
      final framesDone = bus.frames.toList();
      platform.pushState(
        bus.busId,
        const CanBusStatus(CanBusState.disconnected, reason: 'device detached'),
      );
      await pumpEventQueue();
      expect(bus.isClosed, isTrue);
      expect(bus.currentState.reason, 'device detached');
      expect((await states).last.state, CanBusState.disconnected);
      expect(await framesDone, isEmpty);
      await expectLater(
        bus.send(CanFrame.standard(1, [])),
        throwsA(
          isA<CanDeviceDisconnectedException>().having(
            (e) => e.message,
            'message',
            contains('device detached'),
          ),
        ),
      );
      await bus.close();
      expect(platform.closes, isEmpty);
      // Late events for the closed bus are ignored.
      platform.pushFrames(bus.busId, [CanFrame.standard(1, [])]);
      await pumpEventQueue();
    });

    test('auto-reconnect keeps the bus open while connecting', () async {
      final bus = await open(auto: true);
      platform.pushState(
        bus.busId,
        const CanBusStatus(
          CanBusState.connecting,
          reason: 'device detached; waiting',
        ),
      );
      await pumpEventQueue();
      expect(bus.isClosed, isFalse);
      expect(bus.currentState.state, CanBusState.connecting);
      await bus.close();
    });
  });

  group('early frames', () {
    test('are buffered until the first listener and capped', () async {
      final bus = await open();
      platform.pushFrames(
        bus.busId,
        List.generate(200, (i) => CanFrame.standard(i, [])),
      );
      for (var i = 0; i < 5; i++) {
        platform.pushFrames(
          bus.busId,
          List.generate(200, (i) => CanFrame.standard(0x7FF, [])),
        );
      }
      await pumpEventQueue();
      final first = <CanFrame>[];
      bus.frames.listen(first.add);
      await pumpEventQueue();
      expect(first, hasLength(1024));
      expect(first.first.id, 0);
      platform.pushFrames(bus.busId, [CanFrame.standard(0x123, [])]);
      await pumpEventQueue();
      expect(first.last.id, 0x123);
      // A later second listener does not get a replay.
      final second = <CanFrame>[];
      bus.frames.listen(second.add);
      await pumpEventQueue();
      expect(second, isEmpty);
      await bus.close();
    });
  });

  group('send', () {
    test('forwards frames and maps native errors', () async {
      final bus = await open();
      await bus.send(CanFrame.standard(0x7DF, [2, 1, 0]));
      expect(platform.sent.single, (1, CanFrame.standard(0x7DF, [2, 1, 0])));
      platform.sendError = CanTimeoutException('full');
      await expectLater(
        bus.send(CanFrame.standard(1, [])),
        throwsA(isA<CanTimeoutException>()),
      );
      await expectLater(
        bus.send(CanFrame(id: 4, isError: true)),
        throwsA(isA<CanConfigException>()),
      );
      await bus.close();
    });

    test('listen-only buses cannot transmit', () async {
      final bus = await open(config: const CanConfig(listenOnly: true));
      await expectLater(
        bus.send(CanFrame.standard(1, [])),
        throwsA(isA<CanConfigException>()),
      );
      await expectLater(
        bus.sendPeriodic(CanFrame.standard(1, []), const Duration(seconds: 1)),
        throwsA(isA<CanConfigException>()),
      );
      expect(platform.sent, isEmpty);
      await bus.close();
    });
  });

  group('periodic', () {
    test('start, cancel, and stop with the bus', () async {
      final bus = await open();
      final task = await bus.sendPeriodic(
        CanFrame.standard(0x10, [1]),
        const Duration(milliseconds: 100),
      );
      expect(
        platform.periodicStarted.single.$4,
        const Duration(milliseconds: 100),
      );
      expect(task.isActive, isTrue);
      expect(task.frame.id, 0x10);
      expect(task.period, const Duration(milliseconds: 100));
      await task.cancel();
      await task.cancel();
      expect(platform.periodicStopped, [(1, 100)]);
      expect(task.isActive, isFalse);

      final second = await bus.sendPeriodic(
        CanFrame.standard(0x11, []),
        const Duration(seconds: 1),
      );
      await bus.close();
      expect(second.isActive, isFalse);
      await second.cancel();
      expect(platform.periodicStopped, hasLength(1));
    });

    test('validation and swallowed stop errors', () async {
      final bus = await open();
      await expectLater(
        bus.sendPeriodic(
          CanFrame.standard(1, []),
          const Duration(microseconds: 999),
        ),
        throwsA(isA<CanConfigException>()),
      );
      await expectLater(
        bus.sendPeriodic(
          CanFrame(id: 4, isError: true),
          const Duration(seconds: 1),
        ),
        throwsA(isA<CanConfigException>()),
      );
      final task = await bus.sendPeriodic(
        CanFrame.standard(1, []),
        const Duration(seconds: 1),
      );
      platform.closeError = CanBusClosedException('gone');
      await task.cancel();
      platform.closeError = null;
      await bus.close();
    });
  });

  group('filters', () {
    test('validated and forwarded', () async {
      final bus = await open();
      await bus.setFilters([const CanFilter(id: 0x7E8, mask: 0x7F8)]);
      expect(platform.filterCalls.single.$2, [
        const CanFilter(id: 0x7E8, mask: 0x7F8),
      ]);
      await expectLater(
        bus.setFilters([const CanFilter(id: 0x800, mask: 0x7FF)]),
        throwsA(isA<CanConfigException>()),
      );
      await bus.close();
    });
  });

  group('close', () {
    test('is idempotent and blocks further use', () async {
      final bus = await open();
      final states = bus.state.toList();
      final f1 = bus.close();
      final f2 = bus.close();
      expect(identical(f1, f2), isTrue);
      await f1;
      expect(platform.closes, [1]);
      expect(
        (await states).single,
        const CanBusStatus(CanBusState.disconnected, reason: 'closed'),
      );
      expect(bus.isClosed, isTrue);
      await expectLater(
        bus.send(CanFrame.standard(1, [])),
        throwsA(isA<CanBusClosedException>()),
      );
      await expectLater(
        bus.setFilters(const []),
        throwsA(isA<CanBusClosedException>()),
      );
      await expectLater(
        bus.sendPeriodic(CanFrame.standard(1, []), const Duration(seconds: 1)),
        throwsA(isA<CanBusClosedException>()),
      );
    });

    test('native close errors are swallowed', () async {
      final bus = await open();
      platform.closeError = CanBusClosedException('already gone');
      await bus.close();
      expect(bus.isClosed, isTrue);
    });

    test('events after close are ignored', () async {
      final bus = await open();
      final other = await open();
      await bus.close();
      platform
        ..pushFrames(bus.busId, [CanFrame.standard(1, [])])
        ..pushState(bus.busId, const CanBusStatus(CanBusState.active))
        ..pushStats(
          bus.busId,
          const CanBusStatistics(interval: Duration(seconds: 1)),
        );
      await pumpEventQueue();
      expect(bus.currentState.reason, 'closed');
      await other.close();
    });
  });

  group('router', () {
    test('pending events are bounded per bus and by bus count', () async {
      final router = BusRouter.of(platform)..ensureListening();
      for (var bus = 1000; bus < 1000 + BusRouter.maxPendingBuses + 2; bus++) {
        for (var i = 0; i < BusRouter.maxPendingPerBus + 5; i++) {
          platform.pushState(bus, const CanBusStatus(CanBusState.active));
        }
      }
      await pumpEventQueue();
      final got = <BusStateUpdate>[];
      final late = _Recorder(1000 + BusRouter.maxPendingBuses + 1, got);
      router.register(late);
      expect(got, hasLength(BusRouter.maxPendingPerBus));
      final dropped = _Recorder(1000, got);
      router.register(dropped);
      expect(got, hasLength(BusRouter.maxPendingPerBus));
      router
        ..unregister(late.busId)
        ..unregister(dropped.busId);
      expect(router.isListening, isFalse);
      expect(identical(BusRouter.of(platform), router), isTrue);
    });

    test('stream errors are ignored', () async {
      final bus = await open();
      platform.batchesCtl.addError(StateError('x'));
      platform.statesCtl.addError(StateError('x'));
      platform.statsCtl.addError(StateError('x'));
      await pumpEventQueue();
      expect(bus.isClosed, isFalse);
      await bus.close();
    });
  });

  group('background logging', () {
    test('forwards the request with defaults', () async {
      final path = await CanUsb.startBackgroundLogging(pcanDevice);
      expect(path, '/data/logs/can.log');
      final r = platform.loggingRequest!;
      expect(r.deviceName, pcanDevice.deviceName);
      expect(r.config, const CanConfig(listenOnly: true));
      expect(r.filters, isEmpty);
      expect(r.notificationTitle, 'CAN logging');
      expect(await CanUsb.stopBackgroundLogging(), '/data/logs/can.log');
      expect(await CanUsb.logDirectory(), '/data/logs');
      expect((await CanUsb.backgroundLoggingStatus()).isRunning, isFalse);
    });

    test('custom options and filter validation', () async {
      await CanUsb.startBackgroundLogging(
        pcanDevice,
        config: const CanConfig(bitrate: CanBitrate.k250),
        filters: [const CanFilter.exact(0x7E8)],
        fileName: 'trip.log',
        notificationTitle: 'Trip',
      );
      expect(platform.loggingRequest!.fileName, 'trip.log');
      expect(platform.loggingRequest!.filters, [const CanFilter.exact(0x7E8)]);
      await expectLater(
        CanUsb.startBackgroundLogging(
          pcanDevice,
          filters: [const CanFilter(id: 0x800, mask: 1)],
        ),
        throwsA(isA<CanConfigException>()),
      );
    });

    test('status value semantics', () {
      final t = DateTime(2026, 10, 17);
      final a = BackgroundLoggingStatus(
        isRunning: true,
        framesWritten: 5,
        filePath: '/x',
        startedAt: t,
      );
      final b = BackgroundLoggingStatus(
        isRunning: true,
        framesWritten: 5,
        filePath: '/x',
        startedAt: t,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.toString(), 'BackgroundLoggingStatus(running, 5 frames, /x)');
      expect(
        const BackgroundLoggingStatus(
          isRunning: false,
          framesWritten: 0,
        ).toString(),
        'BackgroundLoggingStatus(stopped)',
      );
    });
  });
}

class _Recorder implements RoutedBus {
  _Recorder(this.busId, this.states);

  @override
  final int busId;
  final List<BusStateUpdate> states;

  @override
  void onBatch(RawFrameBatch batch) {}

  @override
  void onState(BusStateUpdate update) => states.add(update);

  @override
  void onStatistics(BusStatisticsUpdate update) {}
}
