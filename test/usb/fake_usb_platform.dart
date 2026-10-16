import 'dart:async';

import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:can_bus_toolkit/usb.dart';

/// In-memory [UsbPlatform] for Dart tests.
class FakeUsbPlatform implements UsbPlatform {
  final List<UsbCanDevice> devices = [];
  final Set<String> permitted = {};
  final StreamController<UsbDeviceEvent> events = StreamController.broadcast();
  final List<(int, int, CanAdapterType, String)> registered = [];
  bool grantOnRequest = true;
  int permissionRequests = 0;

  @override
  Future<List<UsbCanDevice>> listDevices() async => List.of(devices);

  @override
  Stream<UsbDeviceEvent> get deviceEvents => events.stream;

  @override
  Future<bool> hasPermission(String deviceName) async =>
      permitted.contains(deviceName);

  @override
  Future<bool> requestPermission(String deviceName) async {
    permissionRequests++;
    if (grantOnRequest) permitted.add(deviceName);
    return permitted.contains(deviceName);
  }

  @override
  Future<void> registerDevice(
    int vendorId,
    int productId,
    CanAdapterType type,
    String name,
  ) async {
    registered.add((vendorId, productId, type, name));
  }
}

const pcanDevice = UsbCanDevice(
  deviceName: '/dev/bus/usb/001/002',
  vendorId: 0x0C72,
  productId: 0x000C,
  adapterType: CanAdapterType.pcanUsb,
  displayName: 'PEAK PCAN-USB',
  hasPermission: false,
);
