// Pigeon definition for the Dart <-> Kotlin boundary.
// Regenerate with: dart run pigeon --input pigeons/can_bus_toolkit_api.dart
// Generated types stay internal; the public Dart API maps them to its own types.

// ignore_for_file: public_member_api_docs

import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/usb/generated/can_bus_toolkit_api.g.dart',
    dartPackageName: 'can_bus_toolkit',
    kotlinOut:
        'android/src/main/kotlin/com/ahmadhussain/can_bus_toolkit/generated/CanBusToolkitApi.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.ahmadhussain.can_bus_toolkit.generated',
      errorClassName: 'CanBusToolkitError',
    ),
  ),
)
enum AdapterTypeMsg { pcanUsb, slcan, gsUsb }

enum BusStateMsg {
  connecting,
  active,
  errorWarning,
  errorPassive,
  busOff,
  disconnected,
}

enum DeviceEventTypeMsg {
  attached,
  detached,
  permissionGranted,
  permissionDenied,
}

/// Error codes used in CanBusToolkitError.code. Dart maps them to exceptions.
enum ErrorCodeMsg {
  permissionDenied,
  disconnected,
  timeout,
  config,
  alreadyOpen,
  closed,
  io,
  unsupported,
}

class UsbDeviceMsg {
  UsbDeviceMsg({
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

  String deviceName;
  int vendorId;
  int productId;
  String? manufacturerName;
  String? productName;
  String? serialNumber;
  AdapterTypeMsg adapterType;
  String displayName;
  bool hasPermission;
}

class CapabilitiesMsg {
  CapabilitiesMsg({
    required this.listenOnly,
    required this.loopback,
    required this.errorCounters,
    required this.hardwareTimestamps,
    required this.busState,
    required this.bitrates,
    required this.isExperimental,
  });

  bool listenOnly;
  bool loopback;
  bool errorCounters;
  bool hardwareTimestamps;
  bool busState;
  List<int> bitrates;
  bool isExperimental;
}

class CanConfigMsg {
  CanConfigMsg({
    required this.bitrate,
    required this.listenOnly,
    required this.loopback,
  });

  int bitrate;
  bool listenOnly;
  bool loopback;
}

class FrameMsg {
  FrameMsg({
    required this.id,
    required this.data,
    required this.dlc,
    required this.isExtended,
    required this.isRtr,
  });

  int id;
  Uint8List data;
  int dlc;
  bool isExtended;
  bool isRtr;
}

class FilterMsg {
  FilterMsg({required this.id, required this.mask, required this.isExtended});

  int id;
  int mask;
  bool isExtended;
}

class OpenResultMsg {
  OpenResultMsg({required this.busId, required this.capabilities});

  int busId;
  CapabilitiesMsg capabilities;
}

class BackgroundLoggingRequestMsg {
  BackgroundLoggingRequestMsg({
    required this.deviceName,
    required this.config,
    required this.filters,
    required this.notificationTitle,
    this.fileName,
  });

  String deviceName;
  CanConfigMsg config;
  List<FilterMsg> filters;
  String? fileName;
  String notificationTitle;
}

class BackgroundLoggingStatusMsg {
  BackgroundLoggingStatusMsg({
    required this.isRunning,
    required this.framesWritten,
    this.filePath,
    this.startedAtEpochMs,
  });

  bool isRunning;
  String? filePath;
  int framesWritten;
  int? startedAtEpochMs;
}

/// Received frames for one bus, packed as 24-byte little-endian records:
/// id u32, flags u8 (bit0 ext, bit1 rtr, bit2 err, bit3 tx), dlc u8, reserved u16,
/// timestamp i64 (microseconds since open), data 8 bytes.
class FrameBatchMsg {
  FrameBatchMsg({
    required this.busId,
    required this.packed,
    required this.count,
    required this.dropped,
  });

  int busId;
  Uint8List packed;
  int count;
  int dropped;
}

class DeviceEventMsg {
  DeviceEventMsg({required this.type, required this.device});

  DeviceEventTypeMsg type;
  UsbDeviceMsg device;
}

class BusStateEventMsg {
  BusStateEventMsg({
    required this.busId,
    required this.state,
    this.txErrors,
    this.rxErrors,
    this.reason,
  });

  int busId;
  BusStateMsg state;
  int? txErrors;
  int? rxErrors;
  String? reason;
}

class StatisticsMsg {
  StatisticsMsg({
    required this.busId,
    required this.intervalMs,
    required this.framesPerSecond,
    required this.busLoadPercent,
    required this.rxFrames,
    required this.txFrames,
    required this.errorFrames,
    required this.dropped,
    required this.perIdKeys,
    required this.perIdRates,
  });

  int busId;
  int intervalMs;
  double framesPerSecond;
  double busLoadPercent;
  int rxFrames;
  int txFrames;
  int errorFrames;
  int dropped;

  /// id | (isExtended ? 1 << 31 : 0)
  List<int> perIdKeys;
  List<double> perIdRates;
}

@HostApi()
abstract class CanUsbHostApi {
  List<UsbDeviceMsg> listDevices();

  bool hasPermission(String deviceName);

  @async
  bool requestPermission(String deviceName);

  void registerDevice(
    int vendorId,
    int productId,
    AdapterTypeMsg type,
    String name,
  );

  @async
  OpenResultMsg open(
    String deviceName,
    CanConfigMsg config,
    bool autoReconnect,
  );

  @async
  void close(int busId);

  @async
  void send(int busId, FrameMsg frame);

  /// Returns a task ID unique within the bus.
  int startPeriodic(int busId, FrameMsg frame, int periodMicros);

  void stopPeriodic(int busId, int taskId);

  void setFilters(int busId, List<FilterMsg> filters);

  @async
  String startBackgroundLogging(BackgroundLoggingRequestMsg request);

  @async
  String? stopBackgroundLogging();

  BackgroundLoggingStatusMsg backgroundLoggingStatus();

  @async
  String logDirectory();

  /// Releases every bus this engine opened (used after a Dart hot restart).
  @async
  void resetEngine();
}

@EventChannelApi()
abstract class CanUsbEventApi {
  FrameBatchMsg frameBatches();

  DeviceEventMsg deviceEvents();

  BusStateEventMsg busStates();

  StatisticsMsg statistics();
}
