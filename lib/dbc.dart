/// DBC file parsing and CAN signal decoding/encoding. Pure Dart; works with frames
/// from any `CanBus`.
///
/// ```dart
/// import 'package:can_bus_toolkit/dbc.dart';
///
/// final db = DbcDatabase.parse(dbcText);
/// final decoded = db.decode(frame);
/// print(decoded?['EngineSpeed']);
/// ```
library;

export 'src/dbc/dbc_database.dart' show DbcDatabase;
export 'src/dbc/dbc_exception.dart' show DbcParseException;
export 'src/dbc/dbc_message.dart' show DbcMessage;
export 'src/dbc/dbc_node.dart' show DbcNode;
export 'src/dbc/dbc_signal.dart'
    show
        DbcByteOrder,
        DbcMultiplexed,
        DbcMultiplexing,
        DbcMultiplexor,
        DbcNotMultiplexed,
        DbcSignal,
        DbcValueType;
export 'src/dbc/decoded_message.dart' show DecodedMessage, DecodedSignal;
