import 'dart:async';
import 'dart:math';

import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:flutter/services.dart';

/// A virtual vehicle for demo mode: an OBD/UDS ECU simulator plus periodic traffic
/// described by `assets/demo.dbc`, on an in-memory network. No hardware involved.
class SimulatedVehicle {
  SimulatedVehicle._(this.network, this.dbc, this.bitrate);

  /// Starts the vehicle at [bitrate] (500 kbit/s by default).
  static Future<SimulatedVehicle> start({
    CanBitrate bitrate = CanBitrate.k500,
  }) async {
    final dbc = DbcDatabase.parse(
      await rootBundle.loadString('assets/demo.dbc'),
    );
    final vehicle = SimulatedVehicle._(VirtualCanNetwork(), dbc, bitrate);
    vehicle._start();
    return vehicle;
  }

  final VirtualCanNetwork network;
  final DbcDatabase dbc;
  final CanBitrate bitrate;
  late final VirtualCanBus _vehicleBus;
  late final ObdEcuSimulator _ecu;
  final List<Timer> _timers = [];
  final Stopwatch _clock = Stopwatch();
  double _odometer = 12345.6;

  /// Opens a bus for the app, like plugging an adapter into the vehicle.
  VirtualCanBus openBus(CanConfig config) =>
      network.createBus(name: 'app', config: config);

  void _start() {
    _clock.start();
    final config = CanConfig(bitrate: bitrate);
    _vehicleBus = network.createBus(name: 'vehicle', config: config);
    _ecu = ObdEcuSimulator(
      network.createBus(name: 'ecm', config: config),
      vin: 'WDEMO000000000001',
    )..start();
    // A second ECU so multi-ECU grouping is visible.
    ObdEcuSimulator(
      network.createBus(name: 'tcm', config: config),
      ecuIndex: 1,
      vin: 'WDEMO0TCM00000002',
      ecuName: 'TCM-TransmissionCtl',
      pids: const {
        0x05: [0x78],
        0x0D: [0x2A],
      },
      storedDtcs: const [Dtc(0x0700)],
      pendingDtcs: const [],
    ).start();
    _every(20, _engine);
    _every(50, _speed);
    _every(100, _body);
    _every(100, _cruise);
  }

  void _every(int ms, void Function(double t) send) {
    _timers.add(
      Timer.periodic(
        Duration(milliseconds: ms),
        (_) => send(_clock.elapsedMilliseconds / 1000),
      ),
    );
  }

  double _rpm(double t) => 1800 + 900 * sin(t / 3) + 150 * sin(t * 1.7);
  double _kmh(double t) => (60 + 40 * sin(t / 6)).clamp(0, 250).toDouble();

  void _engine(double t) {
    final rpm = _rpm(t);
    final coolant = min(90.0, 40 + t);
    _ecu.pids[0x0C] = _u16((rpm * 4).round());
    _ecu.pids[0x05] = [(coolant + 40).round()];
    _send('EngineData', {
      'EngineSpeed': rpm,
      'CoolantTemp': coolant,
      'Throttle': (20 + 15 * sin(t / 2)).clamp(0, 100),
      'GearState': 3,
    });
  }

  void _speed(double t) {
    final kmh = _kmh(t);
    _odometer += kmh / 3600 * 0.05;
    _ecu.pids[0x0D] = [kmh.round()];
    _send('VehicleSpeed', {'Speed': kmh, 'Odometer': _odometer});
  }

  void _body(double t) => _send('BodyStatus', {
    'DoorFL': (t % 20) < 2 ? 1 : 0,
    'DoorFR': 0,
    'Headlights': (t ~/ 10) % 4,
    'BatteryVoltage': 14.1 + 0.2 * sin(t),
  });

  void _cruise(double t) => _send('CruiseControl', {
    'WheelSpeed': _kmh(t),
    'BrakeSwitch': sin(t / 6) < -0.8 ? 1 : 0,
  });

  void _send(String message, Map<String, num> values) {
    if (_vehicleBus.isClosed) return;
    final CanFrame frame;
    try {
      frame = dbc.encode(message, values);
    } on Object {
      return;
    }
    _vehicleBus.send(frame).catchError((Object _) {});
  }

  static List<int> _u16(int v) => [(v >> 8) & 0xFF, v & 0xFF];

  Future<void> stop() async {
    for (final t in _timers) {
      t.cancel();
    }
    await network.close();
  }
}
