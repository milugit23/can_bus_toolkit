import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../core/can_bus_state.dart';
import '../core/can_config.dart';
import '../core/can_filter.dart';
import '../core/can_frame.dart';
import '../core/can_statistics.dart';
import 'adapter_capabilities.dart';
import 'background_logging.dart';
import 'pigeon_usb_platform.dart';
import 'usb_can_device.dart';

/// Result of opening a bus natively.
@internal
typedef OpenResult = ({int busId, CanAdapterCapabilities capabilities});

/// Packed frames for one bus, as delivered by the native batcher.
@internal
typedef RawFrameBatch = ({int busId, Uint8List packed, int count, int dropped});

/// A state change of one bus.
@internal
typedef BusStateUpdate = ({int busId, CanBusStatus status});

/// A statistics snapshot of one bus.
@internal
typedef BusStatisticsUpdate = ({int busId, CanBusStatistics statistics});

/// Background logging start parameters.
@internal
typedef LoggingRequest = ({
  String deviceName,
  CanConfig config,
  List<CanFilter> filters,
  String? fileName,
  String notificationTitle,
});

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

  /// Called before the first [open] of this Dart isolate: releases buses an earlier
  /// isolate of the same engine left open (hot restart).
  Future<void> prepareForOpen();

  /// Opens a bus on [deviceName].
  Future<OpenResult> open(
    String deviceName,
    CanConfig config, {
    required bool autoReconnect,
  });

  /// Releases the Dart side of a bus.
  Future<void> close(int busId);

  /// Transmits a frame.
  Future<void> send(int busId, CanFrame frame);

  /// Starts a native periodic transmission; returns its task ID.
  Future<int> startPeriodic(int busId, CanFrame frame, Duration period);

  /// Stops a periodic transmission.
  Future<void> stopPeriodic(int busId, int taskId);

  /// Replaces the receive filters of a bus.
  Future<void> setFilters(int busId, List<CanFilter> filters);

  /// Frame batches for all buses.
  Stream<RawFrameBatch> get frameBatches;

  /// State changes for all buses.
  Stream<BusStateUpdate> get busStates;

  /// Statistics for all buses.
  Stream<BusStatisticsUpdate> get statistics;

  /// Starts background logging; returns the log file path.
  Future<String> startBackgroundLogging(LoggingRequest request);

  /// Stops background logging; returns the log file path, or null if nothing was
  /// running or logged.
  Future<String?> stopBackgroundLogging();

  /// Current background logging state.
  Future<BackgroundLoggingStatus> backgroundLoggingStatus();

  /// Directory that holds background logs.
  Future<String> logDirectory();
}
