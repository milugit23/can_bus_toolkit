import 'dart:typed_data';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/obd.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

Future<Uint8List> xorKey(Uint8List seed, int level) async =>
    Uint8List.fromList([for (final b in seed) b ^ 0xFF]);

void main() {
  late VirtualCanNetwork network;
  late ObdEcuSimulator ecu;

  UdsClient client({
    bool allowWrites = false,
    Map<int, int> pending = const {},
    Map<int, int> negative = const {},
  }) {
    network = VirtualCanNetwork();
    ecu = ObdEcuSimulator(
      network.createBus(name: 'ecu'),
      responsePending: pending,
      negativeResponses: negative,
      dataIdentifiers: {
        0xF190: 'TESTVIN0000000001'.codeUnits,
        0xF18C: [0x12, 0x34],
      },
    )..start();
    return UdsClient(
      network.createBus(name: 'tester'),
      txId: 0x7E0,
      rxId: 0x7E8,
      allowWrites: allowWrites,
    );
  }

  test(
    'reads a multi-frame data identifier',
    () => fake((_) async {
      final uds = client();
      expect(
        String.fromCharCodes(await uds.readDataByIdentifier(0xF190)),
        'TESTVIN0000000001',
      );
      expect(await uds.readDataByIdentifier(0xF18C), [0x12, 0x34]);
    }),
  );

  test(
    'negative responses carry service, code and name',
    () => fake((_) async {
      final uds = client();
      await expectLater(
        uds.readDataByIdentifier(0x1234),
        throwsA(
          isA<UdsNegativeResponseException>()
              .having((e) => e.serviceId, 'sid', 0x22)
              .having((e) => e.nrc, 'nrc', 0x31)
              .having((e) => e.nrcName, 'name', 'requestOutOfRange')
              .having((e) => e.message, 'message', contains('0x22')),
        ),
      );
      expect(udsNrcName(0x78), 'requestCorrectlyReceivedResponsePending');
      expect(udsNrcName(0x99), 'unknownNrc');
    }),
  );

  test(
    'state-changing services need allowWrites and send nothing otherwise',
    () => fake((_) async {
      final uds = client();
      final monitor = Monitor(network);
      await expectLater(
        uds.diagnosticSessionControl(UdsSession.extendedDiagnostic),
        throwsA(isA<CanWriteNotAllowedException>()),
      );
      await expectLater(
        uds.writeDataByIdentifier(0xF18C, Uint8List.fromList([1])),
        throwsA(isA<CanWriteNotAllowedException>()),
      );
      await expectLater(
        uds.clearDiagnosticInformation(),
        throwsA(isA<CanWriteNotAllowedException>()),
      );
      await expectLater(
        uds.securityAccess(level: 1, computeKey: xorKey),
        throwsA(isA<CanWriteNotAllowedException>()),
      );
      expect(monitor.frames, isEmpty);
    }),
  );

  test(
    'session control with tester present keep-alive',
    () => fake((_) async {
      final uds = client(allowWrites: true);
      await uds.diagnosticSessionControl(
        UdsSession.extendedDiagnostic,
        keepAlive: true,
      );
      expect(ecu.session, UdsSession.extendedDiagnostic);
      expect(uds.isKeepAliveActive, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 6100));
      final keepAlives = ecu.requests.where(
        (r) => r[0] == 0x3E && r[1] == 0x80,
      );
      expect(keepAlives, hasLength(3));
      await uds.diagnosticSessionControl(UdsSession.defaultSession);
      expect(uds.isKeepAliveActive, isFalse);
      await uds.testerPresent();
      expect(ecu.requests.last, [0x3E, 0x00]);
    }),
  );

  test(
    'write DID needs a session and security access',
    () => fake((_) async {
      final uds = client(allowWrites: true);
      await expectLater(
        uds.writeDataByIdentifier(0xF18C, Uint8List.fromList([9])),
        throwsA(
          isA<UdsNegativeResponseException>().having((e) => e.nrc, 'nrc', 0x7F),
        ),
      );
      await uds.diagnosticSessionControl(UdsSession.extendedDiagnostic);
      await expectLater(
        uds.writeDataByIdentifier(0xF18C, Uint8List.fromList([9])),
        throwsA(
          isA<UdsNegativeResponseException>().having((e) => e.nrc, 'nrc', 0x33),
        ),
      );
      await uds.securityAccess(level: 0x01, computeKey: xorKey);
      expect(ecu.isUnlocked, isTrue);
      await uds.writeDataByIdentifier(0xF18C, Uint8List.fromList([9, 8]));
      expect(ecu.dataIdentifiers[0xF18C], [9, 8]);
      // Unlocked: zero seed, no key is sent.
      final before = ecu.requests.length;
      await uds.securityAccess(
        level: 0x01,
        computeKey: (_, _) async => throw StateError('not called'),
      );
      expect(ecu.requests.length, before + 1);
    }),
  );

  test(
    'wrong security key is rejected',
    () => fake((_) async {
      final uds = client(allowWrites: true);
      await uds.diagnosticSessionControl(UdsSession.extendedDiagnostic);
      await expectLater(
        uds.securityAccess(
          level: 0x01,
          computeKey: (s, _) async => Uint8List.fromList([0, 0, 0, 0]),
        ),
        throwsA(
          isA<UdsNegativeResponseException>().having(
            (e) => e.nrcName,
            'name',
            'invalidKey',
          ),
        ),
      );
      expect(
        () => uds.securityAccess(level: 2, computeKey: xorKey),
        throwsArgumentError,
      );
      expect(
        () => uds.securityAccess(level: 0x7F, computeKey: xorKey),
        throwsArgumentError,
      );
    }),
  );

  test(
    'response pending is waited out, several times in a row',
    () => fake((_) async {
      final uds = client(pending: {0x22: 3});
      expect(await uds.readDataByIdentifier(0xF18C), [0x12, 0x34]);
    }),
  );

  test(
    'DTC information and clearing',
    () => fake((_) async {
      final uds = client(allowWrites: true);
      expect(
        await uds.readDtcCountByStatusMask(0x08),
        const UdsDtcCount(
          statusAvailabilityMask: 0xFF,
          formatIdentifier: 1,
          count: 1,
        ),
      );
      final dtcs = await uds.readDtcsByStatusMask(0xFF);
      expect(dtcs, [const UdsDtc(code: 0x012345, status: 0x09)]);
      expect(dtcs.single.hex, '012345');
      expect(
        (
          dtcs.single.testFailed,
          dtcs.single.isPending,
          dtcs.single.isConfirmed,
        ),
        (true, false, true),
      );
      expect(await uds.readDtcsByStatusMask(0x04), isEmpty);
      await uds.clearDiagnosticInformation();
      expect(ecu.clearCount, 1);
      expect((await uds.readDtcCountByStatusMask(0xFF)).count, 0);
      expect(
        () => uds.clearDiagnosticInformation(group: 0x1000000),
        throwsArgumentError,
      );
    }),
  );

  test(
    'timeouts, validation and close',
    () => fake((_) async {
      final uds = client(negative: {0x3E: 0x22});
      await expectLater(
        uds.testerPresent(),
        throwsA(isA<UdsNegativeResponseException>()),
      );
      await ecu.stop();
      await expectLater(
        uds.readDataByIdentifier(0xF190),
        throwsA(isA<CanTimeoutException>()),
      );
      expect(() => uds.readDataByIdentifier(0x10000), throwsArgumentError);
      expect(() => uds.readDtcsByStatusMask(256), throwsArgumentError);
      expect(() => uds.request(Uint8List(0)), throwsArgumentError);
      uds.startTesterPresent(interval: const Duration(seconds: 1));
      await uds.close();
      await uds.close();
      expect(uds.isKeepAliveActive, isFalse);
      expect(
        () => uds.request(Uint8List.fromList([0x3E, 0])),
        throwsA(isA<CanBusClosedException>()),
      );
      expect(() => uds.testerPresent(), throwsA(isA<CanBusClosedException>()));
    }),
  );

  test(
    '29-bit physical addressing and raw requests',
    () => fake((_) async {
      network = VirtualCanNetwork();
      ObdEcuSimulator(
        network.createBus(),
        addressing: ObdAddressing.extended29Bit,
        ecuAddress: 0x10,
      ).start();
      final uds = UdsClient(
        network.createBus(),
        txId: 0x18DA10F1,
        rxId: 0x18DAF110,
        isExtended: true,
      );
      final r = await uds.request(Uint8List.fromList([0x22, 0xF1, 0x90]));
      expect(r.sublist(0, 3), [0x62, 0xF1, 0x90]);
      // Routine control is not read-only: blocked without allowWrites ...
      await expectLater(
        uds.request(Uint8List.fromList([0x31, 0x01])),
        throwsA(isA<CanWriteNotAllowedException>()),
      );
      // ... and reaches the ECU with it (which does not support it).
      final writer = UdsClient(
        network.createBus(),
        txId: 0x18DA10F1,
        rxId: 0x18DAF110,
        isExtended: true,
        allowWrites: true,
      );
      await expectLater(
        writer.request(Uint8List.fromList([0x31, 0x01])),
        throwsA(
          isA<UdsNegativeResponseException>().having((e) => e.nrc, 'nrc', 0x11),
        ),
      );
    }),
  );

  test('value types', () {
    expect(UdsSession.programming.value, 2);
    expect(
      const UdsDtc(code: 1, status: 4).toString(),
      'UdsDtc(000001, status 0x04)',
    );
    expect(
      const UdsDtc(code: 1, status: 4).hashCode,
      const UdsDtc(code: 1, status: 4).hashCode,
    );
    expect(
      const UdsDtcCount(
        statusAvailabilityMask: 1,
        formatIdentifier: 2,
        count: 3,
      ).toString(),
      'UdsDtcCount(3)',
    );
    expect(
      const UdsDtcCount(
        statusAvailabilityMask: 1,
        formatIdentifier: 2,
        count: 3,
      ).hashCode,
      const UdsDtcCount(
        statusAvailabilityMask: 1,
        formatIdentifier: 2,
        count: 3,
      ).hashCode,
    );
  });
}
