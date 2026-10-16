import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/core/statistics_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shared vectors; the Kotlin BusLoadEstimatorTest uses the same numbers.
const vectors = <(bool, int, int)>[
  // (extended, data bytes, expected bits)
  (false, 0, 55),
  (false, 1, 65),
  (false, 8, 135),
  (true, 0, 80),
  (true, 8, 160),
];

void main() {
  group('CanBusLoad', () {
    test('frame bits match shared vectors', () {
      for (final (ext, n, bits) in vectors) {
        expect(
          CanBusLoad.bitsFor(isExtended: ext, dataLength: n),
          bits,
          reason: '$ext/$n',
        );
      }
    });

    test('remote and error frames count no data bits', () {
      expect(CanBusLoad.frameBits(CanFrame.remote(1, dlc: 8)), 55);
      expect(
        CanBusLoad.frameBits(CanFrame.remote(1, dlc: 8, isExtended: true)),
        80,
      );
      expect(
        CanBusLoad.frameBits(CanFrame(id: 4, isError: true, data: [1, 2])),
        55,
      );
      expect(
        CanBusLoad.frameBits(CanFrame.standard(1, List.filled(8, 0))),
        135,
      );
    });

    test('percent', () {
      const second = Duration(seconds: 1);
      expect(CanBusLoad.percent(250000, CanBitrate.k500, second), 50);
      expect(
        CanBusLoad.percent(
          125000,
          CanBitrate.k500,
          const Duration(milliseconds: 500),
        ),
        50,
      );
      expect(CanBusLoad.percent(2000000, CanBitrate.k500, second), 100);
      expect(CanBusLoad.percent(1, CanBitrate.k500, Duration.zero), 0);
    });
  });

  group('StatisticsCalculator', () {
    test('totals, rates, per-ID and window reset', () {
      final calc = StatisticsCalculator(CanBitrate.k500);
      final rx = CanFrame.standard(
        0x100,
        List.filled(8, 0),
      ).copyWith(direction: CanDirection.rx);
      final tx = CanFrame.extended(0x100, []);
      for (var i = 0; i < 4; i++) {
        calc.record(rx);
      }
      calc.record(tx);
      calc.record(CanFrame(id: 4, isError: true));

      final s = calc.snapshot(const Duration(milliseconds: 500));
      expect(s.rxFrames, 4);
      expect(s.txFrames, 1);
      expect(s.errorFrames, 1);
      expect(s.framesPerSecond, 12);
      expect(s.perIdRate, {
        CanId.standard(0x100): 8.0,
        CanId.extended(0x100): 2.0,
      });
      final bits = 4 * 135 + 80 + 55;
      expect(s.busLoadPercent, closeTo(bits / 250000 * 100, 1e-9));

      final next = calc.snapshot(const Duration(seconds: 1));
      expect(next.framesPerSecond, 0);
      expect(next.perIdRate, isEmpty);
      expect(next.rxFrames, 4);
      expect(calc.snapshot(Duration.zero).framesPerSecond, 0);
    });
  });
}
