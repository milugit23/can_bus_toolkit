import '../core/can_config.dart';
import '../core/can_filter.dart';
import '../core/exceptions.dart';
import 'background_logging.dart';
import 'usb_can_bus.dart';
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

  /// Opens a CAN bus on [device].
  ///
  /// Request permission first ([requestPermission]); this method does not show the
  /// permission dialog. On a vehicle, open with `listenOnly: true` first to confirm
  /// the bitrate without transmitting anything (not even ACK bits).
  ///
  /// With [autoReconnect], unplugging the adapter does not close the bus: it waits in
  /// `connecting` and resumes with the same configuration, filters and periodic tasks
  /// when the same adapter is attached again and USB permission is available.
  ///
  /// If background logging already holds [device] with the same [config], the bus is
  /// shared with it and follows the logging session (no auto-reconnect).
  ///
  /// Throws [CanPermissionDeniedException] without permission,
  /// [CanDeviceDisconnectedException] if the device is gone, [CanConfigException] for
  /// options the adapter does not support, and [CanException] if the device is already
  /// open.
  ///
  /// ```dart
  /// final bus = await CanUsb.open(device,
  ///     config: const CanConfig(bitrate: CanBitrate.k500, listenOnly: true));
  /// ```
  static Future<UsbCanBus> open(
    UsbCanDevice device, {
    CanConfig config = const CanConfig(),
    bool autoReconnect = false,
  }) async {
    final caps = device.capabilities;
    if (config.listenOnly && !caps.listenOnly) {
      throw CanConfigException(
        '${device.displayName} does not support listen-only',
      );
    }
    if (config.loopback && !caps.loopback) {
      throw CanConfigException(
        '${device.displayName} does not support loopback',
      );
    }
    return openUsbCanBus(
      UsbPlatform.instance,
      device,
      config,
      autoReconnect: autoReconnect,
    );
  }

  /// Keeps a bus open in a foreground service and writes a candump `-L` log to
  /// app-specific storage ([logDirectory]). Returns the log file path.
  ///
  /// Reuses a bus already open on [device] if its configuration equals [config]. The
  /// app must declare the logging service and permissions in its manifest (see the
  /// README); otherwise this throws [CanConfigException] with the required snippet.
  /// Must be called while the app is in the foreground (Android 12+). On Android 13+
  /// request `POST_NOTIFICATIONS` first, or the notification is hidden.
  ///
  /// Logs can contain vehicle identifiers (for example VINs) and count as personal
  /// data in many jurisdictions.
  ///
  /// ```dart
  /// final path = await CanUsb.startBackgroundLogging(device,
  ///     filters: [const CanFilter(id: 0x7E8, mask: 0x7F8)]);
  /// ```
  static Future<String> startBackgroundLogging(
    UsbCanDevice device, {
    CanConfig config = const CanConfig(listenOnly: true),
    List<CanFilter> filters = const [],
    String? fileName,
    String notificationTitle = 'CAN logging',
  }) async {
    for (final f in filters) {
      f.validate();
    }
    return UsbPlatform.instance.startBackgroundLogging((
      deviceName: device.deviceName,
      config: config,
      filters: List.unmodifiable(filters),
      fileName: fileName,
      notificationTitle: notificationTitle,
    ));
  }

  /// Stops background logging. Returns the finished log path, or null if logging was
  /// not running or no frame was logged. An empty log file is removed instead of kept.
  ///
  /// ```dart
  /// final path = await CanUsb.stopBackgroundLogging();
  /// ```
  static Future<String?> stopBackgroundLogging() =>
      UsbPlatform.instance.stopBackgroundLogging();

  /// Whether background logging runs, and its progress.
  ///
  /// ```dart
  /// final status = await CanUsb.backgroundLoggingStatus();
  /// ```
  static Future<BackgroundLoggingStatus> backgroundLoggingStatus() =>
      UsbPlatform.instance.backgroundLoggingStatus();

  /// Absolute path of the directory that holds background logs.
  ///
  /// ```dart
  /// final dir = Directory(await CanUsb.logDirectory());
  /// final logs = dir.listSync().whereType<File>();
  /// ```
  static Future<String> logDirectory() => UsbPlatform.instance.logDirectory();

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
