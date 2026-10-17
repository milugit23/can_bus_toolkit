import 'dart:async';

import 'package:clock/clock.dart';

import 'can_bus.dart';
import 'can_bus_state.dart';
import 'can_config.dart';
import 'can_filter.dart';
import 'can_frame.dart';
import 'can_statistics.dart';
import 'exceptions.dart';
import 'statistics_calculator.dart';

/// An in-memory CAN network connecting several [VirtualCanBus] instances.
///
/// A frame sent on one bus is received by every other open bus on the network
/// that runs at the same bitrate. Buses at a different bitrate receive an error
/// frame instead, which models what a real controller sees. Use it to test
/// ISO-TP/OBD/UDS code or to simulate an ECU without hardware.
///
/// ```dart
/// final network = VirtualCanNetwork();
/// final tester = network.createBus(name: 'tester');
/// final ecu = network.createBus(name: 'ecu');
/// ecu.frames.listen((f) => print('ECU got $f'));
/// await tester.send(CanFrame.standard(0x7DF, [0x02, 0x01, 0x00]));
/// ```
final class VirtualCanNetwork {
  /// Creates an empty network.
  ///
  /// With [requireAck], a frame is only delivered (and echoed as tx) when at least
  /// one other open, non-listen-only bus runs at the same bitrate; otherwise the
  /// sender goes error-passive, like a real node without an ACK. Off by default so
  /// a single bus can be used on its own.
  ///
  /// ```dart
  /// final network = VirtualCanNetwork(requireAck: true);
  /// ```
  VirtualCanNetwork({this.requireAck = false});

  /// Whether transmission needs an acknowledging peer. See the constructor.
  final bool requireAck;

  final List<VirtualCanBus> _buses = [];

  /// Open buses on this network.
  ///
  /// ```dart
  /// print(network.buses.length);
  /// ```
  List<VirtualCanBus> get buses => List.unmodifiable(_buses);

  /// Creates and opens a bus on this network.
  ///
  /// ```dart
  /// final ecu = network.createBus(name: 'ecu', config: const CanConfig());
  /// ```
  VirtualCanBus createBus({
    String name = 'vcan0',
    CanConfig config = const CanConfig(),
  }) {
    final bus = VirtualCanBus._(this, name, config);
    _buses.add(bus);
    return bus;
  }

  /// Closes every bus on the network.
  ///
  /// ```dart
  /// await network.close();
  /// ```
  Future<void> close() async {
    for (final bus in List.of(_buses)) {
      await bus.close();
    }
  }

  void _remove(VirtualCanBus bus) => _buses.remove(bus);

  bool _transmit(VirtualCanBus sender, CanFrame frame) {
    final peers = _buses.where((b) => !identical(b, sender) && !b.isClosed);
    final sameRate = peers.where(
      (b) => b.config.bitrate == sender.config.bitrate,
    );
    if (requireAck && !sameRate.any((b) => !b.config.listenOnly)) {
      return false;
    }
    for (final peer in peers) {
      if (peer.config.bitrate == sender.config.bitrate) {
        peer._receive(frame);
      } else {
        peer._receive(_bitrateMismatchError);
      }
    }
    return true;
  }

  // SocketCAN CAN_ERR_PROT (0x08) with "form error" detail, a plausible view of a
  // frame at the wrong bitrate.
  static final _bitrateMismatchError = CanFrame(
    id: 0x08,
    isError: true,
    data: const [0, 0, 0x02, 0, 0, 0, 0, 0],
    direction: CanDirection.rx,
  );
}

/// An in-memory [CanBus], either standalone or part of a [VirtualCanNetwork].
///
/// ```dart
/// final bus = VirtualCanBus();
/// bus.frames.listen(print);
/// bus.inject(CanFrame.standard(0x7E8, [0x04, 0x41, 0x0C, 0x1A, 0xF8]));
/// ```
final class VirtualCanBus implements CanBus {
  /// Creates a standalone bus on its own private network.
  ///
  /// ```dart
  /// final bus = VirtualCanBus(config: const CanConfig(loopback: true));
  /// ```
  factory VirtualCanBus({
    String name = 'vcan0',
    CanConfig config = const CanConfig(),
  }) => VirtualCanNetwork().createBus(name: name, config: config);

  VirtualCanBus._(this._network, this.name, this.config)
    : _stats = StatisticsCalculator(config.bitrate) {
    _clock.start();
    _statistics = StreamController<CanBusStatistics>.broadcast(
      onListen: _startStatistics,
      onCancel: _stopStatistics,
    );
  }

  final VirtualCanNetwork _network;

  /// Interface name, used in logs.
  final String name;

  @override
  final CanConfig config;

  final Stopwatch _clock = clock.stopwatch();
  final StatisticsCalculator _stats;
  final StreamController<CanFrame> _frames = StreamController.broadcast();
  final StreamController<CanBusStatus> _state = StreamController.broadcast();
  late final StreamController<CanBusStatistics> _statistics;
  final Set<_VirtualPeriodicTask> _tasks = {};
  List<CanFilter> _filters = const [];
  CanBusStatus _currentState = const CanBusStatus(CanBusState.active);
  Timer? _statisticsTimer;
  Stopwatch? _statisticsWindow;
  Future<void>? _closing;

  /// How often [statistics] emits. Defaults to one second.
  ///
  /// ```dart
  /// bus.statisticsInterval = const Duration(milliseconds: 250);
  /// ```
  Duration statisticsInterval = const Duration(seconds: 1);

  @override
  Stream<CanFrame> get frames => _frames.stream;

  @override
  Stream<CanBusStatus> get state => _state.stream;

  @override
  CanBusStatus get currentState => _currentState;

  @override
  Stream<CanBusStatistics> get statistics => _statistics.stream;

  @override
  bool get isClosed => _closing != null;

  /// Time since the bus was created, used as frame timestamp.
  ///
  /// ```dart
  /// print(bus.elapsed.inMilliseconds);
  /// ```
  Duration get elapsed => _clock.elapsed;

  @override
  Future<void> send(CanFrame frame) async {
    _checkOpen();
    if (config.listenOnly) {
      throw CanConfigException('Bus $name is listen-only');
    }
    if (frame.isError) {
      throw CanConfigException('Error frames cannot be sent');
    }
    if (!_currentState.isOnline) {
      throw CanException('Bus $name is ${_currentState.state.name}');
    }
    final acked = _network._transmit(
      this,
      frame.copyWith(direction: CanDirection.rx),
    );
    if (!acked) {
      setState(
        const CanBusStatus(
          CanBusState.errorPassive,
          errorCounters: CanErrorCounters(tx: 128, rx: 0),
          reason: 'no ACK',
        ),
      );
      return;
    }
    final tx = frame.copyWith(direction: CanDirection.tx, timestamp: elapsed);
    _stats.record(tx);
    _frames.add(tx);
    if (config.loopback) _receive(frame.copyWith(direction: CanDirection.rx));
  }

  @override
  Future<PeriodicTask> sendPeriodic(CanFrame frame, Duration period) async {
    _checkOpen();
    if (period < const Duration(milliseconds: 1)) {
      throw CanConfigException('Period must be at least 1 ms');
    }
    if (config.listenOnly) {
      throw CanConfigException('Bus $name is listen-only');
    }
    final task = _VirtualPeriodicTask(this, frame, period);
    _tasks.add(task);
    return task;
  }

  @override
  Future<void> setFilters(List<CanFilter> filters) async {
    _checkOpen();
    for (final f in filters) {
      f.validate();
    }
    _filters = List.unmodifiable(filters);
  }

  /// Delivers [frame] to this bus as a received frame, without a peer.
  ///
  /// ```dart
  /// bus.inject(CanFrame.standard(0x7E8, [0x03, 0x41, 0x0D, 0x32]));
  /// ```
  void inject(CanFrame frame) {
    _checkOpen();
    _receive(frame.copyWith(direction: CanDirection.rx));
  }

  /// Forces a state change, for example to test bus-off handling.
  ///
  /// ```dart
  /// bus.setState(const CanBusStatus(CanBusState.busOff));
  /// ```
  void setState(CanBusStatus status) {
    if (isClosed || status == _currentState) return;
    _currentState = status;
    _state.add(status);
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    for (final task in List.of(_tasks)) {
      task._stop();
    }
    _stopStatistics();
    _network._remove(this);
    _currentState = const CanBusStatus(
      CanBusState.disconnected,
      reason: 'closed',
    );
    _state.add(_currentState);
    // Not awaited: a broadcast close() does not complete while a listener is paused
    // (for example inside `await for`), which would deadlock close().
    unawaited(_frames.close());
    unawaited(_state.close());
    unawaited(_statistics.close());
  }

  void _receive(CanFrame frame) {
    if (isClosed) return;
    final rx = frame.copyWith(timestamp: elapsed);
    // Statistics describe the bus, so they count frames the filters remove.
    _stats.record(rx);
    if (CanFilter.matchesAny(_filters, rx)) _frames.add(rx);
  }

  void _checkOpen() {
    if (isClosed) throw CanBusClosedException('Bus $name is closed');
  }

  void _startStatistics() {
    _statisticsWindow = clock.stopwatch()..start();
    _statisticsTimer = Timer.periodic(statisticsInterval, (_) {
      final window = _statisticsWindow!;
      final stats = _stats.snapshot(window.elapsed);
      window.reset();
      _statistics.add(stats);
    });
  }

  void _stopStatistics() {
    _statisticsTimer?.cancel();
    _statisticsTimer = null;
    _statisticsWindow = null;
  }
}

final class _VirtualPeriodicTask implements PeriodicTask {
  _VirtualPeriodicTask(this._bus, this.frame, this.period) {
    _timer = Timer.periodic(period, (_) => _fire());
  }

  final VirtualCanBus _bus;
  late final Timer _timer;

  @override
  final CanFrame frame;

  @override
  final Duration period;

  @override
  bool get isActive => _timer.isActive;

  void _fire() {
    // Send failures (bus-off, no ACK) do not stop the task, matching hardware
    // adapters that keep their periodic schedule.
    _bus.send(frame).catchError((Object _) {});
  }

  void _stop() {
    _timer.cancel();
    _bus._tasks.remove(this);
  }

  @override
  Future<void> cancel() async => _stop();
}
