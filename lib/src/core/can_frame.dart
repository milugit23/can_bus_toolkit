import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'can_id.dart';
import 'exceptions.dart';
import 'hex.dart';

/// Whether a frame was received from the bus or sent by this node.
///
/// ```dart
/// bus.frames.where((f) => f.direction == CanDirection.rx);
/// ```
enum CanDirection {
  /// Received from another node.
  rx,

  /// Sent by this node.
  tx,
}

/// An immutable classic CAN 2.0 frame (0-8 data bytes).
///
/// ```dart
/// final frame = CanFrame.standard(0x7DF, [0x02, 0x01, 0x0C]);
/// print(frame);                    // '7DF   [3]  02 01 0C'
/// print(frame.toCandumpString());  // '7DF#02010C'
/// ```
///
/// Error frames ([isError]) carry adapter-reported error information: [id] holds
/// SocketCAN-style error class bits and [data] the error details.
///
/// Equality compares ID, format, flags, DLC and data. [timestamp] and [direction]
/// are ignored, so the same frame received twice compares equal.
@immutable
final class CanFrame {
  /// Creates a frame. Throws [CanConfigException] if the ID is out of range for the
  /// format, [data] has more than 8 bytes or values outside 0-255, an RTR frame has
  /// data, or [dlc] is outside 0-8.
  ///
  /// [dlc] only matters for RTR frames (which carry no data); for data frames it
  /// must be null or equal to `data.length`.
  ///
  /// ```dart
  /// CanFrame(id: 0x18DAF110, isExtended: true, data: [0x02, 0x10, 0x03]);
  /// ```
  CanFrame({
    required this.id,
    List<int> data = const [],
    this.isExtended = false,
    this.isRtr = false,
    this.isError = false,
    int? dlc,
    this.timestamp = Duration.zero,
    this.direction = CanDirection.tx,
  }) : data = _copyData(data),
       dlc = dlc ?? data.length {
    if (isError) {
      if (id < 0 || id > CanId.maxExtended) {
        throw CanConfigException(
          'Error frame class 0x${id.toRadixString(16)} '
          'is out of range',
        );
      }
    } else {
      CanId.validate(id, isExtended: isExtended);
    }
    if (this.dlc < 0 || this.dlc > 8) {
      throw CanConfigException('DLC ${this.dlc} is out of range 0-8');
    }
    if (isRtr && data.isNotEmpty) {
      throw CanConfigException('Remote frames carry no data');
    }
    if (!isRtr && this.dlc != data.length) {
      throw CanConfigException(
        'DLC ${this.dlc} does not match ${data.length} data bytes',
      );
    }
  }

  /// Creates a standard (11-bit) data frame.
  ///
  /// ```dart
  /// CanFrame.standard(0x123, [0xDE, 0xAD]);
  /// ```
  factory CanFrame.standard(int id, List<int> data) =>
      CanFrame(id: id, data: data);

  /// Creates an extended (29-bit) data frame.
  ///
  /// ```dart
  /// CanFrame.extended(0x18DB33F1, [0x02, 0x01, 0x00]);
  /// ```
  factory CanFrame.extended(int id, List<int> data) =>
      CanFrame(id: id, data: data, isExtended: true);

  /// Creates a remote transmission request with the requested [dlc].
  ///
  /// ```dart
  /// CanFrame.remote(0x123, dlc: 8);
  /// ```
  factory CanFrame.remote(int id, {int dlc = 0, bool isExtended = false}) =>
      CanFrame(id: id, isRtr: true, dlc: dlc, isExtended: isExtended);

  /// Parses can-utils `cansend` / `candump -L` frame syntax.
  ///
  /// The ID has 3 hex digits (standard) or 8 (extended). An 8-digit ID with bit 29
  /// (0x20000000) set is an error frame. Data bytes may be separated by `.`.
  /// `R` marks a remote frame, optionally followed by one DLC digit.
  /// Throws [FormatException] for invalid text and for CAN FD (`##`) frames.
  ///
  /// ```dart
  /// CanFrame.parse('123#DEADBEEF');
  /// CanFrame.parse('18DAF110#02.10.03');
  /// CanFrame.parse('123#R4');
  /// ```
  factory CanFrame.parse(String text) {
    final hash = text.indexOf('#');
    if (hash < 0) {
      throw FormatException('Missing "#" separator', text);
    }
    final idText = text.substring(0, hash);
    final rest = text.substring(hash + 1);
    if (rest.startsWith('#')) {
      throw FormatException('CAN FD frames are not supported', text);
    }
    if (!RegExp(r'^[0-9A-Fa-f]+$').hasMatch(idText) ||
        (idText.length != 3 && idText.length != 8)) {
      throw FormatException('ID must have 3 or 8 hex digits', text);
    }
    final rawId = int.parse(idText, radix: 16);
    final isExtended = idText.length == 8;
    const errorFlag = 0x20000000;
    final isError = isExtended && (rawId & errorFlag) != 0;
    final id = isError ? rawId & CanId.maxExtended : rawId;
    if (isExtended && !isError && rawId > CanId.maxExtended) {
      throw FormatException('Extended ID has flag bits set', text);
    }
    try {
      if (rest.startsWith('R') || rest.startsWith('r')) {
        final dlcText = rest.substring(1);
        if (dlcText.length > 1) {
          throw FormatException('Invalid remote frame DLC', text);
        }
        final dlc = dlcText.isEmpty ? 0 : int.tryParse(dlcText);
        if (dlc == null) {
          throw FormatException('Invalid remote frame DLC', text);
        }
        return CanFrame.remote(id, dlc: dlc, isExtended: isExtended);
      }
      final data = CanHex.decode(rest);
      return CanFrame(
        id: id,
        data: data,
        isExtended: isError ? false : isExtended,
        isError: isError,
      );
    } on CanConfigException catch (e) {
      throw FormatException(e.message, text);
    }
  }

  static Uint8List _copyData(List<int> data) {
    if (data.length > 8) {
      throw CanConfigException(
        'Classic CAN frames carry at most 8 data bytes, got ${data.length}',
      );
    }
    for (final b in data) {
      if (b < 0 || b > 0xFF) {
        throw CanConfigException('Data byte $b is out of range 0-255');
      }
    }
    return Uint8List.fromList(data).asUnmodifiableView();
  }

  /// Arbitration ID without flag bits (error class bits for error frames).
  final int id;

  /// Payload, 0-8 bytes. Unmodifiable.
  final Uint8List data;

  /// Data length code. Equals `data.length` except for remote frames.
  final int dlc;

  /// True for a 29-bit ID.
  final bool isExtended;

  /// True for a remote transmission request.
  final bool isRtr;

  /// True for an error frame reported by the adapter.
  final bool isError;

  /// Time since the bus was opened (hardware timestamp when the adapter has one).
  final Duration timestamp;

  /// Received or sent.
  final CanDirection direction;

  /// ID and format as a [CanId]. Not valid for error frames.
  ///
  /// ```dart
  /// final counts = <CanId, int>{};
  /// counts.update(frame.canId, (n) => n + 1, ifAbsent: () => 1);
  /// ```
  CanId get canId => CanId(id, isExtended: isExtended);

  /// ID as hex: 3 digits for standard, 8 for extended and error frames.
  ///
  /// ```dart
  /// CanFrame.standard(0x7E8, []).idHex; // '7E8'
  /// ```
  String get idHex => CanId.formatHex(id, isExtended: isExtended || isError);

  /// Data as space-separated upper-case hex.
  ///
  /// ```dart
  /// CanFrame.standard(0x1, [1, 2]).dataHex; // '01 02'
  /// ```
  String get dataHex => CanHex.encode(data);

  /// Formats the frame in `cansend` / `candump -L` syntax.
  ///
  /// ```dart
  /// CanFrame.remote(0x123, dlc: 4).toCandumpString(); // '123#R4'
  /// ```
  String toCandumpString() {
    final idText = isError
        ? CanId.formatHex(id | 0x20000000, isExtended: true)
        : idHex;
    if (isRtr) return dlc == 0 ? '$idText#R' : '$idText#R$dlc';
    return '$idText#${CanHex.encode(data, separator: '')}';
  }

  /// Returns a copy with the given fields replaced.
  ///
  /// ```dart
  /// final rx = frame.copyWith(direction: CanDirection.rx);
  /// ```
  CanFrame copyWith({
    int? id,
    List<int>? data,
    bool? isExtended,
    bool? isRtr,
    bool? isError,
    int? dlc,
    Duration? timestamp,
    CanDirection? direction,
  }) {
    final rtr = isRtr ?? this.isRtr;
    return CanFrame(
      id: id ?? this.id,
      data: data ?? this.data,
      isExtended: isExtended ?? this.isExtended,
      isRtr: rtr,
      isError: isError ?? this.isError,
      dlc: dlc ?? (rtr ? this.dlc : null),
      timestamp: timestamp ?? this.timestamp,
      direction: direction ?? this.direction,
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! CanFrame ||
        other.id != id ||
        other.isExtended != isExtended ||
        other.isRtr != isRtr ||
        other.isError != isError ||
        other.dlc != dlc ||
        other.data.length != data.length) {
      return false;
    }
    for (var i = 0; i < data.length; i++) {
      if (other.data[i] != data[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(id, isExtended, isRtr, isError, dlc, Object.hashAll(data));

  /// candump-style text, for example `123   [4]  DE AD BE EF`.
  @override
  String toString() {
    final body = isRtr ? 'remote request' : dataHex;
    final suffix = isError ? '  ERRORFRAME' : '';
    return '$idHex   [$dlc]  $body$suffix'.trimRight();
  }
}
