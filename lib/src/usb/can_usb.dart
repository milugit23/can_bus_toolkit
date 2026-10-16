import '../core/exceptions.dart';
import 'usb_can_device.dart';
import 'usb_platform.dart';

/// Entry point for USB OTG CAN adapters on Android.
///
/// ```dart
/// final devices = await CanUsb.listDevices();
/// final pcan = devices.firstWhere((d) => d.adapterType == CanAdapterType.pcanUsb);
/// if (!await CanUsb.requestPermission(pcan)) return;
/// ```
abstract final class CanUsb {
  /// Lists attached adapters found in the device table.
  ///
  /// ```dart
  /// final devices = await CanUsb.listDevices();
  /// ```
  static Future<List<UsbCanDevice>> listDevices() =>
      UsbPlatform.instance.listDevices();

  /// Attach, detach and permission events for supported adapters. Broadcast.
  ///
  /// ```dart
  /// CanUsb.deviceEvents.listen((e) {
  ///   if (e.type == UsbDeviceEventType.attached) refreshList();
  /// });
  /// ```
  static Stream<UsbDeviceEvent> get deviceEvents =>
      UsbPlatform.instance.deviceEvents;

  /// Whether the app currently holds USB permission for [device].
  ///
  /// ```dart
  /// if (!await CanUsb.hasPermission(device)) await CanUsb.requestPermission(device);
  /// ```
  static Future<bool> hasPermission(UsbCanDevice device) =>
      UsbPlatform.instance.hasPermission(device.deviceName);

  /// Requests USB permission, showing the system dialog if needed. Returns true if
  /// granted. Concurrent calls for the same device share one dialog. Throws
  /// [CanDeviceDisconnectedException] if the device is no longer attached.
  ///
  /// ```dart
  /// final granted = await CanUsb.requestPermission(device);
  /// ```
  static Future<bool> requestPermission(UsbCanDevice device) =>
      UsbPlatform.instance.requestPermission(device.deviceName);

  /// Registers a clone adapter that speaks SLCAN over USB CDC-ACM, so it appears in
  /// [listDevices]. Registrations last until the app process ends. An existing
  /// entry for the same VID/PID is replaced.
  ///
  /// ```dart
  /// await CanUsb.registerSlcanDevice(vendorId: 0x1209, productId: 0x0001,
  ///     name: 'My SLCAN clone');
  /// ```
  static Future<void> registerSlcanDevice({
    required int vendorId,
    required int productId,
    required String name,
  }) => registerDevice(
    vendorId: vendorId,
    productId: productId,
    type: CanAdapterType.slcan,
    name: name,
  );

  /// Registers any VID/PID as an adapter of [type]. Throws [CanConfigException] for
  /// IDs outside 0x0000-0xFFFF or a blank name.
  ///
  /// ```dart
  /// await CanUsb.registerDevice(vendorId: 0x1209, productId: 0x2323,
  ///     type: CanAdapterType.gsUsb, name: 'gs_usb clone');
  /// ```
  static Future<void> registerDevice({
    required int vendorId,
    required int productId,
    required CanAdapterType type,
    required String name,
  }) async {
    if (vendorId < 0 ||
        vendorId > 0xFFFF ||
        productId < 0 ||
        productId > 0xFFFF) {
      throw CanConfigException('VID/PID must be in 0x0000-0xFFFF');
    }
    if (name.trim().isEmpty) {
      throw CanConfigException('Device name must not be blank');
    }
    await UsbPlatform.instance.registerDevice(vendorId, productId, type, name);
  }
}
