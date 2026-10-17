import 'dart:typed_data';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/usb/frame_batch_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('decodes the Kotlin PackedFrames layout', () {
    // Built byte by byte from the documented layout (see PackedFramesTest.kt).
    final b = Uint8List(48);
    final v = ByteData.sublistView(b);
    v
      ..setUint32(0, 0x18DAF110, Endian.little)
      ..setUint8(4, 0x01 | 0x08) // extended + tx
      ..setUint8(5, 2)
      ..setInt64(8, 1500, Endian.little);
    b[16] = 0xAA;
    b[17] = 0xBB;
    b[18] = 0xCC; // beyond DLC: ignored
    v
      ..setUint32(24, 0x123, Endian.little)
      ..setUint8(28, 0x02) // RTR
      ..setUint8(29, 8);
    final frames = FrameBatchCodec.decode(b, 2);
    expect(frames[0], CanFrame.extended(0x18DAF110, [0xAA, 0xBB]));
    expect(frames[0].direction, CanDirection.tx);
    expect(frames[0].timestamp, const Duration(microseconds: 1500));
    expect(frames[1], CanFrame.remote(0x123, dlc: 8));
    expect(frames[1].direction, CanDirection.rx);
  });

  test('round trips all frame kinds', () {
    final frames = [
      CanFrame.standard(
        0x7FF,
        List.filled(8, 0x55),
      ).copyWith(timestamp: const Duration(seconds: 3)),
      CanFrame.extended(0x1FFFFFFF, [1]).copyWith(direction: CanDirection.rx),
      CanFrame.remote(0x10, dlc: 3),
      CanFrame(id: 0x40, isError: true, data: [0, 0, 0, 0, 0, 0, 1, 2]),
      CanFrame.standard(0, []),
    ];
    final decoded = FrameBatchCodec.decode(
      FrameBatchCodec.encode(frames),
      frames.length,
    );
    expect(decoded, frames);
    expect(decoded.map((f) => f.direction), frames.map((f) => f.direction));
    expect(decoded.first.timestamp, const Duration(seconds: 3));
  });

  test('count is clamped to the buffer and invalid records are skipped', () {
    final packed = FrameBatchCodec.encode([
      CanFrame.standard(1, [1]),
    ]);
    expect(FrameBatchCodec.decode(packed, 5), hasLength(1));
    expect(FrameBatchCodec.decode(packed, -1), isEmpty);
    final bad = Uint8List.fromList(packed);
    ByteData.sublistView(
      bad,
    ).setUint32(0, 0x800, Endian.little); // > 11-bit, not extended
    expect(FrameBatchCodec.decode(bad, 1), isEmpty);
  });
}
