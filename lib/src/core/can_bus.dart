import 'can_bus_state.dart';
import 'can_config.dart';
import 'can_filter.dart';
import 'can_frame.dart';
import 'can_statistics.dart';

/// A connection to a CAN bus.
///
/// Implemented by `UsbCanBus` (USB adapters) and
/// `VirtualCanBus` (in-memory). Higher layers (ISO-TP, OBD-II, UDS,
/// DBC) only depend on this interface.
///
/// ```dart
/// Future<void> dump(CanBus bus) async {
///   await for (final frame in bus.frames) {
///     print(frame);
///   }
/// }
/// ```
abstract interface class CanBus {
  /// Received frames (direction rx) that pass the filters, plus frames this node
  /// sent successfully (direction tx). Broadcast stream; closes when the bus closes.
  ///
  /// ```dart
  /// bus.frames.where((f) => f.direction == CanDirection.rx).listen(print);
  /// ```
  Stream<CanFrame> get frames;

  /// State changes. Broadcast stream; the last event is `disconnected`.
  ///
  /// ```dart
  /// bus.state.listen((s) => print(s.state));
  /// ```
  Stream<CanBusStatus> get state;

  /// The most recent state.
  ///
  /// ```dart
  /// if (bus.currentState.isOnline) await bus.send(frame);
  /// ```
  CanBusStatus get currentState;

  /// Statistics, normally once per second. Broadcast stream.
  ///
  /// ```dart
  /// bus.statistics.listen((s) => print(s.busLoadPercent));
  /// ```
  Stream<CanBusStatistics> get statistics;

  /// Configuration the bus was opened with.
  ///
  /// ```dart
  /// print(bus.config.bitrate.label);
  /// ```
  CanConfig get config;

  /// Whether [close] has been called.
  ///
  /// ```dart
  /// if (!bus.isClosed) await bus.close();
  /// ```
  bool get isClosed;

  /// Transmits [frame]. Completes when the adapter accepted it.
  ///
  /// Throws `CanConfigException` on a listen-only bus, `CanBusClosedException`
  /// after [close], and `CanDeviceDisconnectedException` if the adapter is gone.
  ///
  /// ```dart
  /// await bus.send(CanFrame.standard(0x7DF, [0x02, 0x01, 0x0C, 0, 0, 0, 0, 0]));
  /// ```
  Future<void> send(CanFrame frame);

  /// Transmits [frame] every [period] (at least 1 ms) until the task is cancelled
  /// or the bus closes.
  ///
  /// ```dart
  /// final task = await bus.sendPeriodic(heartbeat, const Duration(milliseconds: 100));
  /// await task.cancel();
  /// ```
  Future<PeriodicTask> sendPeriodic(CanFrame frame, Duration period);

  /// Replaces the receive filters. An empty list accepts all frames. Filters are
  /// combined with OR; transmitted frames and error frames are not filtered.
  ///
  /// ```dart
  /// await bus.setFilters([const CanFilter(id: 0x7E8, mask: 0x7F8)]);
  /// ```
  Future<void> setFilters(List<CanFilter> filters);

  /// Closes the bus, cancels periodic tasks and closes the streams. Safe to call
  /// more than once.
  ///
  /// ```dart
  /// await bus.close();
  /// ```
  Future<void> close();
}

/// A running periodic transmission created by [CanBus.sendPeriodic].
///
/// ```dart
/// final task = await bus.sendPeriodic(frame, const Duration(seconds: 1));
/// print(task.isActive); // true
/// await task.cancel();
/// ```
abstract interface class PeriodicTask {
  /// The frame being sent.
  CanFrame get frame;

  /// Interval between transmissions.
  Duration get period;

  /// False after [cancel] or after the bus closed.
  bool get isActive;

  /// Stops the transmission. Safe to call more than once.
  ///
  /// ```dart
  /// await task.cancel();
  /// ```
  Future<void> cancel();
}
