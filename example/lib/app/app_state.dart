import 'dart:async';
import 'dart:io';

import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:flutter/foundation.dart';

import '../demo/simulated_vehicle.dart';
import 'frame_store.dart';
import 'saved_commands.dart';

/// A periodic transmission started from the app.
class ActivePeriodic {
  ActivePeriodic(this.label, this.task);
  final String label;
  final PeriodicTask task;
}

/// Connection, device list and recording state shared by all screens.
class AppState extends ChangeNotifier {
  AppState(this.settings);

  final Settings settings;
  final FrameStore frames = FrameStore();

  List<UsbCanDevice> devices = [];
  String? deviceError;
  StreamSubscription<UsbDeviceEvent>? _deviceEvents;

  CanBus? bus;
  UsbCanDevice? device;
  SimulatedVehicle? demo;
  CanConfig config = const CanConfig();
  bool autoReconnect = false;
  CanBusStatus status = const CanBusStatus(CanBusState.disconnected);
  CanBusStatistics? statistics;
  final List<ActivePeriodic> periodic = [];
  final List<StreamSubscription<Object?>> _busSubs = [];

  IOSink? _recordSink;
  CandumpLogWriter? _recorder;
  String? recordingPath;

  bool get isConnected => bus != null && !bus!.isClosed;
  bool get isDemo => demo != null;
  String get connectionLabel => isDemo
      ? 'Demo vehicle'
      : device == null
      ? 'Not connected'
      : device!.displayName;

  Future<void> init() async {
    for (final line in settings.customDevices) {
      final p = line.split(':');
      if (p.length < 4) continue;
      try {
        await CanUsb.registerDevice(
          vendorId: int.parse(p[0], radix: 16),
          productId: int.parse(p[1], radix: 16),
          type: CanAdapterType.values.byName(p[2]),
          name: p.sublist(3).join(':'),
        );
      } on Object {
        // Plugin not available (tests) or invalid entry; skip.
      }
    }
    try {
      _deviceEvents = CanUsb.deviceEvents.listen((e) {
        unawaited(refreshDevices());
      }, onError: (Object _) {});
    } on Object {
      // No platform implementation (widget tests).
    }
    await refreshDevices();
  }

  Future<void> refreshDevices() async {
    try {
      devices = await CanUsb.listDevices();
      deviceError = null;
    } on Object catch (e) {
      devices = [];
      deviceError = 'USB unavailable: $e';
    }
    notifyListeners();
  }

  Future<bool> requestPermission(UsbCanDevice d) async {
    final granted = await CanUsb.requestPermission(d);
    await refreshDevices();
    return granted;
  }

  Future<void> addCustomDevice(
    int vid,
    int pid,
    CanAdapterType type,
    String name,
  ) async {
    await CanUsb.registerDevice(
      vendorId: vid,
      productId: pid,
      type: type,
      name: name,
    );
    String hex(int v) => v.toRadixString(16).padLeft(4, '0');
    await settings.saveCustomDevices([
      ...settings.customDevices,
      '${hex(vid)}:${hex(pid)}:${type.name}:$name',
    ]);
    await refreshDevices();
  }

  Future<void> connectUsb(
    UsbCanDevice d,
    CanConfig c, {
    required bool autoReconnect,
  }) async {
    await disconnect();
    final b = await CanUsb.open(d, config: c, autoReconnect: autoReconnect);
    device = d;
    this.autoReconnect = autoReconnect;
    _attach(b, c);
  }

  Future<void> startDemo(CanConfig c) async {
    await disconnect();
    final vehicle = await SimulatedVehicle.start();
    demo = vehicle;
    _attach(vehicle.openBus(c), c);
  }

  /// Opens the current adapter (or demo network) at another bitrate; used by OBD
  /// auto-detect. The previous bus is closed first.
  Future<CanBus> openAt(CanBitrate bitrate, {required bool listenOnly}) async {
    final c = CanConfig(bitrate: bitrate, listenOnly: listenOnly);
    await _detachBus();
    final vehicle = demo;
    if (vehicle != null) return vehicle.openBus(c);
    final d = device;
    if (d == null) throw CanException('No adapter selected');
    return CanUsb.open(d, config: c);
  }

  /// Makes [b] the current bus (after auto-detect).
  void adopt(CanBus b) => _attach(b, b.config);

  void _attach(CanBus b, CanConfig c) {
    bus = b;
    config = c;
    status = b.currentState;
    statistics = null;
    frames.clear();
    _busSubs
      ..add(b.frames.listen(_onFrame))
      ..add(
        b.state.listen((s) {
          status = s;
          if (s.state == CanBusState.disconnected && b.isClosed) {
            periodic.clear();
          }
          notifyListeners();
        }),
      )
      ..add(
        b.statistics.listen((s) {
          statistics = s;
          notifyListeners();
        }),
      );
    unawaited(settings.markConnected());
    notifyListeners();
  }

  void _onFrame(CanFrame f) {
    frames.add(f);
    _recorder?.write(f);
  }

  Future<void> _detachBus() async {
    for (final s in _busSubs) {
      await s.cancel();
    }
    _busSubs.clear();
    for (final p in periodic) {
      await p.task.cancel();
    }
    periodic.clear();
    final b = bus;
    bus = null;
    await b?.close();
  }

  Future<void> disconnect() async {
    await stopRecording();
    await _detachBus();
    await demo?.stop();
    demo = null;
    device = null;
    status = const CanBusStatus(CanBusState.disconnected);
    statistics = null;
    notifyListeners();
  }

  Future<void> addPeriodic(
    String label,
    CanFrame frame,
    Duration period,
  ) async {
    final task = await bus!.sendPeriodic(frame, period);
    periodic.add(ActivePeriodic(label, task));
    notifyListeners();
  }

  Future<void> stopPeriodic(ActivePeriodic p) async {
    await p.task.cancel();
    periodic.remove(p);
    notifyListeners();
  }

  // In-app recording (works on every bus, including demo mode).
  bool get isRecording => _recorder != null;

  Future<void> startRecording() async {
    final dir = Directory(await logDirectory());
    await dir.create(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(
      RegExp(r'[:.]'),
      '-',
    );
    final file = File('${dir.path}/app_$stamp.log');
    _recordSink = file.openWrite();
    _recorder = CandumpLogWriter(
      _recordSink!,
      startTime: DateTime.now().subtract(_busElapsed()),
    );
    recordingPath = file.path;
    notifyListeners();
  }

  Duration _busElapsed() {
    final b = bus;
    return b is VirtualCanBus ? b.elapsed : Duration.zero;
  }

  Future<void> stopRecording() async {
    final sink = _recordSink;
    final recorder = _recorder;
    final path = recordingPath;
    _recorder = null;
    _recordSink = null;
    await sink?.flush();
    await sink?.close();
    // Nothing was recorded: drop the empty file instead of listing it.
    if (recorder != null && recorder.linesWritten == 0 && path != null) {
      final file = File(path);
      if (file.existsSync()) await file.delete();
    }
    notifyListeners();
  }

  Future<String> logDirectory() async {
    try {
      return await CanUsb.logDirectory();
    } on Object {
      return Directory.systemTemp.path;
    }
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    // disconnect() completes asynchronously and may finish after dispose().
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_deviceEvents?.cancel());
    unawaited(disconnect());
    frames.dispose();
    super.dispose();
  }
}
