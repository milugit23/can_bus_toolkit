import 'dart:typed_data';

import 'package:meta/meta.dart';

/// UDS diagnostic sessions (service 0x10).
///
/// ```dart
/// await uds.diagnosticSessionControl(UdsSession.extendedDiagnostic);
/// ```
enum UdsSession {
  /// 0x01, the session an ECU starts in.
  defaultSession(0x01),

  /// 0x02, used for flashing.
  programming(0x02),

  /// 0x03, unlocks extended services such as writing data identifiers.
  extendedDiagnostic(0x03),

  /// 0x04, safety system diagnostics.
  safetySystem(0x04);

  const UdsSession(this.value);

  /// Sub-function byte.
  final int value;
}

/// Computes a security access key from an ECU seed. The algorithm is OEM-specific
/// and not part of this package.
///
/// ```dart
/// Future<Uint8List> myKey(Uint8List seed, int level) async => myOemAlgorithm(seed);
/// ```
typedef SeedKeyFunction = Future<Uint8List> Function(Uint8List seed, int level);

/// A DTC reported by UDS service 0x19: 3-byte code plus ISO 14229 status byte.
///
/// ```dart
/// for (final d in await uds.readDtcsByStatusMask(0xFF)) {
///   print('${d.hex} confirmed=${d.isConfirmed}');
/// }
/// ```
@immutable
final class UdsDtc {
  /// Creates a DTC.
  ///
  /// ```dart
  /// const UdsDtc(code: 0x012345, status: 0x09);
  /// ```
  const UdsDtc({required this.code, required this.status});

  /// 24-bit DTC number.
  final int code;

  /// Status bits (bit 0 testFailed, bit 2 pendingDTC, bit 3 confirmedDTC, ...).
  final int status;

  /// Code as six hex digits.
  String get hex => code.toRadixString(16).toUpperCase().padLeft(6, '0');

  /// Status bit 0.
  bool get testFailed => status & 0x01 != 0;

  /// Status bit 2.
  bool get isPending => status & 0x04 != 0;

  /// Status bit 3.
  bool get isConfirmed => status & 0x08 != 0;

  @override
  bool operator ==(Object other) =>
      other is UdsDtc && other.code == code && other.status == status;

  @override
  int get hashCode => Object.hash(code, status);

  @override
  String toString() =>
      'UdsDtc($hex, status 0x${status.toRadixString(16).padLeft(2, '0')})';
}

/// Response to `reportNumberOfDTCByStatusMask` (0x19 0x01).
///
/// ```dart
/// final c = await uds.readDtcCountByStatusMask(0x08);
/// print('${c.count} confirmed DTCs');
/// ```
@immutable
final class UdsDtcCount {
  /// Creates a count.
  ///
  /// ```dart
  /// const UdsDtcCount(statusAvailabilityMask: 0xFF, formatIdentifier: 1, count: 2);
  /// ```
  const UdsDtcCount({
    required this.statusAvailabilityMask,
    required this.formatIdentifier,
    required this.count,
  });

  /// Status bits the ECU supports.
  final int statusAvailabilityMask;

  /// DTC format (0x00 SAE J2012-DA_DTCFormat_00, 0x01 ISO 14229-1, ...).
  final int formatIdentifier;

  /// Number of DTCs matching the mask.
  final int count;

  @override
  bool operator ==(Object other) =>
      other is UdsDtcCount &&
      other.statusAvailabilityMask == statusAvailabilityMask &&
      other.formatIdentifier == formatIdentifier &&
      other.count == count;

  @override
  int get hashCode =>
      Object.hash(statusAvailabilityMask, formatIdentifier, count);

  @override
  String toString() => 'UdsDtcCount($count)';
}
