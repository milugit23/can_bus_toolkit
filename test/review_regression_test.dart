// Regressions for the phase 11 review findings (Dart side).
import 'dart:typed_data';

import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:can_bus_toolkit/src/obd/isotp/isotp_frame.dart';
import 'package:can_bus_toolkit/src/usb/bus_router.dart';
import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'obd/test_helpers.dart';
import 'usb/fake_usb_platform.dart';

void main() {
  group('ObdClient', () {
    test(
      'an unrelated multi-frame message at the deadline does not hang the client',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        final tester = network.createBus();
        final raw = network.createBus(name: 'raw');
        ObdEcuSimulator(network.createBus(name: 'ecu')).start();
        // A second "ECU" starts a long multi-frame message that never completes.
        raw.frames.listen((f) {
          if (f.id == 0x7DF && f.data[1] == 0x01) {
            raw.send(
              CanFrame.standard(0x7E9, [0x10, 0x20, 0x41, 0x0C, 0, 0, 0, 0]),
            );
          }
        });
        final obd = ObdClient(
          tester,
          collectWindow: const Duration(milliseconds: 50),
        );
        final first = await obd.readPid(0x0C);
        expect(first.byEcu.keys, [0x7E8]);
        // The client is not stuck: the next request works.
        expect((await obd.readPid(0x0D)).first!.value, 42);
      }),
    );

    test(
      'is silent when idle and ignores short mode 09 answers',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        final tester = network.createBus();
        final raw = network.createBus(name: 'raw');
        final monitor = Monitor(network);
        final obd = ObdClient(tester);
        await raw.send(
          CanFrame.standard(0x7E8, [
            0x10,
            0x14,
            0x49,
            0x02,
            0x01,
            0x41,
            0x42,
            0x43,
          ]),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          monitor.withId(0x7E0),
          isEmpty,
          reason: 'no flow control while idle',
        );
        raw.frames.listen((f) {
          if (f.id == 0x7DF && f.data[1] == 0x09) {
            raw.send(CanFrame.standard(0x7E8, [0x02, 0x49, 0x02]));
          }
        });
        await expectLater(obd.readVin(), throwsA(isA<CanTimeoutException>()));
      }),
    );

    test(
      'response pending is capped',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        // 0x78 every 300 ms, the real answer only after 15 s.
        ObdEcuSimulator(
          network.createBus(),
          responsePending: {0x01: 50},
          responseDelay: const Duration(milliseconds: 300),
        ).start();
        final obd = ObdClient(network.createBus(), maxResponsePending: 3);
        await expectLater(
          obd.readPid(0x0C),
          throwsA(isA<CanTimeoutException>()),
        );
      }),
    );

    test(
      'closing the bus fails pending requests at once',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        final bus = network.createBus();
        final obd = ObdClient(bus);
        final pending = obd.readPid(0x0C);
        final check = expectLater(
          pending,
          throwsA(isA<CanBusClosedException>()),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await bus.close();
        await check;
        expect(obd.isClosed, isTrue);
      }),
    );

    test(
      'autoDetect closes the bus on any error',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        final opened = <VirtualCanBus>[];
        await expectLater(
          ObdClient.autoDetect((bitrate, {required listenOnly}) async {
            final b = network.createBus(
              config: CanConfig(bitrate: bitrate, listenOnly: listenOnly),
            );
            opened.add(b);
            // Bus-off as soon as it opens in normal mode.
            if (!listenOnly) b.setState(const CanBusStatus(CanBusState.busOff));
            return b;
          }),
          throwsA(isA<CanException>()),
        );
        expect(opened.every((b) => b.isClosed), isTrue);
      }),
    );
  });

  group('UdsClient and ISO-TP', () {
    test(
      'closing the bus stops the keep-alive and fails requests',
      () => fake((async) async {
        final network = VirtualCanNetwork();
        final bus = network.createBus();
        final uds = UdsClient(bus, txId: 0x7E0, rxId: 0x7E8);
        uds.startTesterPresent(interval: const Duration(milliseconds: 100));
        await bus.close();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(uds.isClosed, isTrue);
        expect(uds.isKeepAliveActive, isFalse);
      }),
    );

    test(
      'response pending is capped and unrelated messages do not extend P2',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        ObdEcuSimulator(
          network.createBus(),
          responsePending: {0x22: 50},
        ).start();
        final uds = UdsClient(
          network.createBus(),
          txId: 0x7E0,
          rxId: 0x7E8,
          maxResponsePending: 2,
        );
        await expectLater(
          uds.readDataByIdentifier(0xF190),
          throwsA(isA<CanTimeoutException>()),
        );

        final net2 = VirtualCanNetwork();
        final chatty = net2.createBus(name: 'chatty');
        final client = UdsClient(net2.createBus(), txId: 0x7E0, rxId: 0x7E8);
        final sw = Stopwatch()..start();
        chatty.frames.listen((f) {
          if (f.id == 0x7E0) {
            for (var i = 1; i < 20; i++) {
              Future<void>.delayed(
                Duration(milliseconds: 200 * i),
                () => chatty.send(CanFrame.standard(0x7E8, [0x02, 0x7E, 0x00])),
              );
            }
          }
        });
        await expectLater(
          client.readDataByIdentifier(0xF190),
          throwsA(isA<CanTimeoutException>()),
        );
        expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
      }),
    );

    test(
      'concurrent requests each get their own response',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        ObdEcuSimulator(
          network.createBus(),
          dataIdentifiers: {
            0x0001: [1],
            0x0002: [2],
          },
        ).start();
        final tp = IsoTpChannel(network.createBus(), txId: 0x7E0, rxId: 0x7E8);
        final a = tp.request(Uint8List.fromList([0x22, 0x00, 0x01]));
        final b = tp.request(Uint8List.fromList([0x22, 0x00, 0x02]));
        expect((await a).last, 1);
        expect((await b).last, 2);
      }),
    );

    test(
      'failed flow control on a listen-only bus is reported, not swallowed',
      () => fake((_) async {
        final network = VirtualCanNetwork();
        final raw = network.createBus(name: 'raw');
        final tp = IsoTpChannel(
          network.createBus(config: const CanConfig(listenOnly: true)),
          txId: 0x7E0,
          rxId: 0x7E8,
        );
        final errors = <Object>[];
        tp.messages.listen((_) {}, onError: errors.add);
        await raw.send(
          CanFrame.standard(0x7E8, [0x10, 0x14, 1, 2, 3, 4, 5, 6]),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(errors.single, isA<CanConfigException>());
      }),
    );

    test('options are validated and STmin never encodes below the request', () {
      final bus = VirtualCanBus();
      expect(
        () => IsoTpChannel(
          bus,
          txId: 1,
          rxId: 2,
          options: const IsoTpOptions(blockSize: 256),
        ),
        throwsA(isA<CanConfigException>()),
      );
      expect(
        () => IsoTpChannel(
          bus,
          txId: 1,
          rxId: 2,
          options: const IsoTpOptions(paddingByte: 300),
        ),
        throwsA(isA<CanConfigException>()),
      );
      expect(IsoTpPci.encodeStMin(const Duration(microseconds: 950)), 1);
      expect(IsoTpPci.encodeStMin(const Duration(microseconds: 900)), 0xF9);
    });

    test(
      'raw UDS requests outside the read-only set need allowWrites',
      () => fake((_) async {
        final uds = UdsClient(VirtualCanBus(), txId: 0x7E0, rxId: 0x7E8);
        for (final sid in [0x10, 0x11, 0x14, 0x27, 0x28, 0x2E, 0x31, 0x85]) {
          await expectLater(
            uds.request(Uint8List.fromList([sid, 0x01])),
            throwsA(isA<CanWriteNotAllowedException>()),
          );
        }
        expect(UdsClient.readOnlyServices, containsAll([0x22, 0x19, 0x3E]));
      }),
    );
  });

  group('core', () {
    test(
      'VirtualCanBus.close inside await for does not deadlock',
      () => fake((_) async {
        final bus = VirtualCanBus();
        final loop = () async {
          await for (final _ in bus.frames) {
            await bus.close();
          }
        }();
        bus.inject(CanFrame.standard(1, []));
        await loop;
        expect(bus.isClosed, isTrue);
      }),
    );

    test('replay skips diagnostic frames unless allowed', () {
      fakeAsync((async) {
        final network = VirtualCanNetwork();
        final out = network.createBus();
        final seen = <int>[];
        network.createBus(name: 'm').frames.listen((f) => seen.add(f.id));
        final base = DateTime.utc(2026);
        final records = [
          for (final id in [0x100, 0x7DF, 0x7E0, 0x7E8, 0x200])
            CandumpRecord(
              timestamp: base,
              interface: 'can0',
              frame: CanFrame.standard(id, [4]),
            ),
          CandumpRecord(
            timestamp: base,
            interface: 'can0',
            frame: CanFrame.extended(0x18DA10F1, [0x14]),
          ),
        ];
        CanLogReplayer(bus: out, records: records).start();
        async.elapse(const Duration(milliseconds: 10));
        expect(seen, [0x100, 0x200]);
        seen.clear();
        CanLogReplayer(
          bus: out,
          records: records,
          includeDiagnosticFrames: true,
        ).start();
        async.elapse(const Duration(milliseconds: 10));
        expect(seen, hasLength(6));
        expect(
          CanLogReplayer.isDiagnosticFrame(CanFrame.extended(0x18DB33F1, [])),
          isTrue,
        );
        expect(
          CanLogReplayer.isDiagnosticFrame(CanFrame.extended(0x18FEF100, [])),
          isFalse,
        );
      });
    });

    // Real time on purpose: fake time cannot model zero-delay yields.
    test('a looping replay that sends nothing can still be stopped', () async {
      final bus = VirtualCanBus();
      final r = CanLogReplayer(
        bus: bus,
        records: [
          CandumpRecord(
            timestamp: DateTime.utc(2026),
            interface: 'can0',
            frame: CanFrame.standard(1, []),
          ),
        ],
        loop: true,
        asFastAsPossible: true,
        filter: (_) => false,
      );
      final run = r.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await r.stop().timeout(const Duration(seconds: 2));
      await run.timeout(const Duration(seconds: 2));
      expect(r.isRunning, isFalse);
      await bus.close();
    });

    test('out-of-range candump timestamps and DBC keys give format errors', () {
      expect(
        () =>
            CandumpLogReader.parseLine('(99999999999999999999.0) can0 123#00'),
        throwsA(isA<CandumpFormatException>()),
      );
      expect(
        () => DbcDatabase.parse('VAL_TABLE_ T 1e400 "x" ;\n'),
        throwsA(isA<DbcParseException>()),
      );
    });
  });

  group('USB router', () {
    test('a bus opened while another closes keeps receiving events', () async {
      final platform = UsbPlatform.instance = FakeUsbPlatform();
      final a = await CanUsb.open(pcanDevice);
      final closing = a.close();
      final b = await CanUsb.open(slcanDevice);
      await closing;
      expect(BusRouter.of(platform).isListening, isTrue);
      final got = b.frames.first;
      platform.pushFrames(b.busId, [CanFrame.standard(0x55, [])]);
      expect((await got).id, 0x55);
      expect(platform.prepareCalls, greaterThanOrEqualTo(2));
      await b.close();
    });
  });
}
