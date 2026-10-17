import 'dart:async';

import 'package:clock/clock.dart';

import 'can_bus.dart';
import 'can_frame.dart';
import 'candump.dart';

/// Replays a candump log onto any [CanBus].
///
/// Frames are sent with their original spacing divided by [speed], or back to
/// back with [asFastAsPossible]. Error frames in the log are skipped because they
/// cannot be transmitted.
///
/// Replaying recorded vehicle traffic onto a live vehicle bus can trigger ECU
/// reactions. Replay onto a bench setup or a [CanBus] that is not connected to a
/// vehicle unless you know what the frames do.
///
/// Diagnostic frames (OBD-II / UDS request and response IDs: 0x7DF, 0x7E0-0x7EF,
/// 29-bit 0x18DA....... and 0x18DB....) are skipped unless [includeDiagnosticFrames]
/// is true, so a recorded "clear DTCs" or "write data" session is not replayed by
/// accident.
///
/// ```dart
/// final records = CandumpLogReader.parse(logText);
/// final replayer = CanLogReplayer(bus: bus, records: records, speed: 2);
/// replayer.progress.listen((p) => print('${(p * 100).round()} %'));
/// await replayer.start();
/// ```
final class CanLogReplayer {
  /// Creates a replayer. [speed] must be greater than zero.
  ///
  /// ```dart
  /// CanLogReplayer(bus: bus, records: records, loop: true,
  ///     filter: (r) => r.frame.id == 0x123);
  /// ```
  CanLogReplayer({
    required this.bus,
    required List<CandumpRecord> records,
    this.speed = 1.0,
    this.asFastAsPossible = false,
    this.loop = false,
    this.includeDiagnosticFrames = false,
    this.filter,
  }) : records = List.unmodifiable(records) {
    if (!(speed > 0)) {
      throw ArgumentError.value(speed, 'speed', 'must be greater than zero');
    }
  }

  /// Bus the frames are sent on.
  final CanBus bus;

  /// Records to replay, in order.
  final List<CandumpRecord> records;

  /// Time scale: 1.0 keeps the original timing, 2.0 replays twice as fast.
  final double speed;

  /// Ignore timing and send frames back to back.
  final bool asFastAsPossible;

  /// Start again from the first record after the last one.
  final bool loop;

  /// Also replay OBD-II / UDS diagnostic frames. Off by default.
  final bool includeDiagnosticFrames;

  /// Whether [frame] uses an OBD-II / UDS diagnostic ID (ISO 15765-4 addressing).
  ///
  /// ```dart
  /// CanLogReplayer.isDiagnosticFrame(CanFrame.standard(0x7DF, [2, 1, 0])); // true
  /// ```
  static bool isDiagnosticFrame(CanFrame frame) {
    if (frame.isExtended) {
      final top = frame.id & 0x1FFF0000;
      return top == 0x18DA0000 || top == 0x18DB0000;
    }
    return frame.id == 0x7DF || (frame.id >= 0x7E0 && frame.id <= 0x7EF);
  }

  /// Only records for which this returns true are sent. Skipped records still
  /// advance [progress].
  final bool Function(CandumpRecord record)? filter;

  final StreamController<double> _progress = StreamController.broadcast();
  final Stopwatch _clock = clock.stopwatch();
  Future<void>? _run;
  Completer<void>? _resume;
  Completer<void>? _wake;
  bool _stopped = false;

  /// Fraction of records processed in the current pass, 0.0-1.0.
  ///
  /// ```dart
  /// replayer.progress.listen((p) => progressBar.value = p);
  /// ```
  Stream<double> get progress => _progress.stream;

  /// Whether a replay is in progress (also while paused).
  bool get isRunning => _run != null;

  /// Whether the replay is paused.
  bool get isPaused => _resume != null;

  /// Starts the replay. Completes when all records were sent (never with [loop]
  /// unless stopped), when [stop] is called, or with the error of a failed send.
  /// Calling it while running returns the running replay.
  ///
  /// ```dart
  /// await replayer.start();
  /// ```
  Future<void> start() {
    if (_run != null) return _run!;
    _stopped = false;
    return _run = _replay().whenComplete(() {
      _run = null;
      _clock
        ..stop()
        ..reset();
    });
  }

  /// Pauses after the current frame. Timing resumes where it left off.
  ///
  /// ```dart
  /// replayer.pause();
  /// ```
  void pause() {
    if (_run == null || _resume != null) return;
    _clock.stop();
    _resume = Completer<void>();
    _interruptWait();
  }

  /// Resumes a paused replay.
  ///
  /// ```dart
  /// replayer.resume();
  /// ```
  void resume() {
    final resume = _resume;
    if (resume == null) return;
    _resume = null;
    _clock.start();
    resume.complete();
  }

  /// Stops the replay. The future from [start] completes normally.
  ///
  /// ```dart
  /// await replayer.stop();
  /// ```
  Future<void> stop() async {
    final run = _run;
    if (run == null) return;
    _stopped = true;
    resume();
    _interruptWait();
    await run;
  }

  /// Stops any replay and closes [progress].
  ///
  /// ```dart
  /// await replayer.dispose();
  /// ```
  Future<void> dispose() async {
    await stop();
    await _progress.close();
  }

  Future<void> _replay() async {
    if (records.isEmpty) return;
    do {
      _clock
        ..reset()
        ..start();
      final origin = records.first.timestamp;
      for (var i = 0; i < records.length; i++) {
        if (_stopped) return;
        final record = records[i];
        if (!asFastAsPossible) {
          final offset = record.timestamp.difference(origin);
          final due = Duration(
            microseconds: (offset.inMicroseconds / speed).round(),
          );
          await _waitUntil(due);
          if (_stopped) return;
        } else {
          // Honour pause, and yield to the event loop regularly so a fast replay
          // (or one whose filter skips everything) cannot starve timers, UI or stop().
          final resume = _resume;
          if (resume != null) await resume.future;
          if (i % 64 == 0) await Future<void>.delayed(Duration.zero);
          if (_stopped) return;
        }
        final frame = record.frame;
        final send =
            !frame.isError &&
            (includeDiagnosticFrames || !isDiagnosticFrame(frame)) &&
            (filter?.call(record) ?? true);
        if (send) {
          await bus.send(
            frame.copyWith(
              direction: CanDirection.tx,
              timestamp: Duration.zero,
            ),
          );
        }
        if (!_progress.isClosed) _progress.add((i + 1) / records.length);
      }
      // One event-loop turn per pass, so looping over a log that sends nothing
      // still lets other code run.
      await Future<void>.delayed(Duration.zero);
    } while (loop && !_stopped);
  }

  Future<void> _waitUntil(Duration due) async {
    while (!_stopped) {
      final resume = _resume;
      if (resume != null) {
        await resume.future;
        continue;
      }
      final remaining = due - _clock.elapsed;
      if (remaining <= Duration.zero) return;
      final wake = _wake = Completer<void>();
      final timer = Timer(remaining, () {
        if (!wake.isCompleted) wake.complete();
      });
      await wake.future;
      timer.cancel();
      _wake = null;
    }
  }

  void _interruptWait() {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }
}
