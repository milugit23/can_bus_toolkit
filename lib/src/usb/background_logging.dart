import 'package:meta/meta.dart';

/// State of background logging.
///
/// ```dart
/// final status = await CanUsb.backgroundLoggingStatus();
/// if (status.isRunning) print('${status.framesWritten} frames in ${status.filePath}');
/// ```
@immutable
final class BackgroundLoggingStatus {
  /// Creates a status.
  ///
  /// ```dart
  /// const BackgroundLoggingStatus(isRunning: false, framesWritten: 0);
  /// ```
  const BackgroundLoggingStatus({
    required this.isRunning,
    required this.framesWritten,
    this.filePath,
    this.startedAt,
  });

  /// Whether a log is being written.
  final bool isRunning;

  /// Absolute path of the log file while running.
  final String? filePath;

  /// Frames written so far.
  final int framesWritten;

  /// When logging started.
  final DateTime? startedAt;

  @override
  bool operator ==(Object other) =>
      other is BackgroundLoggingStatus &&
      other.isRunning == isRunning &&
      other.filePath == filePath &&
      other.framesWritten == framesWritten &&
      other.startedAt == startedAt;

  @override
  int get hashCode =>
      Object.hash(isRunning, filePath, framesWritten, startedAt);

  @override
  String toString() => isRunning
      ? 'BackgroundLoggingStatus(running, $framesWritten frames, $filePath)'
      : 'BackgroundLoggingStatus(stopped)';
}
