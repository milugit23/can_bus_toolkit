import 'package:meta/meta.dart';

import 'adapter_capabilities.dart';

/// USB CAN adapter protocol families.
///
/// ```dart
/// if (device.adapterType.isExperimental) showExperimentalBadge();
/// ```
enum CanAdapterType {
  /// PEAK PCAN-USB (VID 0x0C72, PID 0x000C). Primary supported adapter.
  pcanUsb,

  /// SLCAN (Lawicel ASCII) over USB CDC-ACM, for example CANable. Experimental.
  slcan,

  /// gs_usb / candleLight firmware. Experimental.
  gsUsb;

  /// Whether support for this adapter family is experimental.
  ///
  /// ```dart
  /// CanAdapterType.pcanUsb.isExperimental; // false
  /// ```
  bool get isExperimental => this != CanAdapterType.pcanUsb;
}

/// An attached USB CAN adapter that the toolkit recognises.
///
/// ```dart
/// final devices = await CanUsb.listDevices();
/// for (final d in devices) {
///   print('${d.displayName} ${d.vidPid} permission=${d.hasPermission}');
/// }
/// ```
@immutable
final class UsbCanDevice {
  /// Creates a device description. Normally obtained from `CanUsb.listDevices()`.
  ///
  /// ```dart
  /// const UsbCanDevice(deviceName: '/dev/bus/usb/001/002', vendorId: 0x0C72,
  ///     productId: 0x000C, adapterType: CanAdapterType.pcanUsb,
  ///     displayName: 'PEAK PCAN-USB', hasPermission: false);
  /// ```
  const UsbCanDevice({
    required this.deviceName,
    required this.vendorId,
    required this.productId,
    required this.adapterType,
    required this.displayName,
    required this.hasPermission,
    this.manufacturerName,
    this.productName,
    this.serialNumber,
  });

  /// Android USB device path, for example `/dev/bus/usb/001/002`. Stable while the
  /// device stays attached; it changes after re-plugging.
  final String deviceName;

  /// USB vendor ID.
  final int vendorId;

  /// USB product ID.
  final int productId;

  /// Manufacturer string from the USB descriptor, if available.
  final String? manufacturerName;

  /// Product string from the USB descriptor, if available.
  final String? productName;

  /// Serial number. Android only reveals it after USB permission is granted.
  final String? serialNumber;

  /// Protocol family used to talk to the adapter.
  final CanAdapterType adapterType;

  /// Name from the device table, for example `PEAK PCAN-USB`.
  final String displayName;

  /// Whether the app held USB permission when this snapshot was taken.
  final bool hasPermission;

  /// Documented capabilities of this adapter family. An open bus reports the
  /// capabilities actually read from the device.
  ///
  /// ```dart
  /// if (device.capabilities.listenOnly) offerListenOnly();
  /// ```
  CanAdapterCapabilities get capabilities =>
      CanAdapterCapabilities.forType(adapterType);

  /// VID:PID as `0C72:000C`.
  ///
  /// ```dart
  /// print(device.vidPid);
  /// ```
  String get vidPid => '${_hex4(vendorId)}:${_hex4(productId)}';

  static String _hex4(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(4, '0');

  @override
  bool operator ==(Object other) =>
      other is UsbCanDevice &&
      other.deviceName == deviceName &&
      other.vendorId == vendorId &&
      other.productId == productId &&
      other.manufacturerName == manufacturerName &&
      other.productName == productName &&
      other.serialNumber == serialNumber &&
      other.adapterType == adapterType &&
      other.displayName == displayName &&
      other.hasPermission == hasPermission;

  @override
  int get hashCode => Object.hash(
    deviceName,
    vendorId,
    productId,
    manufacturerName,
    productName,
    serialNumber,
    adapterType,
    displayName,
    hasPermission,
  );

  @override
  String toString() => 'UsbCanDevice($displayName $vidPid at $deviceName)';
}

/// Kinds of [UsbDeviceEvent].
///
/// ```dart
/// CanUsb.deviceEvents.where((e) => e.type == UsbDeviceEventType.attached);
/// ```
enum UsbDeviceEventType {
  /// A supported adapter was plugged in.
  attached,

  /// A supported adapter was unplugged.
  detached,

  /// The user granted USB permission.
  permissionGranted,

  /// The user denied USB permission (or the device detached while asking).
  permissionDenied,
}

/// A USB attach, detach or permission event for a supported adapter.
///
/// ```dart
/// CanUsb.deviceEvents.listen((e) => print('${e.type.name}: ${e.device.displayName}'));
/// ```
@immutable
final class UsbDeviceEvent {
  /// Creates an event.
  ///
  /// ```dart
  /// UsbDeviceEvent(UsbDeviceEventType.attached, device);
  /// ```
  const UsbDeviceEvent(this.type, this.device);

  /// What happened.
  final UsbDeviceEventType type;

  /// The device concerned. For detach events [UsbCanDevice.hasPermission] is false.
  final UsbCanDevice device;

  @override
  bool operator ==(Object other) =>
      other is UsbDeviceEvent && other.type == type && other.device == device;

  @override
  int get hashCode => Object.hash(type, device);

  @override
  String toString() => 'UsbDeviceEvent(${type.name}, $device)';
}
