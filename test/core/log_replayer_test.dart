import 'package:can_bus_toolkit/core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

List<CandumpRecord> _records(List<int> offsetsMs, {int firstId = 0x100}) {
  final base = DateTime.utc(2026);
  return [
    for (var i = 0; i < offsetsMs.length; i++)
      CandumpRecord(
        timestamp: base.add(Duration(milliseconds: offsetsMs[i])),
        interface: 'can0',
        frame: CanFrame.standard(firstId + i, [i]),
      ),
  ];
}

void main() {
  late VirtualCanNetwork network;
  late VirtualCanBus out;
  late VirtualCanBus monitor;
  late List<(Duration, CanFrame)> seen;

  void setUpBuses(FakeAsync async) {
    network = VirtualCanNetwork();
    out = network.createBus(name: 'replay');
    monitor = network.createBus(name: 'monitor');
    seen = [];
    monitor.frames.listen((f) => seen.add((async.elapsed, f)));
  }

  test('keeps original timing', () {
    fakeAsync((async) {
      setUpBuses(async);
      final replayer = CanLogReplayer(
        bus: out,
        records: _records([0, 100, 250]),
      );
      var done = false;
      replayer.start().then((_) => done = true);
      async.elapse(const Duration(milliseconds: 99));
      expect(seen, hasLength(1));
      async.elapse(const Duration(milliseconds: 1));
      expect(seen, hasLength(2));
      async.elapse(const Duration(milliseconds: 200));
      expect(seen.map((e) => e.$1.inMilliseconds), [0, 100, 250]);
      expect(seen.map((e) => e.$2.id), [0x100, 0x101, 0x102]);
      expect(done, isTrue);
      expect(replayer.isRunning, isFalse);
    });
  });

  test('speed scales timing', () {
    fakeAsync((async) {
      setUpBuses(async);
      final replayer = CanLogReplayer(
        bus: out,
        records: _records([0, 100, 200]),
        speed: 2,
      );
      replayer.start();
      async.elapse(const Duration(milliseconds: 100));
      expect(seen.map((e) => e.$1.inMilliseconds), [0, 50, 100]);
    });
  });

  test('asFastAsPossible ignores timing', () {
    fakeAsync((async) {
      setUpBuses(async);
      CanLogReplayer(
        bus: out,
        records: _records([0, 1000, 5000]),
        asFastAsPossible: true,
      ).start();
      async.elapse(const Duration(milliseconds: 1));
      expect(seen, hasLength(3));
    });
  });

  test('filter and error frames skip records but advance progress', () {
    fakeAsync((async) {
      setUpBuses(async);
      final records = [
        ..._records([0, 10]),
        CandumpRecord(
          timestamp: DateTime.utc(2026).add(const Duration(milliseconds: 20)),
          interface: 'can0',
          frame: CanFrame(id: 4, isError: true),
        ),
      ];
      final replayer = CanLogReplayer(
        bus: out,
        records: records,
        filter: (r) => r.frame.id != 0x100,
      );
      final progress = <double>[];
      replayer.progress.listen(progress.add);
      replayer.start();
      async.elapse(const Duration(milliseconds: 50));
      expect(seen.map((e) => e.$2.id), [0x101]);
      expect(progress, [1 / 3, 2 / 3, 1.0]);
    });
  });

  test('pause and resume keep relative timing', () {
    fakeAsync((async) {
      setUpBuses(async);
      final replayer = CanLogReplayer(bus: out, records: _records([0, 100]));
      replayer.start();
      async.elapse(const Duration(milliseconds: 40));
      replayer.pause();
      replayer.pause();
      expect(replayer.isPaused, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(seen, hasLength(1));
      replayer.resume();
      replayer.resume();
      async.elapse(const Duration(milliseconds: 59));
      expect(seen, hasLength(1));
      async.elapse(const Duration(milliseconds: 1));
      expect(seen, hasLength(2));
      expect(seen.last.$1.inMilliseconds, 1100);
    });
  });

  test('stop completes start() normally, also while paused', () {
    fakeAsync((async) {
      setUpBuses(async);
      final replayer = CanLogReplayer(
        bus: out,
        records: _records([0, 1000, 2000]),
      );
      var done = false;
      final run = replayer.start()..then((_) => done = true);
      expect(identical(replayer.start(), run), isTrue);
      async.elapse(const Duration(milliseconds: 10));
      replayer.pause();
      replayer.stop();
      async.flushMicrotasks();
      expect(done, isTrue);
      expect(seen, hasLength(1));
      replayer.stop();
      replayer.resume();
    });
  });

  test('loop restarts until stopped', () {
    fakeAsync((async) {
      setUpBuses(async);
      final replayer = CanLogReplayer(
        bus: out,
        records: _records([0, 100]),
        loop: true,
      );
      replayer.start();
      async.elapse(const Duration(milliseconds: 350));
      expect(seen.length, greaterThanOrEqualTo(4));
      replayer.dispose();
      async.flushMicrotasks();
      expect(replayer.isRunning, isFalse);
    });
  });

  test('send errors end the replay with that error', () async {
    final bus = VirtualCanBus(config: const CanConfig(listenOnly: true));
    final replayer = CanLogReplayer(bus: bus, records: _records([0]));
    await expectLater(replayer.start(), throwsA(isA<CanConfigException>()));
    await bus.close();
  });

  test('empty records complete immediately; speed must be positive', () async {
    final bus = VirtualCanBus();
    await CanLogReplayer(bus: bus, records: const []).start();
    expect(
      () => CanLogReplayer(bus: bus, records: const [], speed: 0),
      throwsArgumentError,
    );
    expect(
      () => CanLogReplayer(bus: bus, records: const [], speed: double.nan),
      throwsArgumentError,
    );
    await bus.close();
  });
}
