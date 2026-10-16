import 'package:meta/meta.dart';

import 'pigeon_usb_platform.dart';
import 'usb_can_device.dart';

/// Internal seam between the public USB API and the platform channel.
///
/// Tests replace [instance] with a fake; production code uses [PigeonUsbPlatform].
@internal
abstract class UsbPlatform {
  /// The active implementation.
  static UsbPlatform instance = PigeonUsbPlatform();

  /// Lists attached supported adapters.
  Future<List<UsbCanDevice>> listDevices();

  /// Attach, detach and permission events.
  Stream<UsbDeviceEvent> get deviceEvents;

  /// Whether the app holds permission for [deviceName].
  Future<bool> hasPermission(String deviceName);

  /// Requests permission for [deviceName], showing the system dialog if needed.
  Future<bool> requestPermission(String deviceName);

  /// Adds a VID/PID to the native device table.
  Future<void> registerDevice(
    int vendorId,
    int productId,
    CanAdapterType type,
    String name,
  );
}
