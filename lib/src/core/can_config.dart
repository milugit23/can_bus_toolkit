import 'package:meta/meta.dart';

import 'can_bitrate.dart';

/// Bus configuration used when opening a [CanBitrate]-based bus.
///
/// Use [listenOnly] when first connecting to a vehicle: the adapter then never
/// transmits, not even ACK bits, so a wrong bitrate cannot disturb the network.
///
/// ```dart
/// const config = CanConfig(bitrate: CanBitrate.k500, listenOnly: true);
/// ```
@immutable
final class CanConfig {
  /// Creates a configuration. Defaults to 500 kbit/s, normal mode, no loopback.
  ///
  /// ```dart
  /// const CanConfig(loopback: true);
  /// ```
  const CanConfig({
    this.bitrate = CanBitrate.k500,
    this.listenOnly = false,
    this.loopback = false,
  });

  /// Nominal bitrate.
  final CanBitrate bitrate;

  /// Receive only; the adapter does not transmit frames or ACK bits.
  final bool listenOnly;

  /// Deliver this node's transmitted frames back as received frames, where the
  /// adapter supports it.
  final bool loopback;

  /// Returns a copy with the given fields replaced.
  ///
  /// ```dart
  /// final normal = config.copyWith(listenOnly: false);
  /// ```
  CanConfig copyWith({CanBitrate? bitrate, bool? listenOnly, bool? loopback}) =>
      CanConfig(
        bitrate: bitrate ?? this.bitrate,
        listenOnly: listenOnly ?? this.listenOnly,
        loopback: loopback ?? this.loopback,
      );

  @override
  bool operator ==(Object other) =>
      other is CanConfig &&
      other.bitrate == bitrate &&
      other.listenOnly == listenOnly &&
      other.loopback == loopback;

  @override
  int get hashCode => Object.hash(bitrate, listenOnly, loopback);

  @override
  String toString() =>
      'CanConfig(${bitrate.label}${listenOnly ? ', listen-only' : ''}'
      '${loopback ? ', loopback' : ''})';
}
