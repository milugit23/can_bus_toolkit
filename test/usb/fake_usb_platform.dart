import 'dart:async';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/usb/frame_batch_codec.dart';
import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:can_bus_toolkit/usb.dart';

/// In-memory [UsbPlatform] for Dart tests: records calls and lets tests push
/// native events.
class FakeUsbPlatform implements UsbPlatform {
  final List<UsbCanDevice> devices = [];
  final Set<String> permitted = {};
  final StreamController<UsbDeviceEvent> events = StreamController.broadcast();
  final List<(int, int, CanAdapterType, String)> registered = [];
  bool grantOnRequest = true;
  int permissionRequests = 0;

  // Bus side.
  late final StreamController<RawFrameBatch> batchesCtl =
      StreamController.broadcast(
        onListen: () => listeners++,
        onCancel: () => listeners--,
      );
  final StreamController<BusStateUpdate> statesCtl =
      StreamController.broadcast();
  final StreamController<BusStatisticsUpdate> statsCtl =
      StreamController.broadcast();
  int listeners = 0;
  int nextBusId = 1;
  int nextTaskId = 100;
  Object? openError;
  Object? sendError;
  Object? closeError;
  final List<(String, CanConfig, bool)> opens = [];
  final List<int> closes = [];
  final List<(int, CanFrame)> sent = [];
  final List<(int, int, CanFrame, Duration)> periodicStarted = [];
  final List<(int, int)> periodicStopped = [];
  final List<(int, List<CanFilter>)> filterCalls = [];

  /// Called inside open(), before it returns, to simulate early native events.
  void Function(int busId)? onOpen;

  // Logging side.
  LoggingRequest? loggingRequest;
  BackgroundLoggingStatus status = const BackgroundLoggingStatus(
    isRunning: false,
    framesWritten: 0,
  );

  void pushFrames(int busId, List<CanFrame> frames, {int dropped = 0}) =>
      batchesCtl.add((
        busId: busId,
        packed: FrameBatchCodec.encode(frames),
        count: frames.length,
        dropped: dropped,
      ));

  void pushState(int busId, CanBusStatus status) =>
      statesCtl.add((busId: busId, status: status));

  void pushStats(int busId, CanBusStatistics stats) =>
      statsCtl.add((busId: busId, statistics: stats));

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

  int prepareCalls = 0;

  @override
  Future<void> prepareForOpen() async => prepareCalls++;

  @override
  Future<OpenResult> open(
    String deviceName,
    CanConfig config, {
    required bool autoReconnect,
  }) async {
    opens.add((deviceName, config, autoReconnect));
    if (openError != null) throw openError!;
    final id = nextBusId++;
    onOpen?.call(id);
    return (
      busId: id,
      capabilities: CanAdapterCapabilities.forType(CanAdapterType.pcanUsb),
    );
  }

  @override
  Future<void> close(int busId) async {
    closes.add(busId);
    if (closeError != null) throw closeError!;
  }

  @override
  Future<void> send(int busId, CanFrame frame) async {
    if (sendError != null) throw sendError!;
    sent.add((busId, frame));
  }

  @override
  Future<int> startPeriodic(int busId, CanFrame frame, Duration period) async {
    final id = nextTaskId++;
    periodicStarted.add((busId, id, frame, period));
    return id;
  }

  @override
  Future<void> stopPeriodic(int busId, int taskId) async {
    periodicStopped.add((busId, taskId));
    if (closeError != null) throw closeError!;
  }

  @override
  Future<void> setFilters(int busId, List<CanFilter> filters) async =>
      filterCalls.add((busId, filters));

  @override
  Stream<RawFrameBatch> get frameBatches => batchesCtl.stream;

  @override
  Stream<BusStateUpdate> get busStates => statesCtl.stream;

  @override
  Stream<BusStatisticsUpdate> get statistics => statsCtl.stream;

  @override
  Future<String> startBackgroundLogging(LoggingRequest request) async {
    loggingRequest = request;
    return '/data/logs/${request.fileName ?? 'can.log'}';
  }

  @override
  Future<String?> stopBackgroundLogging() async =>
      loggingRequest == null ? null : '/data/logs/can.log';

  @override
  Future<BackgroundLoggingStatus> backgroundLoggingStatus() async => status;

  @override
  Future<String> logDirectory() async => '/data/logs';
}

const pcanDevice = UsbCanDevice(
  deviceName: '/dev/bus/usb/001/002',
  vendorId: 0x0C72,
  productId: 0x000C,
  adapterType: CanAdapterType.pcanUsb,
  displayName: 'PEAK PCAN-USB',
  hasPermission: false,
);

const slcanDevice = UsbCanDevice(
  deviceName: '/dev/bus/usb/001/003',
  vendorId: 0x16D0,
  productId: 0x117E,
  adapterType: CanAdapterType.slcan,
  displayName: 'CANable (SLCAN)',
  hasPermission: true,
);
