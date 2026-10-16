import 'dart:async';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/usb/generated/can_bus_toolkit_api.g.dart'
    as api;
import 'package:can_bus_toolkit/src/usb/pigeon_usb_platform.dart';
import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:can_bus_toolkit/usb.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHost extends api.CanUsbHostApi {
  List<api.UsbDeviceMsg> devices = [];
  PlatformException? error;
  final calls = <String>[];

  Future<T> _answer<T>(String call, T value) async {
    calls.add(call);
    if (error != null) throw error!;
    return value;
  }

  @override
  Future<List<api.UsbDeviceMsg>> listDevices() => _answer('list', devices);

  @override
  Future<bool> hasPermission(String deviceName) =>
      _answer('has:$deviceName', true);

  @override
  Future<bool> requestPermission(String deviceName) =>
      _answer('request:$deviceName', false);

  @override
  Future<void> registerDevice(
    int vendorId,
    int productId,
    api.AdapterTypeMsg type,
    String name,
  ) => _answer('register:$vendorId:$productId:${type.name}:$name', null);
}

api.UsbDeviceMsg _msg({api.AdapterTypeMsg type = api.AdapterTypeMsg.pcanUsb}) =>
    api.UsbDeviceMsg(
      deviceName: '/dev/bus/usb/001/002',
      vendorId: 0x0C72,
      productId: 0x000C,
      manufacturerName: 'PEAK-System',
      productName: 'PCAN-USB',
      serialNumber: 'S1',
      adapterType: type,
      displayName: 'PEAK PCAN-USB',
      hasPermission: true,
    );

void main() {
  late _FakeHost host;
  late StreamController<api.DeviceEventMsg> events;
  late PigeonUsbPlatform platform;

  setUp(() {
    host = _FakeHost();
    events = StreamController.broadcast();
    platform = PigeonUsbPlatform(
      hostApi: host,
      deviceEventSource: () => events.stream,
    );
  });

  test('maps device messages', () async {
    host.devices = [
      _msg(),
      _msg(type: api.AdapterTypeMsg.slcan),
      _msg(type: api.AdapterTypeMsg.gsUsb),
    ];
    final devices = await platform.listDevices();
    expect(devices.map((d) => d.adapterType), [
      CanAdapterType.pcanUsb,
      CanAdapterType.slcan,
      CanAdapterType.gsUsb,
    ]);
    final d = devices.first;
    expect(d.vidPid, '0C72:000C');
    expect(d.manufacturerName, 'PEAK-System');
    expect(d.productName, 'PCAN-USB');
    expect(d.serialNumber, 'S1');
    expect(d.hasPermission, isTrue);
  });

  test('forwards permission and registration calls', () async {
    expect(await platform.hasPermission('/dev/x'), isTrue);
    expect(await platform.requestPermission('/dev/x'), isFalse);
    for (final t in CanAdapterType.values) {
      await platform.registerDevice(1, 2, t, 'n');
    }
    expect(host.calls, [
      'has:/dev/x',
      'request:/dev/x',
      'register:1:2:pcanUsb:n',
      'register:1:2:slcan:n',
      'register:1:2:gsUsb:n',
    ]);
  });

  test('maps error codes to exceptions', () async {
    final expected = <String, TypeMatcher<CanException>>{
      'permissionDenied': isA<CanPermissionDeniedException>(),
      'disconnected': isA<CanDeviceDisconnectedException>(),
      'timeout': isA<CanTimeoutException>(),
      'config': isA<CanConfigException>(),
      'unsupported': isA<CanConfigException>(),
      'closed': isA<CanBusClosedException>(),
      'alreadyOpen': isA<CanException>(),
      'io': isA<CanException>(),
    };
    for (final MapEntry(key: code, value: matcher) in expected.entries) {
      host.error = PlatformException(code: code, message: 'm-$code');
      await expectLater(
        platform.listDevices(),
        throwsA(matcher.having((e) => e.message, 'message', 'm-$code')),
        reason: code,
      );
    }
    final e = exceptionFromPlatform(PlatformException(code: 'weird'));
    expect(e.message, 'weird');
    expect(e.cause, isA<PlatformException>());
  });

  test('maps device events and their errors', () async {
    final stream = platform.deviceEvents;
    expect(identical(stream, platform.deviceEvents), isTrue);
    final got = <Object>[];
    final sub = stream.listen(got.add, onError: got.add);
    for (final t in api.DeviceEventTypeMsg.values) {
      events.add(api.DeviceEventMsg(type: t, device: _msg()));
    }
    events.addError(PlatformException(code: 'disconnected'));
    events.addError(StateError('other'));
    await pumpEventQueue();
    expect(
      got.whereType<UsbDeviceEvent>().map((e) => e.type),
      UsbDeviceEventType.values,
    );
    expect(got[4], isA<CanDeviceDisconnectedException>());
    expect(got[5], isA<StateError>());
    await sub.cancel();
  });

  test('default instance is the Pigeon platform', () {
    expect(PigeonUsbPlatform(), isA<UsbPlatform>());
    expect(adapterTypeToMsg(CanAdapterType.slcan), api.AdapterTypeMsg.slcan);
  });
}
