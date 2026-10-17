import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/dbc.dart';
import 'package:can_bus_toolkit/src/dbc/signal_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DbcDatabase db;

  setUpAll(
    () => db = DbcDatabase.parse(
      File('test/dbc/fixtures/sample.dbc').readAsStringSync(),
    ),
  );

  CanFrame std(int id, List<int> data) => CanFrame.standard(id, data);

  group('parsing', () {
    test('header, nodes, comments and attributes', () {
      expect(db.version, '1.0');
      expect(db.nodes.map((n) => n.name), ['ECU1', 'ECU2', 'GW']);
      expect(db.nodes.first.comment, 'Engine control unit');
      expect(db.nodes.first.attributes, {
        'NodeLayerModules': 'CANoeILNLVector.dll',
      });
      expect(db.comment, 'Sample database for can_bus_toolkit tests');
      expect(db.attributes, {'BusType': 'CAN'});
      expect(db.attributeDefaults, {
        'GenMsgCycleTime': '100',
        'GenSigStartValue': '0',
        'BusType': '',
      });
      expect(db.attributeDefinitions['GenMsgCycleTime'], 'INT 0 10000');
      expect(db.attributeDefinitions['BusType'], 'STRING');
      expect(db.valueTables['GearTable'], {0: 'P', 1: 'R', 2: 'N', 3: 'D'});
      expect(db.warnings, isEmpty);
      expect(db.toString(), 'DbcDatabase(5 messages, 3 nodes)');
    });

    test('messages and signals', () {
      expect(db.messages.map((m) => m.name), [
        'EngineData',
        'CruiseControl',
        'MuxMessage',
        'FloatMessage',
        'DoubleMessage',
      ]);
      final engine = db.messageByName('EngineData')!;
      expect(engine.id, CanId.standard(0x100));
      expect(engine.length, 8);
      expect(engine.transmitter, 'ECU1');
      expect(engine.comment, 'Engine status, sent every 20 ms');
      expect(engine.attributes, {'GenMsgCycleTime': '20'});
      expect(engine.multiplexor, isNull);
      expect(
        engine.toString(),
        'DbcMessage(100 EngineData, 8 bytes, 4 signals)',
      );
      final rpm = engine.signal('EngineSpeed')!;
      expect(
        (rpm.startBit, rpm.length, rpm.byteOrder, rpm.isSigned),
        (0, 16, DbcByteOrder.intel, false),
      );
      expect(
        (rpm.factor, rpm.offset, rpm.minimum, rpm.maximum, rpm.unit),
        (0.25, 0.0, 0.0, 16383.75, 'rpm'),
      );
      expect(rpm.receivers, ['GW', 'ECU2']);
      expect(rpm.comment, 'Crankshaft speed.\nSecond line with a "quote".');
      expect(
        rpm.toString(),
        'DbcSignal(EngineSpeed: 0|16@1+ (0.25,0.0) "rpm")',
      );
      expect(engine.signal('CoolantTemp')!.attributes, {
        'GenSigStartValue': '120',
      });
      expect(engine.signal('Torque')!.isSigned, isTrue);
      expect(engine.signal('GearState')!.valueTable[3], 'Drive');
      final cruise = db.messageById(CanId.extended(0x18FEF100))!;
      expect(cruise.name, 'CruiseControl');
      expect(cruise.signal('WheelSpeed')!.byteOrder, DbcByteOrder.motorola);
      final mux = db.messageByName('MuxMessage')!;
      expect(mux.multiplexor!.name, 'MuxSelector');
      expect(mux.signal('SensorA')!.multiplexing, const DbcMultiplexed(0));
      expect(mux.signal('Counter')!.multiplexing, const DbcNotMultiplexed());
      expect(
        db.messageByName('FloatMessage')!.signal('Ratio')!.valueType,
        DbcValueType.float32,
      );
      expect(
        db.messageByName('DoubleMessage')!.signal('Big')!.valueType,
        DbcValueType.float64,
      );
      expect(db.messageByName('VECTOR__INDEPENDENT_SIG_MSG'), isNull);
      expect(db.messageById(CanId.standard(0x7FF)), isNull);
    });
  });

  group('decode', () {
    test('Intel signals, signed, value table', () {
      final d = db.decode(
        std(0x100, [0xF8, 0x1A, 0x7B, 0x38, 0x0F, 0x03, 0, 0]),
      )!;
      expect(d['EngineSpeed'], 1726);
      expect(d['CoolantTemp'], 83);
      expect(d['Torque'], -100);
      expect(d.signals['GearState']!.text, 'Drive');
      expect(d.signals['GearState']!.raw, 3);
      expect(d.signals['EngineSpeed']!.unit, 'rpm');
      expect(d.signals['EngineSpeed']!.toString(), 'EngineSpeed = 1726 rpm');
      expect(d.signals['GearState']!.toString(), 'GearState = 3 (Drive)');
      expect(
        d.toString(),
        startsWith('EngineData: EngineSpeed = 1726 rpm, CoolantTemp = 83 degC'),
      );
      expect(d['Missing'], isNull);
    });

    test('Motorola signals on an extended ID', () {
      final d = db.decode(
        CanFrame.extended(0x18FEF100, [0x64, 0x00, 0x80, 0xDA, 0x80, 0, 0, 0]),
      )!;
      expect(d['WheelSpeed'], 100);
      expect(d['BrakeSwitch'], 2);
      expect(d['Acceleration'], closeTo(-1.5, 1e-9));
      expect(d.signals['Acceleration']!.toString(), 'Acceleration = -1.5 m/s2');
    });

    test('multiplexed branches', () {
      final a = db.decode(std(0x300, [0x00, 0x7D, 0x00, 0, 0, 0, 0, 0x05]))!;
      expect(a.signals.keys, ['MuxSelector', 'SensorA', 'Counter']);
      expect(a['SensorA'], closeTo(12.5, 1e-9));
      expect(a.signals['MuxSelector']!.text, 'Voltage');
      final b = db.decode(std(0x300, [0x01, 0xFE, 0, 0, 0, 0, 0, 0x05]))!;
      expect(b.signals.keys, ['MuxSelector', 'SensorB', 'Counter']);
      expect(b['SensorB'], -2);
      final none = db.decode(std(0x300, [0x07, 0, 0, 0, 0, 0, 0, 0]))!;
      expect(none.signals.keys, ['MuxSelector', 'Counter']);
    });

    test('float and double signals', () {
      final f = db.decode(std(0x400, [0x00, 0x00, 0xC0, 0x3F, 0, 0, 0, 0]))!;
      expect(f['Ratio'], 1.5);
      expect(f.signals['Ratio']!.text, isNull);
      final d = db.decode(std(0x401, [0, 0, 0, 0, 0, 0, 0x02, 0xC0]))!;
      expect(d['Big'], -2.25);
    });

    test(
      'short frames decode only signals that fit; unknown, remote and error frames give null',
      () {
        final short = db.decode(std(0x100, [0xF8, 0x1A]))!;
        expect(short.signals.keys, ['EngineSpeed']);
        expect(db.decode(std(0x300, [])), isNotNull);
        expect(db.decode(std(0x300, []))!.signals, isEmpty);
        expect(db.decode(std(0x7FF, [1])), isNull);
        expect(
          db.decode(
            CanFrame.standard(0x100, [
              0,
              0,
              0,
              0,
              0,
              0,
              0,
              0,
            ]).copyWith(isExtended: true),
          ),
          isNull,
        );
        expect(db.decode(CanFrame.remote(0x100, dlc: 8)), isNull);
        expect(db.decode(CanFrame(id: 0x100, isError: true)), isNull);
      },
    );
  });

  group('encode', () {
    test('round trips the decode vectors', () {
      expect(
        db.encode('EngineData', {
          'EngineSpeed': 1726,
          'CoolantTemp': 83,
          'Torque': -100,
          'GearState': 3,
        }).data,
        [0xF8, 0x1A, 0x7B, 0x38, 0x0F, 0x03, 0, 0],
      );
      final cruise = db.encode('CruiseControl', {
        'WheelSpeed': 100,
        'BrakeSwitch': 2,
        'Acceleration': -1.5,
      });
      expect(cruise.isExtended, isTrue);
      expect(cruise.id, 0x18FEF100);
      expect(cruise.data, [0x64, 0x00, 0x80, 0xDA, 0x80, 0, 0, 0]);
      expect(db.encode('MuxMessage', {'SensorA': 12.5, 'Counter': 5}).data, [
        0x00,
        0x7D,
        0x00,
        0,
        0,
        0,
        0,
        0x05,
      ]);
      expect(
        db.encode('MuxMessage', {
          'MuxSelector': 1,
          'SensorB': -2,
          'Counter': 5,
        }).data,
        [0x01, 0xFE, 0, 0, 0, 0, 0, 0x05],
      );
      expect(db.encode('FloatMessage', {'Ratio': 1.5}).data.sublist(0, 4), [
        0x00,
        0x00,
        0xC0,
        0x3F,
      ]);
      expect(db.encode('DoubleMessage', {'Big': -2.25}).data, [
        0,
        0,
        0,
        0,
        0,
        0,
        0x02,
        0xC0,
      ]);
    });

    test('missing signals use GenSigStartValue (raw) or zero', () {
      final f = db.encode('EngineData', {'EngineSpeed': 0});
      expect(f.data[2], 120); // CoolantTemp start value 120 raw = 80 degC
      expect(db.decode(f)!['CoolantTemp'], 80);
      expect(db.encode('MuxMessage', {}).data.first, 0); // default branch 0
    });

    test('errors', () {
      expect(() => db.encode('Nope', {}), throwsArgumentError);
      expect(() => db.encode('EngineData', {'Nope': 1}), throwsArgumentError);
      expect(
        () => db.encode('EngineData', {'CoolantTemp': 300}),
        throwsRangeError,
      );
      expect(() => db.encode('EngineData', {'GearState': 8}), throwsRangeError);
      expect(
        () => db.encode('MuxMessage', {'SensorA': 1, 'SensorB': 1}),
        throwsArgumentError,
      );
      expect(
        () => db.encode('MuxMessage', {'MuxSelector': 1, 'SensorA': 1}),
        throwsArgumentError,
      );
    });

    test('CAN FD sized messages cannot be encoded', () {
      final fd = DbcDatabase.parse(
        'BO_ 1 Fd: 16 X\n SG_ S : 0|8@1+ (1,0) [0|0] "" X\n',
      );
      expect(() => fd.encode('Fd', {'S': 1}), throwsArgumentError);
      expect(fd.decode(std(1, [7]))!['S'], 7);
    });
  });

  group('signal codec', () {
    DbcSignal sig(
      int start,
      int length,
      DbcByteOrder order, {
      bool signed = false,
    }) => DbcSignal(
      name: 's',
      startBit: start,
      length: length,
      byteOrder: order,
      isSigned: signed,
      factor: 1,
      offset: 0,
      minimum: 0,
      maximum: 0,
      unit: '',
    );

    test('random round trips for both byte orders', () {
      final rnd = Random(3);
      for (var i = 0; i < 2000; i++) {
        final order = rnd.nextBool()
            ? DbcByteOrder.intel
            : DbcByteOrder.motorola;
        final length = 1 + rnd.nextInt(32);
        final start = rnd.nextInt(64);
        final s = sig(start, length, order, signed: rnd.nextBool());
        if (!SignalCodec.fits(s, 8)) continue;
        final max = s.isSigned ? (1 << (length - 1)) - 1 : (1 << length) - 1;
        final min = s.isSigned ? -(1 << (length - 1)) : 0;
        final value = min + rnd.nextInt(max - min + 1);
        final data = Uint8List(8);
        for (var b = 0; b < 8; b++) {
          data[b] = rnd.nextInt(256);
        }
        final before = Uint8List.fromList(data);
        SignalCodec.insertBits(s, data, SignalCodec.encodeRaw(s, value));
        expect(
          SignalCodec.decodeRaw(s, data),
          value,
          reason: '$s value $value',
        );
        // Bits outside the signal are untouched.
        final mine = SignalCodec.bitPositions(s).toSet();
        for (var bit = 0; bit < 64; bit++) {
          if (mine.contains(bit)) continue;
          expect(
            (data[bit >> 3] >> (bit & 7)) & 1,
            (before[bit >> 3] >> (bit & 7)) & 1,
          );
        }
      }
    });

    test('Motorola bit order and fit checks', () {
      expect(
        SignalCodec.bitPositions(sig(7, 16, DbcByteOrder.motorola)).take(10),
        [7, 6, 5, 4, 3, 2, 1, 0, 15, 14],
      );
      expect(SignalCodec.bitPositions(sig(3, 12, DbcByteOrder.motorola)), [
        3,
        2,
        1,
        0,
        15,
        14,
        13,
        12,
        11,
        10,
        9,
        8,
      ]);
      expect(SignalCodec.fits(sig(60, 8, DbcByteOrder.intel), 8), isFalse);
      expect(SignalCodec.fits(sig(56, 8, DbcByteOrder.intel), 8), isTrue);
      expect(SignalCodec.fits(sig(63, 16, DbcByteOrder.motorola), 8), isFalse);
    });

    test('64-bit unsigned values above 2^63', () {
      final s = sig(0, 64, DbcByteOrder.intel);
      final data = Uint8List.fromList(List.filled(8, 0xFF));
      expect(SignalCodec.decodeRaw(s, data), 18446744073709551615.0);
      final signed = sig(0, 64, DbcByteOrder.intel, signed: true);
      expect(SignalCodec.decodeRaw(signed, data), -1);
      final out = Uint8List(8);
      SignalCodec.insertBits(signed, out, SignalCodec.encodeRaw(signed, -1));
      expect(out, List.filled(8, 0xFF));
    });

    test('physicalToRaw', () {
      final rpm = db.messageByName('EngineData')!.signal('EngineSpeed')!;
      expect(rpm.physicalToRaw(1726), 6904);
      expect(rpm.hasRange, isTrue);
      expect(() => rpm.physicalToRaw(-1), throwsRangeError);
      final ratio = db.messageByName('FloatMessage')!.signal('Ratio')!;
      expect(ratio.hasRange, isFalse);
      expect(() => ratio.physicalToRaw(1), throwsStateError);
      expect(
        () => SignalCodec.checkRawRange(256, 8, isSigned: false, name: 'x'),
        throwsRangeError,
      );
      expect(
        () => SignalCodec.checkRawRange(-129, 8, isSigned: true, name: 'x'),
        throwsRangeError,
      );
      SignalCodec.checkRawRange(-128, 8, isSigned: true, name: 'x');
    });
  });

  group('lenient parsing', () {
    test(
      'unknown statements, dangling references and comments become warnings',
      () {
        final d = DbcDatabase.parse('''
// comment line
VERSION ""
FOO_ something here ;
BO_ 1 A: 1 X
 SG_ S : 4|8@1+ (1,0) [0|0] "" X
 SG_ Ext m2M : 0|1@1+ (1,0) [0|0] "" X
 SG_ Mux M : 1|1@1+ (1,0) [0|0] "" X
CM_ BO_ 99 "missing";
CM_ SG_ 1 Nope "missing";
CM_ EV_ Env "env comment";
BA_ "Attr" BO_ 99 1;
BA_ "Attr" SG_ 1 Nope -1.5;
BA_ "Attr" EV_ Env 1;
BA_ "Neg" -3;
VAL_ 1 Nope 0 "x" ;
VAL_ EnvVar 0 "a" 1 "b" ;
SIG_VALTYPE_ 1 Nope : 1;
SG_MUL_VAL_ 1 S Mux 0-0;
EV_ Env: 0 [0|0] "" 0 1 DUMMY_NODE_VECTOR0 Vector__XXX;
''');
        expect(d.version, '');
        expect(d.attributes, {'Neg': '-3'});
        expect(
          d.warnings.join('\n'),
          allOf([
            contains('unknown statement "FOO_"'),
            contains('extended multiplexing "m2M"'),
            contains('unknown message 99'),
            contains('unknown signal 1 Nope'),
            contains('SG_MUL_VAL_'),
            contains('A.S does not fit in 1 bytes'),
          ]),
        );
        expect(
          d.messages.single.signal('Ext')!.multiplexing,
          const DbcMultiplexed(2),
        );
      },
    );

    test('signed numbers written with spaces and missing transmitter', () {
      final d = DbcDatabase.parse(
        'BO_ 5 M: 2\n SG_ T : 0|8@1- (1,- 40) [-128|127] "C"\n',
      );
      expect(d.messages.single.transmitter, 'Vector__XXX');
      expect(d.messages.single.signal('T')!.offset, -40);
    });
  });

  group('parse errors report the line', () {
    final cases = <String, (String, int)>{
      'SG_ outside': (' SG_ S : 0|8@1+ (1,0) [0|0] "" X\n', 1),
      'bad id': ('BO_ abc M: 8 X\n', 1),
      'standard id too big': ('\nBO_ 2048 M: 8 X\n', 2),
      'length too big': ('BO_ 1 M: 65 X\n', 1),
      'missing pipe': ('BO_ 1 M: 8 X\n SG_ S : 0 8@1+ (1,0) [0|0] "" X\n', 2),
      'bad byte order': ('BO_ 1 M: 8 X\n SG_ S : 0|8@2+ (1,0) [0|0] "" X\n', 2),
      'missing sign': ('BO_ 1 M: 8 X\n SG_ S : 0|8@1 (1,0) [0|0] "" X\n', 2),
      'zero length': ('BO_ 1 M: 8 X\n SG_ S : 0|0@1+ (1,0) [0|0] "" X\n', 2),
      'zero factor': ('BO_ 1 M: 8 X\n SG_ S : 0|8@1+ (0,0) [0|0] "" X\n', 2),
      'bad mux': ('BO_ 1 M: 8 X\n SG_ S x1 : 0|8@1+ (1,0) [0|0] "" X\n', 2),
      'mux without multiplexor': (
        'BO_ 1 M: 8 X\n SG_ S m1 : 0|8@1+ (1,0) [0|0] "" X\n',
        2,
      ),
      'two multiplexors': (
        'BO_ 1 M: 8 X\n SG_ A M : 0|8@1+ (1,0) [0|0] "" X\n SG_ B M : 8|8@1+ (1,0) [0|0] "" X\n',
        1,
      ),
      'duplicate signal': (
        'BO_ 1 M: 8 X\n SG_ A : 0|8@1+ (1,0) [0|0] "" X\n SG_ A : 8|8@1+ (1,0) [0|0] "" X\n',
        3,
      ),
      'duplicate id': ('BO_ 1 A: 8 X\nBO_ 1 B: 8 X\n', 2),
      'unterminated string': ('VERSION "abc\n\n', 1),
      'unexpected character': ('BU_: A\n#\n', 2),
      'not a keyword': ('"text"\n', 1),
      'unknown comment target': ('CM_ XX_ 1 "a";\n', 1),
      'missing semicolon in BA_DEF_': ('BA_DEF_ "x" INT 0 1\n', 2),
      'bad attribute value': ('BA_ "x" ;\n', 1),
      'bad attribute number': ('BA_ "x" - ;\n', 1),
      'float type length': (
        'BO_ 1 M: 8 X\n SG_ S : 0|8@1+ (1,0) [0|0] "" X\nSIG_VALTYPE_ 1 S : 1;\n',
        3,
      ),
      'double type length': (
        'BO_ 1 M: 8 X\n SG_ S : 0|8@1+ (1,0) [0|0] "" X\nSIG_VALTYPE_ 1 S : 2;\n',
        3,
      ),
      'value type': (
        'BO_ 1 M: 8 X\n SG_ S : 0|8@1+ (1,0) [0|0] "" X\nSIG_VALTYPE_ 1 S : 5;\n',
        3,
      ),
      'non-integer value table key': ('VAL_TABLE_ T 1.5 "x" ;\n', 1),
      'missing semicolon in VAL_': ('VAL_TABLE_ T 1 "x"\n', 2),
      'integer expected': ('BO_ 1.5 M: 8 X\n', 1),
    };
    for (final MapEntry(key: name, value: (text, line)) in cases.entries) {
      test(name, () {
        expect(
          () => DbcDatabase.parse(text),
          throwsA(
            isA<DbcParseException>()
                .having((e) => e.line, 'line', line)
                .having((e) => e.message, 'message', startsWith('Line $line')),
          ),
        );
      });
    }

    test('value type 0 resets to integer', () {
      final d = DbcDatabase.parse(
        'BO_ 1 M: 8 X\n SG_ S : 0|8@1+ (1,0) [0|0] "" X\nSIG_VALTYPE_ 1 S 0;\n',
      );
      expect(d.messages.single.signal('S')!.valueType, DbcValueType.integer);
      expect(DbcNode(name: 'n').toString(), 'DbcNode(n)');
      expect(
        const DbcMultiplexor().hashCode,
        isNot(const DbcNotMultiplexed().hashCode),
      );
      expect(
        const DbcMultiplexed(1).hashCode,
        const DbcMultiplexed(1).hashCode,
      );
    });
  });
}
