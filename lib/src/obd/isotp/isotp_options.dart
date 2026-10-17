import 'package:meta/meta.dart';

/// Whether ISO-TP frames are padded to 8 bytes.
///
/// ```dart
/// const IsoTpOptions(padding: IsoTpPadding.none);
/// ```
enum IsoTpPadding {
  /// Frames carry only the used bytes (CAN DLC < 8 for short frames).
  none,

  /// Frames are padded to 8 bytes with [IsoTpOptions.paddingByte]. OBD-II on CAN
  /// (ISO 15765-4) requires padding.
  padded,
}

/// ISO 15765-2 transport settings.
///
/// [blockSize] and [stMin] are what this node asks a sender for when receiving.
/// When sending, the receiver's flow control decides.
///
/// ```dart
/// const options = IsoTpOptions(blockSize: 8, stMin: Duration(milliseconds: 2));
/// ```
@immutable
final class IsoTpOptions {
  /// Creates options. Defaults: padding 0xAA, block size 0 (no further flow control),
  /// STmin 0, N_Bs and N_Cr 1000 ms, at most 10 FC.WAIT frames.
  ///
  /// ```dart
  /// const IsoTpOptions(paddingByte: 0x55);
  /// ```
  const IsoTpOptions({
    this.padding = IsoTpPadding.padded,
    this.paddingByte = 0xAA,
    this.blockSize = 0,
    this.stMin = Duration.zero,
    this.nBs = const Duration(milliseconds: 1000),
    this.nCr = const Duration(milliseconds: 1000),
    this.maxWaitFrames = 10,
  });

  /// Padding mode.
  final IsoTpPadding padding;

  /// Byte used for padding.
  final int paddingByte;

  /// Consecutive frames the sender may send before waiting for the next flow
  /// control (0 = no limit). 0-255.
  final int blockSize;

  /// Minimum gap the sender must leave between consecutive frames. 0-127 ms, or
  /// 100-900 us.
  final Duration stMin;

  /// Time to wait for a flow control frame after a first frame or block.
  final Duration nBs;

  /// Time to wait for the next consecutive frame.
  final Duration nCr;

  /// Flow control WAIT frames accepted in a row before aborting.
  final int maxWaitFrames;

  /// Returns a copy with the given fields replaced.
  ///
  /// ```dart
  /// final fast = options.copyWith(nCr: const Duration(milliseconds: 150));
  /// ```
  IsoTpOptions copyWith({
    IsoTpPadding? padding,
    int? paddingByte,
    int? blockSize,
    Duration? stMin,
    Duration? nBs,
    Duration? nCr,
    int? maxWaitFrames,
  }) => IsoTpOptions(
    padding: padding ?? this.padding,
    paddingByte: paddingByte ?? this.paddingByte,
    blockSize: blockSize ?? this.blockSize,
    stMin: stMin ?? this.stMin,
    nBs: nBs ?? this.nBs,
    nCr: nCr ?? this.nCr,
    maxWaitFrames: maxWaitFrames ?? this.maxWaitFrames,
  );
}
