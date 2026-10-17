import 'package:meta/meta.dart';

import 'can_id.dart';

/// Traffic statistics for one measurement window, plus running totals.
///
/// Statistics describe the bus: they include frames removed by `CanBus.setFilters`.
///
/// ```dart
/// bus.statistics.listen((s) {
///   print('${s.framesPerSecond.toStringAsFixed(0)} fps, '
///       '${s.busLoadPercent.toStringAsFixed(1)} % load');
/// });
/// ```
@immutable
final class CanBusStatistics {
  /// Creates a statistics snapshot.
  ///
  /// ```dart
  /// const CanBusStatistics(interval: Duration(seconds: 1));
  /// ```
  const CanBusStatistics({
    required this.interval,
    this.framesPerSecond = 0,
    this.perIdRate = const {},
    this.busLoadPercent = 0,
    this.rxFrames = 0,
    this.txFrames = 0,
    this.errorFrames = 0,
    this.droppedFrames = 0,
  });

  /// Length of the measurement window.
  final Duration interval;

  /// All frames (rx + tx + error) per second in the window.
  final double framesPerSecond;

  /// Frames per second per ID in the window (data and remote frames only).
  final Map<CanId, double> perIdRate;

  /// Estimated bus load in the window, 0-100. See `CanBusLoad`.
  final double busLoadPercent;

  /// Received frames since the bus was opened.
  final int rxFrames;

  /// Transmitted frames since the bus was opened.
  final int txFrames;

  /// Error frames since the bus was opened.
  final int errorFrames;

  /// Frames lost between the adapter and Dart since the bus was opened.
  final int droppedFrames;

  @override
  String toString() =>
      'CanBusStatistics(${framesPerSecond.toStringAsFixed(1)} fps, '
      '${busLoadPercent.toStringAsFixed(1)} %, rx=$rxFrames, tx=$txFrames, '
      'err=$errorFrames, dropped=$droppedFrames)';
}
