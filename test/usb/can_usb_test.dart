import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:can_bus_toolkit/usb.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_usb_platform.dart';

void main() {
  late FakeUsbPlatform platform;

  setUp(() => UsbPlatform.instance = platform = FakeUsbPlatform());

  test('listDevices returns platform devices', () async {
    platform.devices.add(pcanDevice);
    expect(await CanUsb.listDevices(), [pcanDevice]);
  });

  test('permission calls pass the device name', () async {
    expect(await CanUsb.hasPermission(pcanDevice), isFalse);
    expect(await CanUsb.requestPermission(pcanDevice), isTrue);
    expect(await CanUsb.hasPermission(pcanDevice), isTrue);
    platform
      ..grantOnRequest = false
      ..permitted.clear();
    expect(await CanUsb.requestPermission(pcanDevice), isFalse);
    expect(platform.permissionRequests, 2);
  });

  test('deviceEvents forwards platform events', () async {
    final next = CanUsb.deviceEvents.first;
    platform.events.add(
      const UsbDeviceEvent(UsbDeviceEventType.attached, pcanDevice),
    );
    expect((await next).type, UsbDeviceEventType.attached);
  });

  test('registerSlcanDevice registers an slcan entry', () async {
    await CanUsb.registerSlcanDevice(
      vendorId: 0x1209,
      productId: 0x0001,
      name: 'Clone',
    );
    expect(platform.registered.single, (
      0x1209,
      0x0001,
      CanAdapterType.slcan,
      'Clone',
    ));
  });

  test('registerDevice validates input before reaching the platform', () async {
    for (final (vid, pid) in [(-1, 0), (0x10000, 0), (0, -1), (0, 0x10000)]) {
      await expectLater(
        CanUsb.registerDevice(
          vendorId: vid,
          productId: pid,
          type: CanAdapterType.gsUsb,
          name: 'x',
        ),
        throwsA(isA<CanConfigException>()),
      );
    }
    await expectLater(
      CanUsb.registerSlcanDevice(vendorId: 1, productId: 1, name: ' '),
      throwsA(isA<CanConfigException>()),
    );
    expect(platform.registered, isEmpty);
    await CanUsb.registerDevice(
      vendorId: 0xFFFF,
      productId: 0,
      type: CanAdapterType.gsUsb,
      name: 'edge',
    );
    expect(platform.registered, hasLength(1));
  });

  group('types', () {
    test('adapter experimental flags', () {
      expect(CanAdapterType.pcanUsb.isExperimental, isFalse);
      expect(CanAdapterType.slcan.isExperimental, isTrue);
      expect(CanAdapterType.gsUsb.isExperimental, isTrue);
    });

    test('UsbCanDevice value semantics', () {
      const same = UsbCanDevice(
        deviceName: '/dev/bus/usb/001/002',
        vendorId: 0x0C72,
        productId: 0x000C,
        adapterType: CanAdapterType.pcanUsb,
        displayName: 'PEAK PCAN-USB',
        hasPermission: false,
      );
      expect(same, pcanDevice);
      expect(same.hashCode, pcanDevice.hashCode);
      expect(pcanDevice.vidPid, '0C72:000C');
      expect(
        pcanDevice.toString(),
        'UsbCanDevice(PEAK PCAN-USB 0C72:000C at /dev/bus/usb/001/002)',
      );
      const other = UsbCanDevice(
        deviceName: '/dev/bus/usb/001/003',
        vendorId: 0x0C72,
        productId: 0x000C,
        adapterType: CanAdapterType.pcanUsb,
        displayName: 'PEAK PCAN-USB',
        hasPermission: false,
      );
      expect(other, isNot(pcanDevice));
    });

    test('UsbDeviceEvent value semantics', () {
      const a = UsbDeviceEvent(UsbDeviceEventType.detached, pcanDevice);
      const b = UsbDeviceEvent(UsbDeviceEventType.detached, pcanDevice);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(
        a,
        isNot(const UsbDeviceEvent(UsbDeviceEventType.attached, pcanDevice)),
      );
      expect(a.toString(), startsWith('UsbDeviceEvent(detached'));
    });
  });

  group('capabilities', () {
    test('matrix per adapter type', () {
      final pcan = CanAdapterCapabilities.forType(CanAdapterType.pcanUsb);
      expect(
        pcan.listenOnly &&
            pcan.errorCounters &&
            pcan.hardwareTimestamps &&
            pcan.busState,
        isTrue,
      );
      expect(pcan.loopback || pcan.isExperimental, isFalse);
      final slcan = CanAdapterCapabilities.forType(CanAdapterType.slcan);
      expect(slcan.listenOnly, isTrue);
      expect(
        slcan.errorCounters ||
            slcan.hardwareTimestamps ||
            slcan.busState ||
            slcan.loopback,
        isFalse,
      );
      expect(slcan.isExperimental, isTrue);
      final gs = CanAdapterCapabilities.forType(CanAdapterType.gsUsb);
      expect(gs.loopback && gs.isExperimental, isTrue);
      for (final c in [pcan, slcan, gs]) {
        expect(c.bitrates, CanBitrate.values.toSet());
      }
      expect(pcanDevice.capabilities, pcan);
    });

    test('value semantics and toString', () {
      final a = CanAdapterCapabilities(
        listenOnly: true,
        loopback: false,
        errorCounters: false,
        hardwareTimestamps: false,
        busState: false,
        bitrates: {CanBitrate.k500, CanBitrate.k250},
        isExperimental: true,
      );
      final b = CanAdapterCapabilities(
        listenOnly: true,
        loopback: false,
        errorCounters: false,
        hardwareTimestamps: false,
        busState: false,
        bitrates: {CanBitrate.k250, CanBitrate.k500},
        isExperimental: true,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(CanAdapterCapabilities.forType(CanAdapterType.slcan)));
      expect(
        a.toString(),
        'CanAdapterCapabilities(listen-only, experimental; 2 bitrates)',
      );
      expect(
        CanAdapterCapabilities.forType(CanAdapterType.gsUsb).toString(),
        contains('loopback, error counters, hw timestamps, bus state'),
      );
    });
  });
}
