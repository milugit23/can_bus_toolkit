import 'package:meta/meta.dart';

/// Controller state of a CAN bus connection.
///
/// ```dart
/// bus.state.listen((s) {
///   if (s.state == CanBusState.busOff) print('controller is bus-off');
/// });
/// ```
enum CanBusState {
  /// Opening the adapter or waiting for it to re-attach.
  connecting,

  /// Error active: normal operation.
  active,

  /// An error counter reached the warning level (96).
  errorWarning,

  /// An error counter reached 128; the node sends passive error flags.
  errorPassive,

  /// Transmit error counter exceeded 255; the node no longer takes part in traffic.
  busOff,

  /// The bus is closed or the adapter was removed.
  disconnected,
}

/// Transmit and receive error counters (TEC/REC) reported by the controller.
///
/// ```dart
/// final c = bus.currentState.errorCounters;
/// if (c != null && c.tx > 96) print('TX errors rising');
/// ```
@immutable
final class CanErrorCounters {
  /// Creates counters.
  ///
  /// ```dart
  /// const CanErrorCounters(tx: 0, rx: 0);
  /// ```
  const CanErrorCounters({required this.tx, required this.rx});

  /// Transmit error counter.
  final int tx;

  /// Receive error counter.
  final int rx;

  @override
  bool operator ==(Object other) =>
      other is CanErrorCounters && other.tx == tx && other.rx == rx;

  @override
  int get hashCode => Object.hash(tx, rx);

  @override
  String toString() => 'TEC=$tx REC=$rx';
}

/// A bus state plus optional error counters and a reason.
///
/// ```dart
/// const CanBusStatus(CanBusState.disconnected, reason: 'device detached');
/// ```
@immutable
final class CanBusStatus {
  /// Creates a status.
  ///
  /// ```dart
  /// const CanBusStatus(CanBusState.active);
  /// ```
  const CanBusStatus(this.state, {this.errorCounters, this.reason});

  /// Controller state.
  final CanBusState state;

  /// Error counters, or null when the adapter cannot report them.
  final CanErrorCounters? errorCounters;

  /// Human-readable cause for the change, if known.
  final String? reason;

  /// True for [CanBusState.active], [CanBusState.errorWarning] and
  /// [CanBusState.errorPassive]: frames can still be exchanged.
  ///
  /// ```dart
  /// if (bus.currentState.isOnline) await bus.send(frame);
  /// ```
  bool get isOnline =>
      state == CanBusState.active ||
      state == CanBusState.errorWarning ||
      state == CanBusState.errorPassive;

  @override
  bool operator ==(Object other) =>
      other is CanBusStatus &&
      other.state == state &&
      other.errorCounters == errorCounters &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(state, errorCounters, reason);

  @override
  String toString() {
    final parts = [
      state.name,
      if (errorCounters != null) '$errorCounters',
      ?reason,
    ];
    return 'CanBusStatus(${parts.join(', ')})';
  }
}
