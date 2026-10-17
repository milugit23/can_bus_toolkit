import 'package:meta/meta.dart';

import 'can_frame.dart';

/// One line of a `candump -L` log.
///
/// ```dart
/// final record = CandumpLogReader.parseLine('(1436509052.249713) can0 123#DEAD')!;
/// print(record.frame.idHex); // '123'
/// ```
@immutable
final class CandumpRecord {
  /// Creates a record.
  ///
  /// ```dart
  /// CandumpRecord(timestamp: DateTime.now().toUtc(), interface: 'can0', frame: frame);
  /// ```
  const CandumpRecord({
    required this.timestamp,
    required this.interface,
    required this.frame,
  });

  /// Wall-clock time of the frame (UTC).
  final DateTime timestamp;

  /// Interface name, for example `can0`.
  final String interface;

  /// The frame. Direction is always rx because candump -L does not record it.
  final CanFrame frame;

  /// Formats the record as a `candump -L` line (without newline).
  ///
  /// ```dart
  /// record.toLine(); // '(1436509052.249713) can0 123#DEAD'
  /// ```
  String toLine() {
    final micros = timestamp.microsecondsSinceEpoch;
    final seconds = micros ~/ 1000000;
    final fraction = (micros % 1000000).toString().padLeft(6, '0');
    return '($seconds.$fraction) $interface ${frame.toCandumpString()}';
  }

  @override
  bool operator ==(Object other) =>
      other is CandumpRecord &&
      other.timestamp == timestamp &&
      other.interface == interface &&
      other.frame == frame;

  @override
  int get hashCode => Object.hash(timestamp, interface, frame);

  @override
  String toString() => toLine();
}

/// A malformed line in a candump log.
///
/// ```dart
/// try {
///   CandumpLogReader.parse(text);
/// } on CandumpFormatException catch (e) {
///   print('line ${e.lineNumber}: ${e.message}');
/// }
/// ```
class CandumpFormatException extends FormatException {
  /// Creates the exception for [lineNumber] (1-based, null if unknown).
  ///
  /// ```dart
  /// throw CandumpFormatException('missing timestamp', 'can0 123#00', 3);
  /// ```
  CandumpFormatException(String message, String line, this.lineNumber)
    : super(lineNumber == null ? message : 'Line $lineNumber: $message', line);

  /// 1-based line number, or null when parsing a single line.
  final int? lineNumber;
}

/// Writes frames in `candump -L` format: `(seconds.micros) iface ID#DATA`.
///
/// Frame timestamps (time since bus open) are added to [startTime] to produce
/// wall-clock times. The format has no direction field, so tx and rx frames are
/// written the same way.
///
/// ```dart
/// final out = StringBuffer();
/// final writer = CandumpLogWriter(out, startTime: DateTime.now());
/// bus.frames.listen(writer.write);
/// ```
final class CandumpLogWriter {
  /// Creates a writer on [sink].
  ///
  /// ```dart
  /// CandumpLogWriter(File('can.log').openWrite(), interface: 'can1');
  /// ```
  CandumpLogWriter(this.sink, {this.interface = 'can0', DateTime? startTime})
    : startTime = (startTime ?? DateTime.now()).toUtc();

  /// Destination for the log lines.
  final StringSink sink;

  /// Interface name written on every line.
  final String interface;

  /// Wall-clock time corresponding to a frame timestamp of zero.
  final DateTime startTime;

  /// Number of lines written.
  int get linesWritten => _lines;
  int _lines = 0;

  /// Writes one frame as a line.
  ///
  /// ```dart
  /// writer.write(CanFrame.standard(0x123, [0xDE, 0xAD]));
  /// ```
  void write(CanFrame frame) {
    final record = CandumpRecord(
      timestamp: startTime.add(frame.timestamp),
      interface: interface,
      frame: frame,
    );
    sink.writeln(record.toLine());
    _lines++;
  }

  /// Writes several frames.
  ///
  /// ```dart
  /// writer.writeAll(frames);
  /// ```
  void writeAll(Iterable<CanFrame> frames) => frames.forEach(write);
}

/// Reads `candump -L` logs.
///
/// Blank lines and lines starting with `#` are skipped. CAN FD frames (`##`) are
/// skipped because the toolkit handles classic CAN only. Frame timestamps are set
/// relative to the first record, so replaying keeps the original spacing.
///
/// ```dart
/// final records = CandumpLogReader.parse(await File('can.log').readAsString());
/// print('${records.length} frames');
/// ```
abstract final class CandumpLogReader {
  static final _line = RegExp(r'^\((\d+)\.(\d+)\)\s+(\S+)\s+(\S+)(?:\s.*)?$');

  /// Parses one line. Returns null for blank lines, comments and CAN FD frames.
  /// Throws [CandumpFormatException] for malformed lines. The frame timestamp is
  /// zero; use [parse] or [read] for relative timestamps.
  ///
  /// ```dart
  /// CandumpLogReader.parseLine('(1.000000) can0 7E8#0441'); // CandumpRecord
  /// CandumpLogReader.parseLine('');                           // null
  /// ```
  static CandumpRecord? parseLine(String line, {int? lineNumber}) {
    final text = line.trim();
    if (text.isEmpty || text.startsWith('#')) return null;
    final match = _line.firstMatch(text);
    if (match == null) {
      throw CandumpFormatException(
        'Expected "(seconds.micros) interface ID#DATA"',
        line,
        lineNumber,
      );
    }
    final frameText = match.group(4)!;
    if (frameText.contains('##')) return null;
    // Bound the seconds so absurd values give a format error, not ArgumentError.
    final seconds = int.tryParse(match.group(1)!);
    if (seconds == null || seconds > 8640000000) {
      throw CandumpFormatException('Timestamp out of range', line, lineNumber);
    }
    final fraction = match.group(2)!;
    final micros = int.parse(
      fraction.length >= 6
          ? fraction.substring(0, 6)
          : fraction.padRight(6, '0'),
    );
    final CanFrame frame;
    try {
      frame = CanFrame.parse(frameText);
    } on FormatException catch (e) {
      throw CandumpFormatException(e.message, line, lineNumber);
    }
    return CandumpRecord(
      timestamp: DateTime.fromMicrosecondsSinceEpoch(
        seconds * 1000000 + micros,
        isUtc: true,
      ),
      interface: match.group(3)!,
      frame: frame.copyWith(direction: CanDirection.rx),
    );
  }

  /// Parses a whole log. Throws [CandumpFormatException] with the line number of
  /// the first malformed line.
  ///
  /// ```dart
  /// final records = CandumpLogReader.parse(logText);
  /// ```
  static List<CandumpRecord> parse(String content) {
    final result = <CandumpRecord>[];
    DateTime? first;
    var lineNumber = 0;
    for (final line in content.split('\n')) {
      lineNumber++;
      final record = parseLine(line, lineNumber: lineNumber);
      if (record == null) continue;
      first ??= record.timestamp;
      result.add(_relative(record, first));
    }
    return result;
  }

  /// Parses a stream of lines, for example from
  /// `file.openRead().transform(utf8.decoder).transform(const LineSplitter())`.
  ///
  /// ```dart
  /// await for (final record in CandumpLogReader.read(lines)) {
  ///   print(record.frame);
  /// }
  /// ```
  static Stream<CandumpRecord> read(Stream<String> lines) async* {
    DateTime? first;
    var lineNumber = 0;
    await for (final line in lines) {
      lineNumber++;
      final record = parseLine(line, lineNumber: lineNumber);
      if (record == null) continue;
      first ??= record.timestamp;
      yield _relative(record, first);
    }
  }

  static CandumpRecord _relative(CandumpRecord record, DateTime first) =>
      CandumpRecord(
        timestamp: record.timestamp,
        interface: record.interface,
        frame: record.frame.copyWith(
          timestamp: record.timestamp.difference(first),
        ),
      );
}
