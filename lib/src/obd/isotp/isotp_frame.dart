import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../exceptions.dart';
import 'isotp_options.dart';

/// ISO 15765-2 protocol control information helpers (classic CAN, 8-byte frames).
@internal
abstract final class IsoTpPci {
  /// Single frame.
  static const single = 0;

  /// First frame.
  static const first = 1;

  /// Consecutive frame.
  static const consecutive = 2;

  /// Flow control.
  static const flowControl = 3;

  /// Flow status: continue to send.
  static const fsContinue = 0;

  /// Flow status: wait.
  static const fsWait = 1;

  /// Flow status: overflow, abort.
  static const fsOverflow = 2;

  /// Largest payload with a 12-bit first-frame length.
  static const maxPayload = 4095;

  /// Applies padding to a frame body.
  static List<int> pad(List<int> bytes, IsoTpOptions o) {
    if (o.padding == IsoTpPadding.none || bytes.length >= 8) {
      return bytes;
    }
    return [...bytes, for (var i = bytes.length; i < 8; i++) o.paddingByte];
  }

  /// Flow control frame body.
  static List<int> flowControlFrame(
    int status,
    int blockSize,
    int stMin,
    IsoTpOptions o,
  ) => pad([0x30 | status, blockSize, stMin], o);

  /// Encodes STmin for a flow control frame.
  static int encodeStMin(Duration d) {
    final us = d.inMicroseconds;
    if (us <= 0) return 0;
    // 100-900 us map to 0xF1-0xF9; anything above 900 us needs a whole millisecond
    // so the encoded value is never below the requested minimum.
    if (us <= 900) {
      final hundreds = (us / 100).ceil().clamp(1, 9);
      return 0xF0 + hundreds;
    }
    return (us / 1000).ceil().clamp(1, 0x7F);
  }

  /// Decodes STmin. Reserved values mean the maximum, 127 ms (ISO 15765-2).
  static Duration decodeStMin(int v) {
    if (v <= 0x7F) return Duration(milliseconds: v);
    if (v >= 0xF1 && v <= 0xF9) return Duration(microseconds: (v - 0xF0) * 100);
    return const Duration(milliseconds: 0x7F);
  }

  /// Splits a payload into frame bodies: one single frame, or a first frame plus
  /// consecutive frames.
  static List<List<int>> segment(Uint8List payload, IsoTpOptions o) {
    if (payload.isEmpty) {
      throw IsoTpException('ISO-TP payload must not be empty');
    }
    if (payload.length > maxPayload) {
      throw IsoTpException(
        'ISO-TP payload of ${payload.length} bytes exceeds $maxPayload',
      );
    }
    if (payload.length <= 7) {
      return [
        pad([payload.length, ...payload], o),
      ];
    }
    final frames = <List<int>>[
      [
        0x10 | (payload.length >> 8),
        payload.length & 0xFF,
        ...payload.sublist(0, 6),
      ],
    ];
    var sn = 1;
    for (var i = 6; i < payload.length; i += 7) {
      final end = i + 7 > payload.length ? payload.length : i + 7;
      frames.add(pad([0x20 | sn, ...payload.sublist(i, end)], o));
      sn = (sn + 1) & 0x0F;
    }
    return frames;
  }
}
