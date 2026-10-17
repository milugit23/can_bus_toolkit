import 'package:meta/meta.dart';

import '../core/can_bitrate.dart';
import 'usb_can_device.dart' show CanAdapterType;

/// What a USB CAN adapter supports.
///
/// [forType] gives the documented matrix. An open bus reports the capabilities read
/// from the device, which can be narrower (for example a gs_usb clone without
/// listen-only, or PCAN-USB firmware older than revision 4).
///
/// | Adapter  | Listen-only | Loopback | Error counters | HW timestamps | Bus state |
/// |----------|-------------|----------|----------------|---------------|-----------|
/// | PCAN-USB | yes (fw 4+) | no       | yes            | yes           | yes       |
/// | SLCAN    | yes (`L`)   | no       | no             | no            | best effort (`F`) |
/// | gs_usb   | if reported | if reported | yes         | if reported   | yes       |
///
/// ```dart
/// final caps = device.capabilities;
/// final config = CanConfig(listenOnly: caps.listenOnly);
/// ```
@immutable
final class CanAdapterCapabilities {
  /// Creates a capability set.
  ///
  /// ```dart
  /// const CanAdapterCapabilities(listenOnly: true, loopback: false,
  ///     errorCounters: false, hardwareTimestamps: false, busState: false,
  ///     bitrates: {CanBitrate.k500}, isExperimental: true);
  /// ```
  const CanAdapterCapabilities({
    required this.listenOnly,
    required this.loopback,
    required this.errorCounters,
    required this.hardwareTimestamps,
    required this.busState,
    required this.bitrates,
    required this.isExperimental,
  });

  /// Documented capabilities for an adapter family.
  ///
  /// ```dart
  /// CanAdapterCapabilities.forType(CanAdapterType.pcanUsb).errorCounters; // true
  /// ```
  factory CanAdapterCapabilities.forType(CanAdapterType type) => switch (type) {
    CanAdapterType.pcanUsb => _pcan,
    CanAdapterType.slcan => _slcan,
    CanAdapterType.gsUsb => _gsUsb,
  };

  static final _all = Set<CanBitrate>.unmodifiable(CanBitrate.values);

  static final _pcan = CanAdapterCapabilities(
    listenOnly: true,
    loopback: false,
    errorCounters: true,
    hardwareTimestamps: true,
    busState: true,
    bitrates: _all,
    isExperimental: false,
  );

  static final _slcan = CanAdapterCapabilities(
    listenOnly: true,
    loopback: false,
    errorCounters: false,
    hardwareTimestamps: false,
    busState: false,
    bitrates: _all,
    isExperimental: true,
  );

  static final _gsUsb = CanAdapterCapabilities(
    listenOnly: true,
    loopback: true,
    errorCounters: true,
    hardwareTimestamps: true,
    busState: true,
    bitrates: _all,
    isExperimental: true,
  );

  /// The adapter can receive without transmitting or acknowledging.
  final bool listenOnly;

  /// The adapter can echo its own frames back as received frames.
  final bool loopback;

  /// The adapter reports transmit/receive error counters.
  final bool errorCounters;

  /// Frame timestamps come from the adapter clock instead of the phone.
  final bool hardwareTimestamps;

  /// The adapter reports error-warning / error-passive / bus-off transitions.
  final bool busState;

  /// Bitrates the adapter can be configured for.
  final Set<CanBitrate> bitrates;

  /// Support is experimental (not hardware-tested by the maintainer).
  final bool isExperimental;

  @override
  bool operator ==(Object other) =>
      other is CanAdapterCapabilities &&
      other.listenOnly == listenOnly &&
      other.loopback == loopback &&
      other.errorCounters == errorCounters &&
      other.hardwareTimestamps == hardwareTimestamps &&
      other.busState == busState &&
      other.isExperimental == isExperimental &&
      other.bitrates.length == bitrates.length &&
      other.bitrates.containsAll(bitrates);

  @override
  int get hashCode => Object.hash(
    listenOnly,
    loopback,
    errorCounters,
    hardwareTimestamps,
    busState,
    isExperimental,
    Object.hashAllUnordered(bitrates),
  );

  @override
  String toString() {
    final flags = [
      if (listenOnly) 'listen-only',
      if (loopback) 'loopback',
      if (errorCounters) 'error counters',
      if (hardwareTimestamps) 'hw timestamps',
      if (busState) 'bus state',
      if (isExperimental) 'experimental',
    ];
    return 'CanAdapterCapabilities(${flags.join(', ')}; ${bitrates.length} bitrates)';
  }
}
