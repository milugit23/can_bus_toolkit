/// Core CAN bus types: frames, the `CanBus` interface, virtual buses,
/// statistics, candump logging and log replay.
///
/// This library has no Flutter or platform dependencies and works with any
/// `CanBus` implementation.
///
/// ```dart
/// import 'package:can_bus_toolkit/core.dart';
///
/// final bus = VirtualCanBus();
/// bus.frames.listen(print);
/// await bus.send(CanFrame.standard(0x123, [0xDE, 0xAD]));
/// ```
library;

export 'src/core/bus_load.dart' show CanBusLoad;
export 'src/core/can_bitrate.dart' show CanBitrate;
export 'src/core/can_bus.dart' show CanBus, PeriodicTask;
export 'src/core/can_bus_state.dart'
    show CanBusState, CanBusStatus, CanErrorCounters;
export 'src/core/can_config.dart' show CanConfig;
export 'src/core/can_filter.dart' show CanFilter;
export 'src/core/can_frame.dart' show CanDirection, CanFrame;
export 'src/core/can_id.dart' show CanId;
export 'src/core/can_statistics.dart' show CanBusStatistics;
export 'src/core/candump.dart'
    show
        CandumpFormatException,
        CandumpLogReader,
        CandumpLogWriter,
        CandumpRecord;
export 'src/core/exceptions.dart'
    show
        CanBusClosedException,
        CanConfigException,
        CanDeviceDisconnectedException,
        CanException,
        CanPermissionDeniedException,
        CanTimeoutException;
export 'src/core/hex.dart' show CanHex;
export 'src/core/log_replayer.dart' show CanLogReplayer;
export 'src/core/virtual_can_bus.dart' show VirtualCanBus, VirtualCanNetwork;
