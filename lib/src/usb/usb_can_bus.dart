import 'dart:async';

import 'package:meta/meta.dart';

import '../core/can_bus.dart';
import '../core/can_bus_state.dart';
import '../core/can_config.dart';
import '../core/can_filter.dart';
import '../core/can_frame.dart';
import '../core/can_statistics.dart';
import '../core/exceptions.dart';
import 'adapter_capabilities.dart';
import 'bus_router.dart';
import 'frame_batch_codec.dart';
import 'usb_can_device.dart';
import 'usb_platform.dart';

/// A CAN bus on a USB adapter. Obtain one with `CanUsb.open`.
///
/// Received and sent frames, state changes and statistics come from the native
/// pipeline, which batches frames (at most every 10 ms) and computes statistics once
/// per second. Periodic transmissions and filters run natively.
///
/// Frames received before the first listener subscribes to [frames] are kept
/// (up to 1024) and delivered to that listener, so nothing is lost between `open`
/// returning and `listen`. After that, [frames] behaves like any broadcast stream.
///
/// When the adapter is unplugged the bus emits [CanBusState.disconnected] with a
/// reason and closes itself; later calls throw [CanDeviceDisconnectedException].
/// With `autoReconnect: true` it emits [CanBusState.connecting] instead, waits for the
/// same adapter, reopens it with the same configuration, filters and periodic tasks,
/// and only closes when you call [close].
///
/// ```dart
/// final bus = await CanUsb.open(device, config: const CanConfig(listenOnly: true));
/// bus.frames.listen(print);
/// bus.state.listen((s) => print('state: ${s.state.name}'));
/// // ...
/// await bus.close();
/// ```
final class UsbCanBus implements CanBus {
  UsbCanBus._(
    this._platform,
    this._router,
    this.busId,
    this.device,
    this.config,
    this.capabilities,
    this.autoReconnect,
  );

  final UsbPlatform _platform;
  final BusRouter _router;

  /// Native bus handle; unique while the app process runs.
  final int busId;

  late final _Routed _routed = _Routed(this);

  /// The adapter this bus runs on.
  final UsbCanDevice device;

  @override
  final CanConfig config;

  /// Capabilities reported by the adapter when it was opened.
  final CanAdapterCapabilities capabilities;

  /// Whether the bus reconnects automatically after the adapter is re-attached.
  final bool autoReconnect;

  late final StreamController<CanFrame> _frames = StreamController.broadcast(
    onListen: _flushEarlyFrames,
  );

  /// Frames received before anyone listened to [frames] (between `open` returning
  /// and the first `listen`), so the first frames after opening are not lost.
  List<CanFrame>? _earlyFrames = [];

  /// Upper bound for [_earlyFrames].
  static const _maxEarlyFrames = 1024;
  final StreamController<CanBusStatus> _state = StreamController.broadcast();
  final StreamController<CanBusStatistics> _statistics =
      StreamController.broadcast();
  final Set<_UsbPeriodicTask> _tasks = {};
  CanBusStatus _current = const CanBusStatus(CanBusState.connecting);
  Future<void>? _closing;
  String? _lostReason;

  @override
  Stream<CanFrame> get frames => _frames.stream;

  @override
  Stream<CanBusStatus> get state => _state.stream;

  @override
  CanBusStatus get currentState => _current;

  @override
  Stream<CanBusStatistics> get statistics => _statistics.stream;

  @override
  bool get isClosed => _closing != null;

  @override
  Future<void> send(CanFrame frame) async {
    _checkUsable();
    if (config.listenOnly) {
      throw CanConfigException('Bus is listen-only');
    }
    if (frame.isError) throw CanConfigException('Error frames cannot be sent');
    await _platform.send(busId, frame);
  }

  @override
  Future<PeriodicTask> sendPeriodic(CanFrame frame, Duration period) async {
    _checkUsable();
    if (period < const Duration(milliseconds: 1)) {
      throw CanConfigException('Period must be at least 1 ms');
    }
    if (config.listenOnly) throw CanConfigException('Bus is listen-only');
    if (frame.isError) throw CanConfigException('Error frames cannot be sent');
    final id = await _platform.startPeriodic(busId, frame, period);
    final task = _UsbPeriodicTask(this, id, frame, period);
    _tasks.add(task);
    return task;
  }

  @override
  Future<void> setFilters(List<CanFilter> filters) async {
    _checkUsable();
    for (final f in filters) {
      f.validate();
    }
    await _platform.setFilters(busId, List.unmodifiable(filters));
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      if (_lostReason == null) await _platform.close(busId);
    } on CanException {
      // Already gone natively; closing is still complete on the Dart side.
    } finally {
      _finish(const CanBusStatus(CanBusState.disconnected, reason: 'closed'));
    }
  }

  void _finish(CanBusStatus status) {
    for (final t in _tasks) {
      t._active = false;
    }
    _tasks.clear();
    _router.unregister(busId);
    if (_current != status) {
      _current = status;
      _state.add(status);
    }
    unawaited(_frames.close());
    unawaited(_state.close());
    unawaited(_statistics.close());
  }

  void _flushEarlyFrames() {
    final early = _earlyFrames;
    _earlyFrames = null;
    if (early == null) return;
    for (final f in early) {
      _frames.add(f);
    }
  }

  void _checkUsable() {
    final lost = _lostReason;
    if (lost != null) {
      throw CanDeviceDisconnectedException('Bus $busId: $lost');
    }
    if (isClosed) throw CanBusClosedException('Bus $busId is closed');
  }

  void _onBatch(RawFrameBatch batch) {
    if (isClosed) return;
    final decoded = FrameBatchCodec.decode(batch.packed, batch.count);
    final early = _earlyFrames;
    if (early != null) {
      final room = _maxEarlyFrames - early.length;
      early.addAll(
        room >= decoded.length ? decoded : decoded.take(room < 0 ? 0 : room),
      );
      return;
    }
    for (final f in decoded) {
      _frames.add(f);
    }
  }

  void _onState(BusStateUpdate update) {
    if (isClosed) return;
    final status = update.status;
    if (status.state == CanBusState.disconnected) {
      // The native session ended (device gone without auto-reconnect).
      _lostReason = status.reason ?? 'device disconnected';
      _closing = Future.value();
      _finish(status);
      return;
    }
    if (status == _current) return;
    _current = status;
    _state.add(status);
  }

  void _onStatistics(BusStatisticsUpdate update) {
    if (!isClosed) _statistics.add(update.statistics);
  }

  @override
  String toString() =>
      'UsbCanBus($busId, ${device.displayName}, ${config.bitrate.label}, '
      '${_current.state.name})';
}

final class _UsbPeriodicTask implements PeriodicTask {
  _UsbPeriodicTask(this._bus, this._id, this.frame, this.period);

  final UsbCanBus _bus;
  final int _id;
  bool _active = true;

  @override
  final CanFrame frame;

  @override
  final Duration period;

  @override
  bool get isActive => _active && !_bus.isClosed;

  @override
  Future<void> cancel() async {
    if (!_active) return;
    _active = false;
    _bus._tasks.remove(this);
    if (_bus.isClosed) return;
    try {
      await _bus._platform.stopPeriodic(_bus.busId, _id);
    } on CanException {
      // The bus went away meanwhile; the task is stopped either way.
    }
  }
}

/// Opens a bus through [platform]. Used by `CanUsb.open`.
@internal
Future<UsbCanBus> openUsbCanBus(
  UsbPlatform platform,
  UsbCanDevice device,
  CanConfig config, {
  required bool autoReconnect,
}) async {
  final router = BusRouter.of(platform)..beginOpen();
  final OpenResult result;
  try {
    await platform.prepareForOpen();
    result = await platform.open(
      device.deviceName,
      config,
      autoReconnect: autoReconnect,
    );
  } catch (_) {
    router.openFailed();
    rethrow;
  }
  final bus = UsbCanBus._(
    platform,
    router,
    result.busId,
    device,
    config,
    result.capabilities,
    autoReconnect,
  );
  router.register(bus._routed);
  return bus;
}

/// Connects the router to a bus without making the routing hooks public API.
final class _Routed implements RoutedBus {
  _Routed(this._bus);

  final UsbCanBus _bus;

  @override
  int get busId => _bus.busId;

  @override
  void onBatch(RawFrameBatch batch) => _bus._onBatch(batch);

  @override
  void onState(BusStateUpdate update) => _bus._onState(update);

  @override
  void onStatistics(BusStatisticsUpdate update) => _bus._onStatistics(update);
}
