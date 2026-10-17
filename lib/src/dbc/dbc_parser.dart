import 'package:meta/meta.dart';

import '../core/can_id.dart';
import 'dbc_exception.dart';
import 'dbc_lexer.dart';
import 'dbc_message.dart';
import 'dbc_node.dart';
import 'dbc_signal.dart';
import 'signal_codec.dart';

/// Everything [parseDbc] produces; `DbcDatabase` wraps it.
@internal
final class DbcParseResult {
  /// Creates a result.
  DbcParseResult({
    required this.version,
    required this.nodes,
    required this.messages,
    required this.valueTables,
    required this.comment,
    required this.attributes,
    required this.attributeDefinitions,
    required this.attributeDefaults,
    required this.warnings,
  });

  /// `VERSION` string.
  final String? version;

  /// Nodes.
  final List<DbcNode> nodes;

  /// Messages.
  final List<DbcMessage> messages;

  /// `VAL_TABLE_` tables.
  final Map<String, Map<int, String>> valueTables;

  /// Global `CM_`.
  final String? comment;

  /// Global `BA_`.
  final Map<String, String> attributes;

  /// `BA_DEF_` text after the name.
  final Map<String, String> attributeDefinitions;

  /// `BA_DEF_DEF_` values.
  final Map<String, String> attributeDefaults;

  /// Non-fatal problems.
  final List<String> warnings;
}

/// Parses DBC [text]. Throws [DbcParseException] with the position of the first error.
@internal
DbcParseResult parseDbc(String text) => _Parser(tokenizeDbc(text)).parse();

const _keywords = {
  'VERSION',
  'NS_',
  'BS_',
  'BU_',
  'BO_',
  'SG_',
  'CM_',
  'BA_DEF_',
  'BA_DEF_DEF_',
  'BA_',
  'VAL_',
  'VAL_TABLE_',
  'SIG_VALTYPE_',
  'EV_',
  'BO_TX_BU_',
  'SIG_GROUP_',
  'SG_MUL_VAL_',
  'ENVVAR_DATA_',
  'SGTYPE_',
  'SIG_TYPE_REF_',
  'BA_DEF_SGTYPE_',
  'BA_SGTYPE_',
  'CAT_DEF_',
  'CAT_',
  'FILTER',
  'BA_DEF_REL_',
  'BA_REL_',
  'BA_DEF_DEF_REL_',
  'BU_SG_REL_',
  'BU_EV_REL_',
  'BU_BO_REL_',
  'SG_TYPE_',
  'VECTOR__INDEPENDENT_SIG_MSG',
};

final class _SignalBuilder {
  _SignalBuilder(this.line, this.column);

  final int line;
  final int column;
  late String name;
  late int startBit;
  late int length;
  late DbcByteOrder byteOrder;
  late bool isSigned;
  late double factor;
  late double offset;
  late double minimum;
  late double maximum;
  late String unit;
  List<String> receivers = const [];
  DbcMultiplexing multiplexing = const DbcNotMultiplexed();
  DbcValueType valueType = DbcValueType.integer;
  Map<int, String> valueTable = const {};
  String? comment;
  final Map<String, String> attributes = {};

  DbcSignal build() => DbcSignal(
    name: name,
    startBit: startBit,
    length: length,
    byteOrder: byteOrder,
    isSigned: isSigned,
    factor: factor,
    offset: offset,
    minimum: minimum,
    maximum: maximum,
    unit: unit,
    receivers: List.unmodifiable(receivers),
    multiplexing: multiplexing,
    valueType: valueType,
    valueTable: Map.unmodifiable(valueTable),
    comment: comment,
    attributes: Map.unmodifiable(attributes),
  );
}

final class _MessageBuilder {
  _MessageBuilder(
    this.rawId,
    this.id,
    this.name,
    this.length,
    this.transmitter,
    this.line,
  );

  final int rawId;
  final CanId id;
  final String name;
  final int length;
  final String transmitter;
  final int line;
  final List<_SignalBuilder> signals = [];
  String? comment;
  final Map<String, String> attributes = {};
  bool pseudo = false;

  _SignalBuilder? signal(String n) {
    for (final s in signals) {
      if (s.name == n) return s;
    }
    return null;
  }
}

final class _Parser {
  _Parser(this._t);

  final List<DbcToken> _t;
  int _i = 0;

  String? _version;
  final List<String> _nodeNames = [];
  final Map<String, String> _nodeComments = {};
  final Map<String, Map<String, String>> _nodeAttributes = {};
  final List<_MessageBuilder> _messages = [];
  final Map<int, _MessageBuilder> _byRawId = {};
  final Map<String, Map<int, String>> _valueTables = {};
  String? _comment;
  final Map<String, String> _attributes = {};
  final Map<String, String> _definitions = {};
  final Map<String, String> _defaults = {};
  final List<String> _warnings = [];

  DbcToken get _peek => _t[_i];

  DbcToken _next() => _t[_i++];

  DbcParseException _error(String message, [DbcToken? at]) {
    final t = at ?? _peek;
    return DbcParseException(message, line: t.line, column: t.column);
  }

  bool _isPunct(String p) =>
      _peek.type == DbcTokenType.punct && _peek.text == p;

  void _expectPunct(String p) {
    if (!_isPunct(p)) throw _error('Expected "$p", found ${_describe(_peek)}');
    _i++;
  }

  String _expectIdentifier(String what) {
    final t = _peek;
    if (t.type != DbcTokenType.identifier) {
      throw _error('Expected $what, found ${_describe(t)}');
    }
    _i++;
    return t.text;
  }

  String _expectString(String what) {
    final t = _peek;
    if (t.type != DbcTokenType.string) {
      throw _error('Expected $what, found ${_describe(t)}');
    }
    _i++;
    return t.text;
  }

  num _expectNumber(String what) {
    final t = _peek;
    if (t.type != DbcTokenType.number) {
      throw _error('Expected $what, found ${_describe(t)}');
    }
    _i++;
    return num.parse(t.text);
  }

  int _expectInt(String what) {
    final t = _peek;
    final n = _expectNumber(what);
    if (n is! int) throw _error('Expected an integer for $what', t);
    return n;
  }

  /// A number possibly written as separate sign and digits (`- 1`).
  double _expectSignedNumber(String what) {
    var sign = 1;
    if (_isPunct('-')) {
      sign = -1;
      _i++;
    } else if (_isPunct('+')) {
      _i++;
    }
    return sign * _expectNumber(what).toDouble();
  }

  static String _describe(DbcToken t) => switch (t.type) {
    DbcTokenType.eof => 'end of file',
    DbcTokenType.string => 'string "${t.text}"',
    _ => '"${t.text}"',
  };

  bool get _atLineStart => _peek.startsLine || _peek.type == DbcTokenType.eof;

  void _skipStatement() {
    // Skip to ';' or to the next line that starts with a known keyword.
    _i++;
    while (_peek.type != DbcTokenType.eof) {
      if (_isPunct(';')) {
        _i++;
        return;
      }
      if (_peek.startsLine &&
          _peek.type == DbcTokenType.identifier &&
          _keywords.contains(_peek.text)) {
        return;
      }
      _i++;
    }
  }

  void _skipLine() {
    _i++;
    while (!_atLineStart) {
      _i++;
    }
  }

  DbcParseResult parse() {
    while (_peek.type != DbcTokenType.eof) {
      final t = _peek;
      if (t.type != DbcTokenType.identifier) {
        throw _error('Expected a keyword, found ${_describe(t)}');
      }
      switch (t.text) {
        case 'VERSION':
          _i++;
          _version = _expectString('version string');
        case 'BS_':
          _skipLine();
        case 'BU_':
          _parseNodes();
        case 'BO_':
          _parseMessage();
        case 'SG_':
          throw _error('SG_ outside a BO_ message');
        case 'CM_':
          _parseComment();
        case 'BA_DEF_':
          _parseAttributeDefinition();
        case 'BA_DEF_DEF_':
          _parseAttributeDefault();
        case 'BA_':
          _parseAttribute();
        case 'VAL_TABLE_':
          _parseValueTable();
        case 'VAL_':
          _parseValueDescriptions();
        case 'SIG_VALTYPE_':
          _parseSignalValueType();
        case 'SG_MUL_VAL_':
          _warnings.add(
            'Line ${t.line}: extended multiplexing (SG_MUL_VAL_) is not supported and was ignored',
          );
          _skipStatement();
        default:
          if (!_keywords.contains(t.text)) {
            _warnings.add(
              'Line ${t.line}: unknown statement "${t.text}" skipped',
            );
          }
          _skipStatement();
      }
    }
    return _finish();
  }

  void _parseNodes() {
    _i++;
    _expectPunct(':');
    while (!_atLineStart) {
      _nodeNames.add(_expectIdentifier('node name'));
    }
  }

  void _parseMessage() {
    final start = _next();
    final idToken = _peek;
    final rawId = _expectInt('message ID');
    if (rawId < 0 || rawId > 0xFFFFFFFF) {
      throw _error('Message ID out of range', idToken);
    }
    final name = _expectIdentifier('message name');
    _expectPunct(':');
    final length = _expectInt('message length');
    if (length < 0 || length > 64) {
      throw _error('Message length must be 0-64 bytes');
    }
    final transmitter = _atLineStart
        ? 'Vector__XXX'
        : _expectIdentifier('transmitter');
    final extended = rawId & 0x80000000 != 0;
    final pseudo = name == 'VECTOR__INDEPENDENT_SIG_MSG';
    final id = rawId & (extended ? 0x1FFFFFFF : 0x7FFFFFFF);
    if (!pseudo && !extended && id > CanId.maxStandard) {
      throw _error(
        'Standard ID $id exceeds 0x7FF (set bit 31 for extended IDs)',
        idToken,
      );
    }
    final msg = _MessageBuilder(
      rawId,
      pseudo ? CanId(0, isExtended: true) : CanId(id, isExtended: extended),
      name,
      length,
      transmitter,
      start.line,
    )..pseudo = pseudo;
    _messages.add(msg);
    _byRawId[rawId] = msg;
    while (_peek.type == DbcTokenType.identifier && _peek.text == 'SG_') {
      msg.signals.add(_parseSignal());
    }
  }

  _SignalBuilder _parseSignal() {
    final start = _next();
    final s = _SignalBuilder(start.line, start.column)
      ..name = _expectIdentifier('signal name');
    if (_peek.type == DbcTokenType.identifier) {
      final muxToken = _next();
      final m = RegExp(r'^(?:M|m(\d+)(M?))$').firstMatch(muxToken.text);
      if (m == null) {
        throw _error(
          'Invalid multiplexer indicator "${muxToken.text}"',
          muxToken,
        );
      }
      if (m.group(1) == null) {
        s.multiplexing = const DbcMultiplexor();
      } else {
        s.multiplexing = DbcMultiplexed(int.parse(m.group(1)!));
        if (m.group(2)!.isNotEmpty) {
          _warnings.add(
            'Line ${muxToken.line}: extended multiplexing "${muxToken.text}" treated as m${m.group(1)}',
          );
        }
      }
    }
    _expectPunct(':');
    s.startBit = _expectInt('start bit');
    _expectPunct('|');
    final lengthToken = _peek;
    s.length = _expectInt('signal length');
    if (s.length < 1 || s.length > 64) {
      throw _error('Signal length must be 1-64 bits', lengthToken);
    }
    _expectPunct('@');
    final orderToken = _peek;
    final order = _expectInt('byte order (0 or 1)');
    if (order != 0 && order != 1) {
      throw _error('Byte order must be 0 (Motorola) or 1 (Intel)', orderToken);
    }
    s.byteOrder = order == 1 ? DbcByteOrder.intel : DbcByteOrder.motorola;
    if (_isPunct('+')) {
      s.isSigned = false;
    } else if (_isPunct('-')) {
      s.isSigned = true;
    } else {
      throw _error('Expected "+" or "-" after the byte order');
    }
    _i++;
    _expectPunct('(');
    s.factor = _expectSignedNumber('factor');
    _expectPunct(',');
    s.offset = _expectSignedNumber('offset');
    _expectPunct(')');
    if (s.factor == 0) throw _error('Factor must not be 0');
    _expectPunct('[');
    s.minimum = _expectSignedNumber('minimum');
    _expectPunct('|');
    s.maximum = _expectSignedNumber('maximum');
    _expectPunct(']');
    s.unit = _expectString('unit');
    final receivers = <String>[];
    while (!_atLineStart) {
      if (_isPunct(',')) {
        _i++;
        continue;
      }
      receivers.add(_expectIdentifier('receiver'));
    }
    s.receivers = receivers;
    return s;
  }

  void _parseComment() {
    _i++;
    if (_peek.type == DbcTokenType.string) {
      _comment = _next().text;
      _expectPunct(';');
      return;
    }
    final kind = _expectIdentifier('comment target');
    switch (kind) {
      case 'BU_':
        final node = _expectIdentifier('node name');
        _nodeComments[node] = _expectString('comment');
      case 'BO_':
        final idToken = _peek;
        final id = _expectInt('message ID');
        final text = _expectString('comment');
        final msg = _byRawId[id];
        if (msg == null) {
          _warn(idToken, 'comment for unknown message $id');
        } else {
          msg.comment = text;
        }
      case 'SG_':
        final idToken = _peek;
        final id = _expectInt('message ID');
        final name = _expectIdentifier('signal name');
        final text = _expectString('comment');
        final sig = _byRawId[id]?.signal(name);
        if (sig == null) {
          _warn(idToken, 'comment for unknown signal $id $name');
        } else {
          sig.comment = text;
        }
      case 'EV_':
        _expectIdentifier('environment variable');
        _expectString('comment');
      default:
        throw _error('Unknown comment target "$kind"', _t[_i - 1]);
    }
    _expectPunct(';');
  }

  void _parseAttributeDefinition() {
    _i++;
    if (_peek.type == DbcTokenType.identifier) {
      _i++; // object type: BU_, BO_, SG_, EV_
    }
    final name = _expectString('attribute name');
    final parts = <String>[];
    while (!_isPunct(';')) {
      if (_peek.type == DbcTokenType.eof) {
        throw _error('Missing ";" after BA_DEF_');
      }
      final t = _next();
      parts.add(t.type == DbcTokenType.string ? '"${t.text}"' : t.text);
    }
    _i++;
    _definitions[name] = parts.join(' ').replaceAll(' ,', ',');
  }

  void _parseAttributeDefault() {
    _i++;
    final name = _expectString('attribute name');
    _defaults[name] = _attributeValue();
    _expectPunct(';');
  }

  void _parseAttribute() {
    _i++;
    final name = _expectString('attribute name');
    if (_peek.type == DbcTokenType.identifier &&
        const {'BU_', 'BO_', 'SG_', 'EV_'}.contains(_peek.text)) {
      final kind = _next().text;
      switch (kind) {
        case 'BU_':
          final node = _expectIdentifier('node name');
          _nodeAttributes.putIfAbsent(node, () => {})[name] = _attributeValue();
        case 'BO_':
          final idToken = _peek;
          final id = _expectInt('message ID');
          final value = _attributeValue();
          final msg = _byRawId[id];
          if (msg == null) {
            _warn(idToken, 'attribute for unknown message $id');
          } else {
            msg.attributes[name] = value;
          }
        case 'SG_':
          final idToken = _peek;
          final id = _expectInt('message ID');
          final sigName = _expectIdentifier('signal name');
          final value = _attributeValue();
          final sig = _byRawId[id]?.signal(sigName);
          if (sig == null) {
            _warn(idToken, 'attribute for unknown signal $id $sigName');
          } else {
            sig.attributes[name] = value;
          }
        default:
          _expectIdentifier('environment variable');
          _attributeValue();
      }
    } else {
      _attributes[name] = _attributeValue();
    }
    _expectPunct(';');
  }

  /// Attribute value as raw text: string content, or the number as written.
  String _attributeValue() {
    final t = _peek;
    if (t.type == DbcTokenType.string || t.type == DbcTokenType.number) {
      _i++;
      return t.text;
    }
    if (_isPunct('-') || _isPunct('+')) {
      _i++;
      final n = _peek;
      if (n.type != DbcTokenType.number) {
        throw _error('Expected a number after "${t.text}"');
      }
      _i++;
      return t.text == '-' ? '-${n.text}' : n.text;
    }
    throw _error('Expected an attribute value, found ${_describe(t)}');
  }

  Map<int, String> _valueDescriptions() {
    final out = <int, String>{};
    while (!_isPunct(';')) {
      if (_peek.type == DbcTokenType.eof) {
        throw _error('Missing ";" after value descriptions');
      }
      final keyToken = _peek;
      final key = _expectSignedNumber('value');
      if (!key.isFinite || key != key.roundToDouble()) {
        throw _error('Value table keys must be integers', keyToken);
      }
      out[key.toInt()] = _expectString('value description');
    }
    _i++;
    return out;
  }

  void _parseValueTable() {
    _i++;
    final name = _expectIdentifier('value table name');
    _valueTables[name] = Map.unmodifiable(_valueDescriptions());
  }

  void _parseValueDescriptions() {
    final start = _next();
    if (_peek.type == DbcTokenType.identifier) {
      // VAL_ for an environment variable.
      _i++;
      _valueDescriptions();
      return;
    }
    final id = _expectInt('message ID');
    final name = _expectIdentifier('signal name');
    final values = _valueDescriptions();
    final sig = _byRawId[id]?.signal(name);
    if (sig == null) {
      _warn(start, 'value descriptions for unknown signal $id $name');
    } else {
      sig.valueTable = values;
    }
  }

  void _parseSignalValueType() {
    final start = _next();
    final id = _expectInt('message ID');
    final name = _expectIdentifier('signal name');
    if (_isPunct(':')) _i++;
    final typeToken = _peek;
    final type = _expectInt('value type');
    _expectPunct(';');
    final sig = _byRawId[id]?.signal(name);
    if (sig == null) {
      _warn(start, 'value type for unknown signal $id $name');
      return;
    }
    switch (type) {
      case 0:
        sig.valueType = DbcValueType.integer;
      case 1:
        if (sig.length != 32) {
          throw _error('Float signal $name must be 32 bits', typeToken);
        }
        sig.valueType = DbcValueType.float32;
      case 2:
        if (sig.length != 64) {
          throw _error('Double signal $name must be 64 bits', typeToken);
        }
        sig.valueType = DbcValueType.float64;
      default:
        throw _error('Signal value type must be 0, 1 or 2', typeToken);
    }
  }

  void _warn(DbcToken at, String message) =>
      _warnings.add('Line ${at.line}: $message');

  DbcParseResult _finish() {
    final messages = <DbcMessage>[];
    final seen = <CanId, String>{};
    for (final m in _messages) {
      if (m.pseudo) continue;
      final previous = seen[m.id];
      if (previous != null) {
        throw DbcParseException(
          'Message ID ${m.id.hex} used by $previous and ${m.name}',
          line: m.line,
          column: 1,
        );
      }
      seen[m.id] = m.name;
      final hasMux = m.signals.any((s) => s.multiplexing is DbcMultiplexor);
      if (m.signals.where((s) => s.multiplexing is DbcMultiplexor).length > 1) {
        throw DbcParseException(
          '${m.name} has more than one multiplexor',
          line: m.line,
          column: 1,
        );
      }
      final names = <String>{};
      for (final s in m.signals) {
        if (!names.add(s.name)) {
          throw DbcParseException(
            'Duplicate signal ${s.name} in ${m.name}',
            line: s.line,
            column: s.column,
          );
        }
        if (s.multiplexing is DbcMultiplexed && !hasMux) {
          throw DbcParseException(
            'Multiplexed signal ${s.name} in ${m.name} has no multiplexor (M)',
            line: s.line,
            column: s.column,
          );
        }
      }
      final built = m.signals.map((s) => s.build()).toList();
      for (final s in built) {
        if (!SignalCodec.fits(s, m.length)) {
          _warnings.add(
            '${m.name}.${s.name} does not fit in ${m.length} bytes; it is skipped when decoding',
          );
        }
      }
      messages.add(
        DbcMessage(
          id: m.id,
          name: m.name,
          length: m.length,
          transmitter: m.transmitter,
          signals: built,
          comment: m.comment,
          attributes: Map.unmodifiable(m.attributes),
        ),
      );
    }
    return DbcParseResult(
      version: _version,
      nodes: List.unmodifiable([
        for (final n in _nodeNames)
          DbcNode(
            name: n,
            comment: _nodeComments[n],
            attributes: Map.unmodifiable(_nodeAttributes[n] ?? {}),
          ),
      ]),
      messages: List.unmodifiable(messages),
      valueTables: Map.unmodifiable(_valueTables),
      comment: _comment,
      attributes: Map.unmodifiable(_attributes),
      attributeDefinitions: Map.unmodifiable(_definitions),
      attributeDefaults: Map.unmodifiable(_defaults),
      warnings: List.unmodifiable(_warnings),
    );
  }
}
