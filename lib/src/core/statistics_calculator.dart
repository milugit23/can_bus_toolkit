import 'package:meta/meta.dart';

import 'bus_load.dart';
import 'can_bitrate.dart';
import 'can_frame.dart';
import 'can_id.dart';
import 'can_statistics.dart';

/// Accumulates frames and produces [CanBusStatistics] snapshots.
///
/// Used by Dart-side buses; USB buses compute statistics natively with the same
/// formula.
@internal
final class StatisticsCalculator {
  /// Creates a calculator for a bus running at [bitrate].
  StatisticsCalculator(this.bitrate);

  /// Bitrate used for the bus-load estimate.
  final CanBitrate bitrate;

  int _rx = 0;
  int _tx = 0;
  int _errors = 0;
  int _windowFrames = 0;
  int _windowBits = 0;
  final Map<CanId, int> _windowPerId = {};

  /// Counts [frame] in the totals and in the current window.
  void record(CanFrame frame) {
    if (frame.isError) {
      _errors++;
    } else if (frame.direction == CanDirection.rx) {
      _rx++;
    } else {
      _tx++;
    }
    _windowFrames++;
    _windowBits += CanBusLoad.frameBits(frame);
    if (!frame.isError) {
      _windowPerId.update(frame.canId, (n) => n + 1, ifAbsent: () => 1);
    }
  }

  /// Returns statistics for a window of length [interval] and starts a new window.
  CanBusStatistics snapshot(Duration interval) {
    final seconds = interval.inMicroseconds / 1e6;
    double rate(int n) => seconds > 0 ? n / seconds : 0;
    final stats = CanBusStatistics(
      interval: interval,
      framesPerSecond: rate(_windowFrames),
      perIdRate: Map.unmodifiable({
        for (final e in _windowPerId.entries) e.key: rate(e.value),
      }),
      busLoadPercent: CanBusLoad.percent(_windowBits, bitrate, interval),
      rxFrames: _rx,
      txFrames: _tx,
      errorFrames: _errors,
    );
    _windowFrames = 0;
    _windowBits = 0;
    _windowPerId.clear();
    return stats;
  }
}
