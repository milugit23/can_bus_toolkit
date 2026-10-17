import 'dart:typed_data';

import 'package:meta/meta.dart';

/// Responses to one OBD-II request, keyed by the responding CAN ID (for example
/// 0x7E8 for the engine ECU in 11-bit addressing).
///
/// ```dart
/// final rpm = await obd.readPid(0x0C);
/// rpm.byEcu.forEach((ecu, v) => print('${ecu.toRadixString(16)}: ${v.value} ${v.unit}'));
/// ```
@immutable
final class ObdEcuResponses<T> {
  /// Creates a response set.
  ///
  /// ```dart
  /// const ObdEcuResponses({0x7E8: 'TESTVIN0000000001'});
  /// ```
  const ObdEcuResponses(this.byEcu);

  /// Responses per responding CAN ID, in ascending ID order.
  final Map<int, T> byEcu;

  /// The response of the lowest responding ID (normally the engine ECU), or null.
  ///
  /// ```dart
  /// final vin = (await obd.readVin()).first;
  /// ```
  T? get first {
    if (byEcu.isEmpty) return null;
    final ids = byEcu.keys.toList()..sort();
    return byEcu[ids.first];
  }

  /// Whether no ECU responded.
  bool get isEmpty => byEcu.isEmpty;

  @override
  String toString() => 'ObdEcuResponses($byEcu)';
}

/// A decoded (or raw) OBD-II parameter.
///
/// ```dart
/// final v = (await obd.readPid(0x0D)).first!;
/// print('${v.name}: ${v.value} ${v.unit}'); // Vehicle speed: 42.0 km/h
/// ```
@immutable
final class ObdPidValue {
  /// Creates a value.
  ///
  /// ```dart
  /// ObdPidValue(pid: 0x0D, name: 'Vehicle speed', value: 42, unit: 'km/h', raw: Uint8List(1));
  /// ```
  const ObdPidValue({
    required this.pid,
    required this.name,
    required this.value,
    required this.unit,
    required this.raw,
  });

  /// Parameter ID.
  final int pid;

  /// Human-readable name, or `PID 0xNN` if unknown.
  final String name;

  /// Decoded value, or null for PIDs the toolkit does not decode.
  final double? value;

  /// Unit of [value], empty if none.
  final String unit;

  /// Data bytes after the PID byte.
  final Uint8List raw;

  @override
  String toString() => value == null
      ? '$name: ${raw.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}'
      : '$name: ${value!.toStringAsFixed(value! % 1 == 0 ? 0 : 2)} $unit'
            .trimRight();
}

/// One sample from `ObdClient.poll`.
///
/// ```dart
/// obd.poll([0x0C, 0x0D]).listen((s) => print('${s.ecu}: ${s.value}'));
/// ```
@immutable
final class ObdPidSample {
  /// Creates a sample.
  ///
  /// ```dart
  /// ObdPidSample(ecu: 0x7E8, value: v, time: DateTime.now());
  /// ```
  const ObdPidSample({
    required this.ecu,
    required this.value,
    required this.time,
  });

  /// Responding CAN ID.
  final int ecu;

  /// Decoded value.
  final ObdPidValue value;

  /// When the response arrived.
  final DateTime time;

  @override
  String toString() => 'ObdPidSample(0x${ecu.toRadixString(16)}, $value)';
}
