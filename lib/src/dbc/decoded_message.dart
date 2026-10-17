import 'package:meta/meta.dart';

import '../core/can_frame.dart';
import 'dbc_message.dart';
import 'dbc_signal.dart';

/// One decoded signal value.
///
/// ```dart
/// final s = decoded.signals['GearState']!;
/// print('${s.value} ${s.unit} ${s.text ?? ''}'); // 3.0  Drive
/// ```
@immutable
final class DecodedSignal {
  /// Creates a decoded value.
  ///
  /// ```dart
  /// DecodedSignal(signal: sig, raw: 3, value: 3, text: 'Drive');
  /// ```
  const DecodedSignal({
    required this.signal,
    required this.raw,
    required this.value,
    this.text,
  });

  /// Definition.
  final DbcSignal signal;

  /// Raw value: integer, or the IEEE value for float signals.
  final num raw;

  /// Physical value (raw * factor + offset).
  final double value;

  /// Value table text for [raw], if defined.
  final String? text;

  /// Unit from the definition.
  String get unit => signal.unit;

  @override
  String toString() {
    final number = value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toString();
    final suffix = text == null ? '' : ' ($text)';
    return '${signal.name} = $number${unit.isEmpty ? '' : ' $unit'}$suffix';
  }
}

/// A frame decoded with a DBC message definition.
///
/// ```dart
/// final decoded = db.decode(frame);
/// decoded?.signals.forEach((name, s) => print(s));
/// ```
@immutable
final class DecodedMessage {
  /// Creates a decoded message.
  ///
  /// ```dart
  /// DecodedMessage(message: msg, frame: frame, signals: {...});
  /// ```
  DecodedMessage({
    required this.message,
    required this.frame,
    required Map<String, DecodedSignal> signals,
  }) : signals = Map.unmodifiable(signals);

  /// Definition.
  final DbcMessage message;

  /// The decoded frame.
  final CanFrame frame;

  /// Decoded signals by name: non-multiplexed signals, the multiplexor, and the
  /// signals of the active multiplexed branch. Signals that do not fit in the
  /// frame's data are left out.
  final Map<String, DecodedSignal> signals;

  /// Physical value of [name], or null.
  ///
  /// ```dart
  /// final rpm = decoded['EngineSpeed'];
  /// ```
  double? operator [](String name) => signals[name]?.value;

  @override
  String toString() => '${message.name}: ${signals.values.join(', ')}';
}
