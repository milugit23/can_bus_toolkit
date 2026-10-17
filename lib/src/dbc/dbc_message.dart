import 'package:meta/meta.dart';

import '../core/can_id.dart';
import 'dbc_signal.dart';

/// A message definition (`BO_`).
///
/// ```dart
/// final msg = db.messageByName('EngineData')!;
/// print('${msg.id} ${msg.length} bytes, ${msg.signals.length} signals');
/// ```
@immutable
final class DbcMessage {
  /// Creates a message. Normally produced by `DbcDatabase.parse`.
  ///
  /// ```dart
  /// DbcMessage(id: CanId.standard(0x100), name: 'Speed', length: 8,
  ///     transmitter: 'ECU', signals: const []);
  /// ```
  DbcMessage({
    required this.id,
    required this.name,
    required this.length,
    required this.transmitter,
    required List<DbcSignal> signals,
    this.comment,
    this.attributes = const {},
  }) : signals = List.unmodifiable(signals),
       _byName = {for (final s in signals) s.name: s};

  /// CAN ID (bit 31 of the DBC ID marks extended IDs).
  final CanId id;

  /// Message name.
  final String name;

  /// Data length in bytes.
  final int length;

  /// Transmitting node (`Vector__XXX` if none).
  final String transmitter;

  /// Signals in file order.
  final List<DbcSignal> signals;

  /// Comment from `CM_ BO_`.
  final String? comment;

  /// Attribute assignments from `BA_ ... BO_`, raw text.
  final Map<String, String> attributes;

  final Map<String, DbcSignal> _byName;

  /// The multiplexor signal (`M`), if any.
  ///
  /// ```dart
  /// final mux = msg.multiplexor?.name;
  /// ```
  DbcSignal? get multiplexor {
    for (final s in signals) {
      if (s.multiplexing is DbcMultiplexor) return s;
    }
    return null;
  }

  /// Signal by name, or null.
  ///
  /// ```dart
  /// msg.signal('EngineSpeed');
  /// ```
  DbcSignal? signal(String name) => _byName[name];

  @override
  String toString() =>
      'DbcMessage(${id.hex} $name, $length bytes, ${signals.length} signals)';
}
