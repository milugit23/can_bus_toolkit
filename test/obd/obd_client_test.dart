import 'dart:typed_data';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/obd.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  late VirtualCanNetwork network;
  late VirtualCanBus tester;

  void setUpNetwork({CanBitrate bitrate = CanBitrate.k500}) {
    network = VirtualCanNetwork();
    tester = network.createBus(
      name: 'tester',
      config: CanConfig(bitrate: bitrate),
    );
  }

  ObdEcuSimulator ecu({
    int index = 0,
    ObdAddressing addressing = ObdAddressing.standard11Bit,
    int address = 0x10,
    String vin = 'TESTVIN0000000001',
    Map<int, List<int>>? pids,
    Map<int, int> pending = const {},
    Map<int, int> negative = const {},
    CanBitrate bitrate = CanBitrate.k500,
  }) => ObdEcuSimulator(
    network.createBus(
      name: 'ecu$index',
      config: CanConfig(bitrate: bitrate),
    ),
    ecuIndex: index,
    ecuAddress: address,
    addressing: addressing,
    vin: vin,
    pids: pids,
    responsePending: pending,
    negativeResponses: negative,
  )..start();

  group('mode 01', () {
    test(
      'decodes every listed PID with units',
      () => fake((_) async {
        setUpNetwork();
        ecu();
        final obd = ObdClient(tester);
        final expected = <int, (double, String)>{
          0x04: (25.098, '%'),
          0x05: (83, '°C'),
          0x0B: (33, 'kPa'),
          0x0C: (1726, 'rpm'),
          0x0D: (42, 'km/h'),
          0x0F: (28, '°C'),
          0x10: (3, 'g/s'),
          0x11: (20, '%'),
          0x1F: (300, 's'),
          0x2F: (60, '%'),
          0x33: (101, 'kPa'),
          0x42: (14.1, 'V'),
          0x46: (20, '°C'),
          0x5C: (90, '°C'),
          0x5E: (5, 'L/h'),
        };
        for (final MapEntry(key: pid, value: (value, unit))
            in expected.entries) {
          final v = (await obd.readPid(pid)).first!;
          expect(
            v.value,
            closeTo(value, 0.01),
            reason: 'PID 0x${pid.toRadixString(16)}',
          );
          expect(v.unit, unit);
          expect(v.name, ObdPids.name(pid));
        }
        await obd.close();
      }),
    );

    test(
      'unknown PIDs return raw bytes',
      () => fake((_) async {
        setUpNetwork();
        ecu(
          pids: {
            0x01: [0x00, 0x07, 0xE5, 0x00],
          },
        );
        final v = (await ObdClient(tester).readPid(0x01)).first!;
        expect(v.value, isNull);
        expect(v.raw, [0x00, 0x07, 0xE5, 0x00]);
        expect(v.name, 'PID 0x01');
        expect(v.toString(), 'PID 0x01: 00 07 e5 00');
      }),
    );

    test(
      'supported PIDs walk the range bitmaps',
      () => fake((_) async {
        setUpNetwork();
        ecu();
        final supported = (await ObdClient(tester).supportedPids()).first!;
        expect(supported, ObdEcuSimulator.defaultPids.keys.toSet());
      }),
    );

    test(
      'supported PIDs stop when no further range is announced',
      () => fake((_) async {
        setUpNetwork();
        ecu(
          pids: {
            0x0C: [0, 0],
            0x0D: [0],
          },
        );
        final monitor = Monitor(network);
        final obd = ObdClient(tester);
        expect((await obd.supportedPids()).first, {0x0C, 0x0D});
        expect(
          monitor.withId(0x7DF),
          hasLength(1),
          reason: 'only range 0x00 requested',
        );
      }),
    );

    test(
      'poll streams samples and skips unanswered PIDs',
      () => fake((_) async {
        setUpNetwork();
        final sim = ecu();
        final obd = ObdClient(
          tester,
          responseTimeout: const Duration(milliseconds: 200),
        );
        final samples = <ObdPidSample>[];
        final sub = obd
            .poll([
              0x0C,
              0x99,
              0x0D,
            ], interval: const Duration(milliseconds: 500))
            .listen(samples.add);
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        sim.pids[0x0D] = [100];
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await sub.cancel();
        expect(samples.map((s) => s.value.pid).toSet(), {0x0C, 0x0D});
        expect(samples.where((s) => s.value.pid == 0x0D).last.value.value, 100);
        expect(samples.first.ecu, 0x7E8);
        expect(samples.first.toString(), startsWith('ObdPidSample(0x7e8'));
        expect(() => obd.poll([0x100]), throwsArgumentError);
      }),
    );

    test(
      'rejects invalid PIDs',
      () => fake((_) async {
        setUpNetwork();
        final obd = ObdClient(tester);
        expect(() => obd.readPid(-1), throwsArgumentError);
        expect(() => obd.readFreezeFrame(0x100), throwsArgumentError);
        expect(
          () => obd.readFreezeFrame(0x0C, frame: 256),
          throwsArgumentError,
        );
      }),
    );
  });

  group('multiple ECUs and addressing', () {
    test(
      'responses are grouped by responding ID, including interleaved multi-frame VINs',
      () => fake((_) async {
        setUpNetwork();
        ecu(vin: 'VIN0ENGINE0000001');
        ecu(
          index: 1,
          vin: 'VIN1GEARBOX000002',
          pids: {
            0x0D: [7],
          },
        );
        final obd = ObdClient(tester);
        final vins = await obd.readVin();
        expect(vins.byEcu, {
          0x7E8: 'VIN0ENGINE0000001',
          0x7E9: 'VIN1GEARBOX000002',
        });
        expect(vins.first, 'VIN0ENGINE0000001');
        final speed = await obd.readPid(0x0D);
        expect(speed.byEcu.keys, [0x7E8, 0x7E9]);
        expect(speed.byEcu[0x7E9]!.value, 7);
      }),
    );

    test(
      '29-bit addressing',
      () => fake((_) async {
        setUpNetwork();
        ecu(addressing: ObdAddressing.extended29Bit, address: 0x10);
        final obd = ObdClient(tester, addressing: ObdAddressing.extended29Bit);
        final vin = await obd.readVin();
        expect(vin.byEcu.keys.single, 0x18DAF110);
        expect(vin.first, 'TESTVIN0000000001');
      }),
    );

    test('addressing helpers', () {
      const s = ObdAddressing.standard11Bit;
      const e = ObdAddressing.extended29Bit;
      expect(
        (s.functionalRequestId, e.functionalRequestId),
        (0x7DF, 0x18DB33F1),
      );
      expect((s.isExtended, e.isExtended), (false, true));
      expect(s.isResponseId(0x7E8) && s.isResponseId(0x7EF), isTrue);
      expect(s.isResponseId(0x7F0) || s.isResponseId(0x7E7), isFalse);
      expect(e.isResponseId(0x18DAF110), isTrue);
      expect(e.isResponseId(0x18DA10F1), isFalse);
      expect(s.physicalRequestId(0x7E9), 0x7E1);
      expect(e.physicalRequestId(0x18DAF117), 0x18DA17F1);
    });
  });

  group('DTCs and freeze frames', () {
    test(
      'modes 03, 07, 0A and freeze frame',
      () => fake((_) async {
        setUpNetwork();
        ecu();
        final obd = ObdClient(tester);
        expect((await obd.readStoredDtcs()).first!.map((d) => d.code), [
          'P0301',
          'P0420',
        ]);
        expect((await obd.readPendingDtcs()).first!.map((d) => d.code), [
          'P0171',
        ]);
        expect((await obd.readPermanentDtcs()).first, isEmpty);
        expect((await obd.readFreezeFrame(0x0C)).first!.value, 1726);
      }),
    );

    test(
      'clearing needs allowWrites',
      () => fake((_) async {
        setUpNetwork();
        final sim = ecu();
        final monitor = Monitor(network);
        await expectLater(
          ObdClient(tester).clearDtcs(),
          throwsA(isA<CanWriteNotAllowedException>()),
        );
        expect(monitor.frames, isEmpty);
        final cleared = await ObdClient(tester, allowWrites: true).clearDtcs();
        expect(cleared.byEcu, {0x7E8: true});
        expect(sim.clearCount, 1);
        expect(sim.storedDtcs, isEmpty);
      }),
    );

    test(
      'DTC lists with and without the count byte, zero padding skipped',
      () => fake((_) async {
        setUpNetwork();
        final raw = network.createBus(name: 'raw');
        final replies = <int, List<int>>{
          0x03: [0x43, 0x03, 0x01, 0x04, 0x20], // no count byte: P0301, P0420
          0x07: [
            0x47,
            0x02,
            0xC1,
            0x00,
            0x00,
            0x00,
          ], // count 2 incl. a padding zero
        };
        raw.frames.listen((f) {
          if (f.id != 0x7DF) return;
          final r = replies[f.data[1]];
          if (r != null) raw.send(CanFrame.standard(0x7E8, [r.length, ...r]));
        });
        final obd = ObdClient(tester);
        expect((await obd.readStoredDtcs()).first!.map((d) => d.code), [
          'P0301',
          'P0420',
        ]);
        expect((await obd.readPendingDtcs()).first!.map((d) => d.code), [
          'U0100',
        ]);
      }),
    );
  });

  group('mode 09', () {
    test(
      'VIN, calibration IDs and ECU name',
      () => fake((_) async {
        setUpNetwork();
        ecu();
        final obd = ObdClient(tester);
        expect((await obd.readVin()).first, 'TESTVIN0000000001');
        expect((await obd.readCalibrationIds()).first, ['CAL123456789']);
        expect((await obd.readEcuName()).first, 'ECM-EngineControl');
      }),
    );

    test(
      'VIN without the item-count byte',
      () => fake((_) async {
        setUpNetwork();
        final raw = network.createBus(name: 'raw');
        final peer = IsoTpChannel(raw, txId: 0x7E8, rxId: 0x7E0);
        raw.frames.listen((f) {
          if (f.id == 0x7DF && f.data[1] == 0x09) {
            peer.send(
              Uint8List.fromList([
                0x49,
                0x02,
                ...'1HGCM82633A004352'.codeUnits,
              ]),
            );
          }
        });
        expect((await ObdClient(tester).readVin()).first, '1HGCM82633A004352');
      }),
    );
  });

  group('timing and errors', () {
    test(
      'no response throws CanTimeoutException',
      () => fake((_) async {
        setUpNetwork();
        await expectLater(
          ObdClient(tester).readPid(0x0C),
          throwsA(isA<CanTimeoutException>()),
        );
      }),
    );

    test(
      'negative responses are ignored, response pending extends the wait',
      () => fake((_) async {
        setUpNetwork();
        ecu(negative: {0x01: 0x12});
        final obd = ObdClient(tester);
        await expectLater(
          obd.readPid(0x0C),
          throwsA(isA<CanTimeoutException>()),
        );
        setUpNetwork();
        ecu(pending: {0x09: 3});
        final slow = ObdClient(
          tester,
          responseTimeout: const Duration(milliseconds: 300),
        );
        expect((await slow.readVin()).first, 'TESTVIN0000000001');
      }),
    );

    test(
      'close fails pending requests and later calls',
      () => fake((async) async {
        setUpNetwork();
        final obd = ObdClient(tester);
        final pending = obd.readPid(0x0C);
        final check = expectLater(
          pending,
          throwsA(isA<CanBusClosedException>()),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await obd.close();
        await obd.close();
        await check;
        expect(() => obd.readPid(0x0C), throwsA(isA<CanBusClosedException>()));
      }),
    );
  });

  group('auto-detect', () {
    final created = <VirtualCanBus>[];
    final probes = <(CanBitrate, bool)>[];

    Future<CanBus> Function(CanBitrate, {required bool listenOnly}) opener() {
      created.clear();
      probes.clear();
      return (bitrate, {required listenOnly}) async {
        probes.add((bitrate, listenOnly));
        final bus = network.createBus(
          name: 'adapter',
          config: CanConfig(bitrate: bitrate, listenOnly: listenOnly),
        );
        created.add(bus);
        return bus;
      };
    }

    test(
      'skips a bitrate that only shows error frames and never transmits on it',
      () => fake((_) async {
        network = VirtualCanNetwork();
        // Vehicle at 250k / 29-bit with background traffic.
        final vehicle = network.createBus(
          name: 'vehicle',
          config: const CanConfig(bitrate: CanBitrate.k250),
        );
        final errorsSeen = <CanFrame>[];
        vehicle.frames.listen((f) {
          if (f.isError) errorsSeen.add(f);
        });
        await vehicle.sendPeriodic(
          CanFrame.standard(0x123, [1, 2, 3]),
          const Duration(milliseconds: 20),
        );
        ObdEcuSimulator(
          network.createBus(
            name: 'ecu',
            config: const CanConfig(bitrate: CanBitrate.k250),
          ),
          addressing: ObdAddressing.extended29Bit,
        ).start();

        final d = (await ObdClient.autoDetect(opener()))!;
        expect(d.bitrate, CanBitrate.k250);
        expect(d.addressing, ObdAddressing.extended29Bit);
        expect(d.ecus, {0x18DAF110});
        expect(probes, [
          (CanBitrate.k500, true),
          (CanBitrate.k250, true),
          (CanBitrate.k250, false),
        ]);
        expect(errorsSeen, isEmpty, reason: 'nothing was transmitted at 500k');
        expect(created.where((b) => !b.isClosed), [d.bus]);
        await d.bus.close();
      }),
    );

    test(
      'silent bus: transmits and finds 500k / 11-bit',
      () => fake((_) async {
        setUpNetwork();
        ecu();
        final d = (await ObdClient.autoDetect(opener()))!;
        expect(
          (d.bitrate, d.addressing),
          (CanBitrate.k500, ObdAddressing.standard11Bit),
        );
        expect(d.ecus, {0x7E8});
      }),
    );

    test(
      'returns null and closes every bus when nothing answers',
      () => fake((_) async {
        network = VirtualCanNetwork();
        expect(await ObdClient.autoDetect(opener()), isNull);
        expect(created.every((b) => b.isClosed), isTrue);
        expect(probes.where((p) => !p.$2), hasLength(2));
      }),
    );
  });

  group('value types', () {
    test('Dtc', () {
      expect(const Dtc(0x0301).code, 'P0301');
      expect(const Dtc(0x4123).code, 'C0123');
      expect(const Dtc(0x8ABC).code, 'B0ABC');
      expect(const Dtc(0xC100).code, 'U0100');
      expect(const Dtc(0xF000).code, 'U3000');
      expect(Dtc.parse('U0100'), const Dtc(0xC100));
      expect(Dtc.parse('p0301'.toUpperCase()).raw, 0x0301);
      expect(() => Dtc.parse('X0001'), throwsFormatException);
      expect(() => Dtc.parse('P4001'), throwsFormatException);
      expect(const Dtc(0x0301).system, DtcSystem.powertrain);
      expect(const Dtc(0x0301).toString(), 'P0301');
      expect(const Dtc(1).hashCode, const Dtc(1).hashCode);
      expect(DtcSystem.values.map((s) => s.letter).join(), 'PCBU');
    });

    test('PID helpers', () {
      expect(
        ObdPids.supportedFromBitmap(
          0x00,
          Uint8List.fromList([0x80, 0, 0, 0x01]),
        ),
        {0x01, 0x20},
      );
      expect(ObdPids.supportedFromBitmap(0x20, Uint8List.fromList([0xFF])), {
        for (var i = 0x21; i <= 0x28; i++) i,
      });
      expect(ObdPids.decode(0x0C, Uint8List.fromList([0x1A])).value, isNull);
      expect(
        ObdPids.decode(0x0C, Uint8List.fromList([0x1A, 0xF8])).toString(),
        'Engine speed: 1726 rpm',
      );
      expect(
        ObdPids.decode(0x42, Uint8List.fromList([0x37, 0x14])).toString(),
        'Control module voltage: 14.10 V',
      );
      expect(ObdPids.definitions, hasLength(15));
      expect(ObdPids.definitions[0x0D]!.length, 1);
    });

    test('ObdEcuResponses', () {
      expect(const ObdEcuResponses<int>({}).first, isNull);
      expect(const ObdEcuResponses<int>({}).isEmpty, isTrue);
      expect(const ObdEcuResponses({0x7E9: 2, 0x7E8: 1}).first, 1);
      expect(
        const ObdEcuResponses({0x7E8: 1}).toString(),
        'ObdEcuResponses({2024: 1})',
      );
    });
  });
}
