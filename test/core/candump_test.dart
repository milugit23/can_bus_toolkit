import 'dart:convert';
import 'dart:io';

import 'package:can_bus_toolkit/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CandumpLogWriter', () {
    test('writes candump -L lines relative to start time', () {
      final out = StringBuffer();
      final start = DateTime.fromMicrosecondsSinceEpoch(
        1436509052249713,
        isUtc: true,
      );
      final writer = CandumpLogWriter(out, startTime: start);
      writer.write(CanFrame.standard(0x7DF, [2, 1, 0]));
      writer.writeAll([
        CanFrame.extended(0x18DAF110, [
          3,
        ]).copyWith(timestamp: const Duration(microseconds: 1287)),
        CanFrame.remote(
          0x123,
          dlc: 2,
        ).copyWith(timestamp: const Duration(seconds: 1)),
      ]);
      expect(
        out.toString(),
        '(1436509052.249713) can0 7DF#020100\n'
        '(1436509052.251000) can0 18DAF110#03\n'
        '(1436509053.249713) can0 123#R2\n',
      );
      expect(writer.linesWritten, 3);
      expect(writer.interface, 'can0');
    });

    test('uses interface name and converts start time to UTC', () {
      final out = StringBuffer();
      final writer = CandumpLogWriter(
        out,
        interface: 'vcan1',
        startTime: DateTime.utc(2026),
      );
      writer.write(CanFrame.standard(1, []));
      expect(out.toString(), startsWith('(1767225600.000000) vcan1 001#'));
      expect(CandumpLogWriter(StringBuffer()).startTime.isUtc, isTrue);
    });
  });

  group('CandumpLogReader', () {
    late String sample;
    setUpAll(
      () =>
          sample = File('test/fixtures/candump_sample.log').readAsStringSync(),
    );

    test('parses the shared fixture', () {
      final records = CandumpLogReader.parse(sample);
      expect(records, hasLength(7));
      expect(
        records[0].frame,
        CanFrame.standard(0x7DF, [2, 1, 0, 0, 0, 0, 0, 0]),
      );
      expect(records[0].frame.timestamp, Duration.zero);
      expect(records[1].frame.timestamp, const Duration(microseconds: 1287));
      expect(records[2].frame.isExtended, isTrue);
      expect(records[3].frame, CanFrame.remote(0x123));
      expect(
        records[3].timestamp.microsecond +
            records[3].timestamp.millisecond * 1000,
        301000,
      );
      expect(records[4].frame, CanFrame.remote(0x123, dlc: 8));
      expect(records[5].frame.isError, isTrue);
      expect(records[6].interface, 'can1');
      expect(
        records.every((r) => r.frame.direction == CanDirection.rx),
        isTrue,
      );
    });

    test('round trips through the writer', () {
      final records = CandumpLogReader.parse(sample);
      final lines = records.map((r) => r.toLine()).join('\n');
      expect(CandumpLogReader.parse(lines), records);
      expect(records.first.toString(), records.first.toLine());
      expect(
        records.first.hashCode,
        CandumpLogReader.parse(lines).first.hashCode,
      );
    });

    test('read() streams the same records', () async {
      final lines = Stream.value(sample).transform(const LineSplitter());
      final streamed = await CandumpLogReader.read(lines).toList();
      expect(streamed, CandumpLogReader.parse(sample));
      expect(streamed[1].frame.timestamp, const Duration(microseconds: 1287));
    });

    test('parseLine skips blanks, comments and FD frames', () {
      expect(CandumpLogReader.parseLine('   '), isNull);
      expect(CandumpLogReader.parseLine('# comment'), isNull);
      expect(CandumpLogReader.parseLine('(1.0) can0 123##0'), isNull);
      final r = CandumpLogReader.parseLine('(1.5) can0 123#01 T')!;
      expect(
        r.timestamp,
        DateTime.fromMicrosecondsSinceEpoch(1500000, isUtc: true),
      );
      final long = CandumpLogReader.parseLine('(1.1234567) can0 123#01')!;
      expect(long.timestamp.microsecondsSinceEpoch, 1123456);
    });

    test('reports line numbers for malformed lines', () {
      expect(
        () => CandumpLogReader.parse('(1.0) can0 123#00\nnot a log line'),
        throwsA(
          isA<CandumpFormatException>()
              .having((e) => e.lineNumber, 'lineNumber', 2)
              .having((e) => e.message, 'message', startsWith('Line 2:')),
        ),
      );
      expect(
        () => CandumpLogReader.parse('\n\n(1.0) can0 12#00'),
        throwsA(
          isA<CandumpFormatException>().having((e) => e.lineNumber, 'line', 3),
        ),
      );
      expect(
        () => CandumpLogReader.parseLine('(1.0) can0 123#0'),
        throwsA(
          isA<CandumpFormatException>().having(
            (e) => e.lineNumber,
            'lineNumber',
            isNull,
          ),
        ),
      );
    });

    test('read() reports line numbers', () {
      final lines = Stream.fromIterable(['(1.0) can0 123#00', 'garbage']);
      expect(
        CandumpLogReader.read(lines).toList(),
        throwsA(
          isA<CandumpFormatException>().having((e) => e.lineNumber, 'line', 2),
        ),
      );
    });
  });
}
