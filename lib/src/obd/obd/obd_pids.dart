import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'obd_responses.dart';

/// Definition of a mode 01 / 02 parameter (SAE J1979).
///
/// ```dart
/// final def = ObdPids.definitions[0x0C]!;
/// print('${def.name} [${def.unit}]'); // Engine speed [rpm]
/// ```
@immutable
final class ObdPidDefinition {
  /// Creates a definition.
  ///
  /// ```dart
  /// ObdPidDefinition(0x0D, 'Vehicle speed', 'km/h', 1, (d) => d[0].toDouble());
  /// ```
  const ObdPidDefinition(
    this.pid,
    this.name,
    this.unit,
    this.length,
    this.decode,
  );

  /// Parameter ID.
  final int pid;

  /// Name.
  final String name;

  /// Unit of the decoded value.
  final String unit;

  /// Data bytes the formula needs.
  final int length;

  /// Formula from data bytes (after the PID byte) to the physical value.
  final double Function(Uint8List data) decode;
}

/// Decoders for common mode 01 / 02 PIDs.
///
/// ```dart
/// ObdPids.decode(0x0C, Uint8List.fromList([0x1A, 0xF8])).value; // 1726.0 rpm
/// ```
abstract final class ObdPids {
  /// Supported-PID bitmap PIDs (0x00, 0x20, ... 0xC0).
  ///
  /// ```dart
  /// ObdPids.supportedPidRanges.first; // 0x00
  /// ```
  static const supportedPidRanges = [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0, 0xC0];

  static double _u8(Uint8List d) => d[0].toDouble();
  static double _u16(Uint8List d) => (d[0] * 256 + d[1]).toDouble();
  static double _percent(Uint8List d) => d[0] * 100 / 255;
  static double _temp(Uint8List d) => d[0] - 40.0;

  /// Known PIDs.
  ///
  /// ```dart
  /// ObdPids.definitions.keys; // 0x04, 0x05, 0x0B, ...
  /// ```
  static final Map<int, ObdPidDefinition> definitions = Map.unmodifiable({
    for (final d in [
      ObdPidDefinition(0x04, 'Calculated engine load', '%', 1, _percent),
      ObdPidDefinition(0x05, 'Engine coolant temperature', '°C', 1, _temp),
      ObdPidDefinition(
        0x0B,
        'Intake manifold absolute pressure',
        'kPa',
        1,
        _u8,
      ),
      ObdPidDefinition(0x0C, 'Engine speed', 'rpm', 2, (d) => _u16(d) / 4),
      ObdPidDefinition(0x0D, 'Vehicle speed', 'km/h', 1, _u8),
      ObdPidDefinition(0x0F, 'Intake air temperature', '°C', 1, _temp),
      ObdPidDefinition(
        0x10,
        'Mass air flow rate',
        'g/s',
        2,
        (d) => _u16(d) / 100,
      ),
      ObdPidDefinition(0x11, 'Throttle position', '%', 1, _percent),
      ObdPidDefinition(0x1F, 'Run time since engine start', 's', 2, _u16),
      ObdPidDefinition(0x2F, 'Fuel tank level', '%', 1, _percent),
      ObdPidDefinition(0x33, 'Absolute barometric pressure', 'kPa', 1, _u8),
      ObdPidDefinition(
        0x42,
        'Control module voltage',
        'V',
        2,
        (d) => _u16(d) / 1000,
      ),
      ObdPidDefinition(0x46, 'Ambient air temperature', '°C', 1, _temp),
      ObdPidDefinition(0x5C, 'Engine oil temperature', '°C', 1, _temp),
      ObdPidDefinition(0x5E, 'Engine fuel rate', 'L/h', 2, (d) => _u16(d) / 20),
    ])
      d.pid: d,
  });

  /// Name of [pid], or `PID 0xNN`.
  ///
  /// ```dart
  /// ObdPids.name(0x0D); // 'Vehicle speed'
  /// ```
  static String name(int pid) =>
      definitions[pid]?.name ??
      'PID 0x${pid.toRadixString(16).toUpperCase().padLeft(2, '0')}';

  /// Decodes [data] (bytes after the PID). Unknown PIDs and short data give a value
  /// of null with the raw bytes kept.
  ///
  /// ```dart
  /// ObdPids.decode(0x05, Uint8List.fromList([0x7B])).value; // 83.0
  /// ```
  static ObdPidValue decode(int pid, Uint8List data) {
    final def = definitions[pid];
    final value = def != null && data.length >= def.length
        ? def.decode(data)
        : null;
    return ObdPidValue(
      pid: pid,
      name: name(pid),
      value: value,
      unit: def?.unit ?? '',
      raw: data,
    );
  }

  /// PIDs marked supported in a 4-byte bitmap returned for [rangeStart].
  ///
  /// ```dart
  /// ObdPids.supportedFromBitmap(0x00, Uint8List.fromList([0x80, 0, 0, 0x01])); // {0x01, 0x20}
  /// ```
  static Set<int> supportedFromBitmap(int rangeStart, Uint8List bitmap) {
    final out = <int>{};
    for (var byte = 0; byte < 4 && byte < bitmap.length; byte++) {
      for (var bit = 0; bit < 8; bit++) {
        if (bitmap[byte] & (0x80 >> bit) != 0) {
          out.add(rangeStart + byte * 8 + bit + 1);
        }
      }
    }
    return out;
  }
}
