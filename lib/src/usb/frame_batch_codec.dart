import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../core/can_frame.dart';

/// Decodes packed frame batches from the native side.
///
/// Record layout (24 bytes, little-endian), shared with Kotlin `PackedFrames`:
/// id u32, flags u8 (bit0 extended, bit1 RTR, bit2 error, bit3 tx), DLC u8,
/// reserved u16, timestamp i64 (microseconds since open), 8 data bytes.
@internal
abstract final class FrameBatchCodec {
  /// Size of one record in bytes.
  static const recordSize = 24;

  static const _flagExtended = 0x01;
  static const _flagRtr = 0x02;
  static const _flagError = 0x04;
  static const _flagTx = 0x08;

  /// Decodes [count] records from [packed]. Malformed records are skipped.
  static List<CanFrame> decode(Uint8List packed, int count) {
    final view = ByteData.sublistView(packed);
    final n = count.clamp(0, packed.length ~/ recordSize);
    final frames = <CanFrame>[];
    for (var i = 0; i < n; i++) {
      final o = i * recordSize;
      final flags = view.getUint8(o + 4);
      final dlc = view.getUint8(o + 5);
      final rtr = flags & _flagRtr != 0;
      try {
        frames.add(
          CanFrame(
            id: view.getUint32(o, Endian.little),
            data: rtr
                ? const []
                : packed.sublist(o + 16, o + 16 + dlc.clamp(0, 8)),
            dlc: rtr ? dlc : null,
            isExtended: flags & _flagExtended != 0,
            isRtr: rtr,
            isError: flags & _flagError != 0,
            timestamp: Duration(
              microseconds: view.getInt64(o + 8, Endian.little),
            ),
            direction: flags & _flagTx != 0 ? CanDirection.tx : CanDirection.rx,
          ),
        );
      } on Exception {
        // Out-of-range values cannot come from the native side; skip defensively.
      }
    }
    return frames;
  }

  /// Encodes frames in the same layout. Used by tests and fakes.
  @visibleForTesting
  static Uint8List encode(List<CanFrame> frames) {
    final out = Uint8List(frames.length * recordSize);
    final view = ByteData.sublistView(out);
    for (var i = 0; i < frames.length; i++) {
      final f = frames[i];
      final o = i * recordSize;
      var flags = 0;
      if (f.isExtended) flags |= _flagExtended;
      if (f.isRtr) flags |= _flagRtr;
      if (f.isError) flags |= _flagError;
      if (f.direction == CanDirection.tx) flags |= _flagTx;
      view
        ..setUint32(o, f.id, Endian.little)
        ..setUint8(o + 4, flags)
        ..setUint8(o + 5, f.dlc)
        ..setInt64(o + 8, f.timestamp.inMicroseconds, Endian.little);
      out.setRange(o + 16, o + 16 + f.data.length, f.data);
    }
    return out;
  }
}
