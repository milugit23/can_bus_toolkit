import 'dart:async';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

import '../core/can_bitrate.dart';
import '../core/can_bus_state.dart';
import '../core/can_config.dart';
import '../core/can_filter.dart';
import '../core/can_frame.dart';
import '../core/can_id.dart';
import '../core/can_statistics.dart';
import '../core/exceptions.dart';
import 'adapter_capabilities.dart';
import 'background_logging.dart';
import 'generated/can_bus_toolkit_api.g.dart' as api;
import 'usb_can_device.dart';
import 'usb_platform.dart';

/// [UsbPlatform] backed by the generated Pigeon API.
@internal
final class PigeonUsbPlatform implements UsbPlatform {
  /// Creates the platform. Parameters exist for tests.
  PigeonUsbPlatform({
    api.CanUsbHostApi? hostApi,
    Stream<api.DeviceEventMsg> Function()? deviceEventSource,
    Stream<api.FrameBatchMsg> Function()? frameBatchSource,
    Stream<api.BusStateEventMsg> Function()? busStateSource,
    Stream<api.StatisticsMsg> Function()? statisticsSource,
  }) : _host = hostApi ?? api.CanUsbHostApi(),
       _deviceEventSource = deviceEventSource ?? api.deviceEvents,
       _frameBatchSource = frameBatchSource ?? api.frameBatches,
       _busStateSource = busStateSource ?? api.busStates,
       _statisticsSource = statisticsSource ?? api.statistics;

  final api.CanUsbHostApi _host;
  final Stream<api.DeviceEventMsg> Function() _deviceEventSource;
  final Stream<api.FrameBatchMsg> Function() _frameBatchSource;
  final Stream<api.BusStateEventMsg> Function() _busStateSource;
  final Stream<api.StatisticsMsg> Function() _statisticsSource;
  Stream<UsbDeviceEvent>? _deviceEvents;
  Stream<RawFrameBatch>? _frameBatches;
  Stream<BusStateUpdate>? _busStates;
  Stream<BusStatisticsUpdate>? _statistics;

  Future<void>? _reset;

  @override
  Future<void> prepareForOpen() =>
      _reset ??= guardPlatform(_host.resetEngine).catchError((Object e) {
        _reset = null;
        throw e;
      });

  @override
  Future<OpenResult> open(
    String deviceName,
    CanConfig config, {
    required bool autoReconnect,
  }) => guardPlatform(() async {
    final r = await _host.open(deviceName, configToMsg(config), autoReconnect);
    return (busId: r.busId, capabilities: capabilitiesFromMsg(r.capabilities));
  });

  @override
  Future<void> close(int busId) => guardPlatform(() => _host.close(busId));

  @override
  Future<void> send(int busId, CanFrame frame) =>
      guardPlatform(() => _host.send(busId, frameToMsg(frame)));

  @override
  Future<int> startPeriodic(int busId, CanFrame frame, Duration period) =>
      guardPlatform(
        () => _host.startPeriodic(
          busId,
          frameToMsg(frame),
          period.inMicroseconds,
        ),
      );

  @override
  Future<void> stopPeriodic(int busId, int taskId) =>
      guardPlatform(() => _host.stopPeriodic(busId, taskId));

  @override
  Future<void> setFilters(int busId, List<CanFilter> filters) => guardPlatform(
    () => _host.setFilters(busId, [
      for (final f in filters)
        api.FilterMsg(id: f.id, mask: f.mask, isExtended: f.isExtended),
    ]),
  );

  @override
  Stream<RawFrameBatch> get frameBatches =>
      _frameBatches ??= _frameBatchSource()
          .map(
            (m) => (
              busId: m.busId,
              packed: m.packed,
              count: m.count,
              dropped: m.dropped,
            ),
          )
          .transform(mapStreamErrors())
          .asBroadcastStream();

  @override
  Stream<BusStateUpdate> get busStates => _busStates ??= _busStateSource()
      .map((m) => (busId: m.busId, status: statusFromMsg(m)))
      .transform(mapStreamErrors())
      .asBroadcastStream();

  @override
  Stream<BusStatisticsUpdate> get statistics =>
      _statistics ??= _statisticsSource()
          .map((m) => (busId: m.busId, statistics: statisticsFromMsg(m)))
          .transform(mapStreamErrors())
          .asBroadcastStream();

  @override
  Future<String> startBackgroundLogging(LoggingRequest request) =>
      guardPlatform(
        () => _host.startBackgroundLogging(
          api.BackgroundLoggingRequestMsg(
            deviceName: request.deviceName,
            config: configToMsg(request.config),
            filters: [
              for (final f in request.filters)
                api.FilterMsg(id: f.id, mask: f.mask, isExtended: f.isExtended),
            ],
            fileName: request.fileName,
            notificationTitle: request.notificationTitle,
          ),
        ),
      );

  @override
  Future<String?> stopBackgroundLogging() =>
      guardPlatform(_host.stopBackgroundLogging);

  @override
  Future<BackgroundLoggingStatus> backgroundLoggingStatus() =>
      guardPlatform(() async {
        final m = await _host.backgroundLoggingStatus();
        final started = m.startedAtEpochMs;
        return BackgroundLoggingStatus(
          isRunning: m.isRunning,
          filePath: m.filePath,
          framesWritten: m.framesWritten,
          startedAt: started == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(started),
        );
      });

  @override
  Future<String> logDirectory() => guardPlatform(_host.logDirectory);

  @override
  Future<List<UsbCanDevice>> listDevices() => guardPlatform(
    () async => (await _host.listDevices()).map(deviceFromMsg).toList(),
  );

  @override
  Stream<UsbDeviceEvent> get deviceEvents =>
      _deviceEvents ??= _deviceEventSource()
          .map(
            (m) => UsbDeviceEvent(_eventType(m.type), deviceFromMsg(m.device)),
          )
          .transform(mapStreamErrors())
          .asBroadcastStream();

  @override
  Future<bool> hasPermission(String deviceName) =>
      guardPlatform(() => _host.hasPermission(deviceName));

  @override
  Future<bool> requestPermission(String deviceName) =>
      guardPlatform(() => _host.requestPermission(deviceName));

  @override
  Future<void> registerDevice(
    int vendorId,
    int productId,
    CanAdapterType type,
    String name,
  ) => guardPlatform(
    () =>
        _host.registerDevice(vendorId, productId, adapterTypeToMsg(type), name),
  );

  static UsbDeviceEventType _eventType(api.DeviceEventTypeMsg t) => switch (t) {
    api.DeviceEventTypeMsg.attached => UsbDeviceEventType.attached,
    api.DeviceEventTypeMsg.detached => UsbDeviceEventType.detached,
    api.DeviceEventTypeMsg.permissionGranted =>
      UsbDeviceEventType.permissionGranted,
    api.DeviceEventTypeMsg.permissionDenied =>
      UsbDeviceEventType.permissionDenied,
  };
}

/// Converts a Pigeon device message.
@internal
UsbCanDevice deviceFromMsg(api.UsbDeviceMsg m) => UsbCanDevice(
  deviceName: m.deviceName,
  vendorId: m.vendorId,
  productId: m.productId,
  manufacturerName: m.manufacturerName,
  productName: m.productName,
  serialNumber: m.serialNumber,
  adapterType: switch (m.adapterType) {
    api.AdapterTypeMsg.pcanUsb => CanAdapterType.pcanUsb,
    api.AdapterTypeMsg.slcan => CanAdapterType.slcan,
    api.AdapterTypeMsg.gsUsb => CanAdapterType.gsUsb,
  },
  displayName: m.displayName,
  hasPermission: m.hasPermission,
);

/// Converts an adapter type to its Pigeon message.
@internal
api.AdapterTypeMsg adapterTypeToMsg(CanAdapterType t) => switch (t) {
  CanAdapterType.pcanUsb => api.AdapterTypeMsg.pcanUsb,
  CanAdapterType.slcan => api.AdapterTypeMsg.slcan,
  CanAdapterType.gsUsb => api.AdapterTypeMsg.gsUsb,
};

/// Maps a native error to the public exception type.
@internal
CanException exceptionFromPlatform(PlatformException e) {
  final message = e.message ?? e.code;
  return switch (e.code) {
    'permissionDenied' => CanPermissionDeniedException(message, cause: e),
    'disconnected' => CanDeviceDisconnectedException(message, cause: e),
    'timeout' => CanTimeoutException(message, cause: e),
    'config' || 'unsupported' => CanConfigException(message, cause: e),
    'closed' => CanBusClosedException(message, cause: e),
    _ => CanException(message, cause: e),
  };
}

/// Runs [call] and converts [PlatformException]s with [exceptionFromPlatform].
@internal
Future<T> guardPlatform<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on PlatformException catch (e) {
    throw exceptionFromPlatform(e);
  }
}

/// Stream transformer that converts [PlatformException] errors.
@internal
StreamTransformer<T, T> mapStreamErrors<T>() =>
    StreamTransformer<T, T>.fromHandlers(
      handleError: (error, stack, sink) => sink.addError(
        error is PlatformException ? exceptionFromPlatform(error) : error,
        stack,
      ),
    );

/// Converts a configuration to its Pigeon message.
@internal
api.CanConfigMsg configToMsg(CanConfig c) => api.CanConfigMsg(
  bitrate: c.bitrate.bitsPerSecond,
  listenOnly: c.listenOnly,
  loopback: c.loopback,
);

/// Converts a frame to its Pigeon message.
@internal
api.FrameMsg frameToMsg(CanFrame f) => api.FrameMsg(
  id: f.id,
  data: Uint8List.fromList(f.data),
  dlc: f.dlc,
  isExtended: f.isExtended,
  isRtr: f.isRtr,
);

/// Converts native capabilities.
@internal
CanAdapterCapabilities capabilitiesFromMsg(api.CapabilitiesMsg m) =>
    CanAdapterCapabilities(
      listenOnly: m.listenOnly,
      loopback: m.loopback,
      errorCounters: m.errorCounters,
      hardwareTimestamps: m.hardwareTimestamps,
      busState: m.busState,
      bitrates: {
        for (final b in m.bitrates)
          for (final r in CanBitrate.values)
            if (r.bitsPerSecond == b) r,
      },
      isExperimental: m.isExperimental,
    );

/// Converts a native bus state event.
@internal
CanBusStatus statusFromMsg(api.BusStateEventMsg m) {
  final tx = m.txErrors;
  final rx = m.rxErrors;
  return CanBusStatus(
    switch (m.state) {
      api.BusStateMsg.connecting => CanBusState.connecting,
      api.BusStateMsg.active => CanBusState.active,
      api.BusStateMsg.errorWarning => CanBusState.errorWarning,
      api.BusStateMsg.errorPassive => CanBusState.errorPassive,
      api.BusStateMsg.busOff => CanBusState.busOff,
      api.BusStateMsg.disconnected => CanBusState.disconnected,
    },
    errorCounters: tx != null && rx != null
        ? CanErrorCounters(tx: tx, rx: rx)
        : null,
    reason: m.reason,
  );
}

/// Converts native statistics. Per-ID keys carry the extended flag in bit 31.
@internal
CanBusStatistics statisticsFromMsg(api.StatisticsMsg m) {
  final perId = <CanId, double>{};
  final n = m.perIdKeys.length < m.perIdRates.length
      ? m.perIdKeys.length
      : m.perIdRates.length;
  for (var i = 0; i < n; i++) {
    final key = m.perIdKeys[i];
    final ext = key & (1 << 31) != 0;
    final id = key & 0x1FFFFFFF;
    if (!ext && id > CanId.maxStandard) continue;
    perId[CanId(id, isExtended: ext)] = m.perIdRates[i];
  }
  return CanBusStatistics(
    interval: Duration(milliseconds: m.intervalMs),
    framesPerSecond: m.framesPerSecond,
    perIdRate: Map.unmodifiable(perId),
    busLoadPercent: m.busLoadPercent,
    rxFrames: m.rxFrames,
    txFrames: m.txFrames,
    errorFrames: m.errorFrames,
    droppedFrames: m.dropped,
  );
}
