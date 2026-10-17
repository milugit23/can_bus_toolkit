/// ISO-TP (ISO 15765-2), OBD-II (SAE J1979) and UDS (ISO 14229) clients that run on
/// top of any `CanBus`, plus a simulated ECU for tests and demos.
///
/// Reading is always allowed. Services that change vehicle or ECU state (OBD mode
/// 04, UDS session control, write DID, clear DTCs, security access) need an explicit
/// `allowWrites: true`.
///
/// ```dart
/// import 'package:can_bus_toolkit/obd.dart';
///
/// final obd = ObdClient(bus);
/// print((await obd.readPid(0x0C)).first); // Engine speed: 1726 rpm
/// print((await obd.readVin()).first);
/// ```
library;

export 'src/obd/exceptions.dart'
    show
        CanWriteNotAllowedException,
        IsoTpException,
        ObdException,
        UdsNegativeResponseException,
        udsNrcName;
export 'src/obd/isotp/isotp_channel.dart' show IsoTpChannel;
export 'src/obd/isotp/isotp_options.dart' show IsoTpOptions, IsoTpPadding;
export 'src/obd/obd/obd_addressing.dart' show ObdAddressing;
export 'src/obd/obd/obd_client.dart' show ObdClient, ObdDetection;
export 'src/obd/obd/obd_dtc.dart' show Dtc, DtcSystem;
export 'src/obd/obd/obd_pids.dart' show ObdPidDefinition, ObdPids;
export 'src/obd/obd/obd_responses.dart'
    show ObdEcuResponses, ObdPidSample, ObdPidValue;
export 'src/obd/simulator/obd_ecu_simulator.dart'
    show ObdEcuSimulator, SimulatorKeyFunction;
export 'src/obd/uds/uds_client.dart' show UdsClient;
export 'src/obd/uds/uds_types.dart'
    show SeedKeyFunction, UdsDtc, UdsDtcCount, UdsSession;
