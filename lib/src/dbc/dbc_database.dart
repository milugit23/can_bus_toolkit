import 'dart:typed_data';

import '../core/can_frame.dart';
import '../core/can_id.dart';
import 'dbc_message.dart';
import 'dbc_node.dart';
import 'dbc_parser.dart';
import 'dbc_signal.dart';
import 'decoded_message.dart';
import 'signal_codec.dart';

/// A parsed DBC file: decodes frames into signals and encodes signals into frames.
///
/// Supported: `VERSION`, `BU_`, `BO_`, `SG_` (Intel and Motorola, signed and
/// unsigned, factor/offset/range/unit/receivers, simple multiplexing `M` / `mN`),
/// `VAL_`, `VAL_TABLE_`, `CM_`, `BA_DEF_` / `BA_DEF_DEF_` / `BA_` (raw text) and
/// `SIG_VALTYPE_` (IEEE float/double signals). Other statements are skipped and listed
/// in [warnings]. Extended multiplexing (`SG_MUL_VAL_`) is not supported.
///
/// ```dart
/// final db = DbcDatabase.parse(await File('vehicle.dbc').readAsString());
/// bus.frames.listen((frame) {
///   final decoded = db.decode(frame);
///   if (decoded != null) print(decoded);
/// });
/// ```
final class DbcDatabase {
  DbcDatabase._(DbcParseResult r)
    : version = r.version,
      nodes = r.nodes,
      messages = r.messages,
      valueTables = r.valueTables,
      comment = r.comment,
      attributes = r.attributes,
      attributeDefinitions = r.attributeDefinitions,
      attributeDefaults = r.attributeDefaults,
      warnings = r.warnings,
      _byId = {for (final m in r.messages) m.id: m},
      _byName = {for (final m in r.messages) m.name: m};

  /// Parses DBC [content]. Throws [DbcParseException] with line and column of the
  /// first error.
  ///
  /// ```dart
  /// final db = DbcDatabase.parse(dbcText);
  /// print('${db.messages.length} messages, warnings: ${db.warnings}');
  /// ```
  factory DbcDatabase.parse(String content) => DbcDatabase._(parseDbc(content));

  /// `VERSION` string, if present.
  final String? version;

  /// Nodes from `BU_`.
  final List<DbcNode> nodes;

  /// Messages in file order.
  final List<DbcMessage> messages;

  /// Named value tables from `VAL_TABLE_`.
  final Map<String, Map<int, String>> valueTables;

  /// Global comment (`CM_ "..."`).
  final String? comment;

  /// Global attribute assignments (`BA_ "name" value`), raw text.
  final Map<String, String> attributes;

  /// Attribute definitions (`BA_DEF_`), raw text after the name.
  final Map<String, String> attributeDefinitions;

  /// Attribute defaults (`BA_DEF_DEF_`), raw text.
  final Map<String, String> attributeDefaults;

  /// Non-fatal problems found while parsing (skipped statements, dangling
  /// references, signals that do not fit their message).
  final List<String> warnings;

  final Map<CanId, DbcMessage> _byId;
  final Map<String, DbcMessage> _byName;

  /// Message with [id], or null.
  ///
  /// ```dart
  /// db.messageById(CanId.extended(0x18FEF100));
  /// ```
  DbcMessage? messageById(CanId id) => _byId[id];

  /// Message named [name], or null.
  ///
  /// ```dart
  /// db.messageByName('EngineData');
  /// ```
  DbcMessage? messageByName(String name) => _byName[name];

  /// Decodes [frame], or returns null if its ID is not in the database (or it is a
  /// remote or error frame). Signals that do not fit in the frame's data are left
  /// out; for multiplexed messages only the active branch is decoded.
  ///
  /// ```dart
  /// final rpm = db.decode(frame)?['EngineSpeed'];
  /// ```
  DecodedMessage? decode(CanFrame frame) {
    if (frame.isError || frame.isRtr) return null;
    final msg = _byId[frame.canId];
    if (msg == null) return null;
    final data = frame.data;
    final out = <String, DecodedSignal>{};
    int? muxValue;
    final mux = msg.multiplexor;
    if (mux != null && SignalCodec.fits(mux, data.length)) {
      muxValue = SignalCodec.decodeRaw(mux, data).toInt();
    }
    for (final s in msg.signals) {
      final m = s.multiplexing;
      if (m is DbcMultiplexed && m.value != muxValue) continue;
      if (!SignalCodec.fits(s, data.length)) continue;
      final raw = SignalCodec.decodeRaw(s, data);
      out[s.name] = DecodedSignal(
        signal: s,
        raw: raw,
        value: s.rawToPhysical(raw),
        text: raw is int ? s.valueTable[raw] : null,
      );
    }
    return DecodedMessage(message: msg, frame: frame, signals: out);
  }

  /// Builds a frame for [messageName] from physical [values].
  ///
  /// Signals not in [values] get their `GenSigStartValue` attribute (a raw value) or
  /// 0. For multiplexed messages pass the multiplexor value, or only signals of one
  /// branch so it can be inferred. Throws [ArgumentError] for unknown names or
  /// signals of another branch or messages longer than 8 bytes (CAN FD), and
  /// [RangeError] for values outside the signal's range or bit length.
  ///
  /// ```dart
  /// final frame = db.encode('EngineData', {'EngineSpeed': 1726, 'CoolantTemp': 83});
  /// await bus.send(frame);
  /// ```
  CanFrame encode(String messageName, Map<String, num> values) {
    final msg = _byName[messageName];
    if (msg == null) {
      throw ArgumentError.value(
        messageName,
        'messageName',
        'not in the database',
      );
    }
    for (final name in values.keys) {
      if (msg.signal(name) == null) {
        throw ArgumentError.value(
          name,
          'values',
          'no signal $name in $messageName',
        );
      }
    }
    if (msg.length > 8) {
      throw ArgumentError(
        '${msg.name} is ${msg.length} bytes; only classic CAN (8 bytes) can be encoded',
      );
    }
    final data = Uint8List(msg.length);
    final mux = msg.multiplexor;
    int? muxValue;
    if (mux != null) {
      final given = values[mux.name];
      if (given != null) {
        muxValue = _rawFor(mux, given).toInt();
      } else {
        final branches = {
          for (final name in values.keys)
            if (msg.signal(name)!.multiplexing case DbcMultiplexed(
              :final value,
            ))
              value,
        };
        if (branches.length > 1) {
          throw ArgumentError(
            'Signals of several multiplexer branches given for $messageName: $branches',
          );
        }
        muxValue = branches.isEmpty ? _defaultRaw(mux).toInt() : branches.first;
      }
    }
    for (final s in msg.signals) {
      final m = s.multiplexing;
      if (m is DbcMultiplexed && m.value != muxValue) {
        if (values.containsKey(s.name)) {
          throw ArgumentError(
            '${s.name} belongs to branch ${m.value}, but the multiplexor is $muxValue',
          );
        }
        continue;
      }
      if (!SignalCodec.fits(s, msg.length)) continue;
      final num raw;
      if (identical(s, mux)) {
        raw = muxValue!;
      } else if (values.containsKey(s.name)) {
        raw = _rawFor(s, values[s.name]!);
      } else {
        raw = _defaultRaw(s);
      }
      SignalCodec.insertBits(s, data, SignalCodec.encodeRaw(s, raw));
    }
    return CanFrame(
      id: msg.id.value,
      data: data.length > 8 ? data.sublist(0, 8) : data,
      isExtended: msg.id.isExtended,
    );
  }

  num _rawFor(DbcSignal s, num physical) {
    if (s.valueType == DbcValueType.integer) return s.physicalToRaw(physical);
    return (physical - s.offset) / s.factor;
  }

  num _defaultRaw(DbcSignal s) {
    final text =
        s.attributes['GenSigStartValue'] ??
        attributeDefaults['GenSigStartValue'];
    final n = text == null ? null : num.tryParse(text);
    if (n == null) return 0;
    return s.valueType == DbcValueType.integer ? n.toInt() : n;
  }

  @override
  String toString() =>
      'DbcDatabase(${messages.length} messages, ${nodes.length} nodes)';
}
