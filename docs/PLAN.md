# can_bus_toolkit - Implementation plan

Status: draft for review (phase 2). No implementation code yet.
Reference: `_reference/native-debugger` at commit `c4e400c` (2026-04-24).

Contents
1. Reference findings
2. File layout
3. Public Dart API (core, usb, obd, dbc)
4. Pigeon API
5. Kotlin classes
6. Mapping: reference -> new code
7. Default USB device table
8. GPL provenance flags
9. Risks and handling
10. Open questions (need answers before phases 4-5)

---

## 1. Reference findings

The reference app is ~1.9k lines of Kotlin. Protocol logic lives in three files:

| File | Content |
|---|---|
| `hardware/PeakCanConnectionManager.kt` | PCAN-USB: open, init sequence, TX encode, RX decode, permission, detach |
| `hardware/UsbConnectionManager.kt` | SLCAN transport via usb-serial-for-android (115200 8N1), line reader |
| `hardware/CanFrameBuilder.kt` | SLCAN command strings: `S0`-`S8`, `O`, `C`, `t`, `T` |

Everything else is UI (Activities, RecyclerView adapters), a LiveData ViewModel and a
SharedPreferences command store. None of that is ported into the plugin.

What the reference actually implements, versus what this package requires:

| Feature | In reference | Notes |
|---|---|---|
| PCAN-USB bitrate (BTR0/BTR1 table, 9 rates) | yes | All entries 16 tq, SJW 1, sample point 75 % (16 MHz SJA1000 clock). Verified arithmetically. |
| PCAN-USB init: bitrate, ext VCC off, ERR_FR 0x06, bus on | yes | 10 ms sleeps after bitrate and bus-on |
| PCAN-USB TX (11/29-bit data frames) | yes | No RTR TX |
| PCAN-USB RX data frames, multi-record packets | yes | See bugs below |
| PCAN-USB status records (bus error, bus load, ts sync, bus event) | logged only | Keyed on the DLC nibble; see section 10 Q1 |
| PCAN-USB bus state / error counters | no | Not decoded into a state |
| PCAN-USB hardware timestamps | no | Timestamp bytes are skipped |
| PCAN-USB listen-only | no | |
| SLCAN `S0-S8`, `O`, `C`, `t`, `T` | yes | TX only |
| SLCAN RX parsing (`t/T/r/R` lines into frames) | no | RX lines are shown as raw text |
| SLCAN `L`, `r`, `R`, `F`, ack/bell handling | no | |
| gs_usb | no | |
| Periodic send | yes (UI) | Main-thread `Handler`, 1 s granularity |
| Device detection | partial | PCAN by VID/PID; SLCAN via usb-serial-for-android default prober |

Reference bugs and weaknesses (not to be ported):
- **RTR desync (PCAN RX):** `ptr += dlc` also runs for RTR records, which carry no data
  bytes. An RTR frame with DLC > 0 shifts every following record in the same packet.
- **Detach handling:** any `ACTION_USB_DEVICE_DETACHED` broadcast disconnects the bus,
  even if a different USB device was unplugged.
- **Permission denial:** the denied path is silent; the UI stays in "connecting".
- **Permission PendingIntent:** implicit intent + `FLAG_IMMUTABLE`. On API 31+ the system
  must fill `EXTRA_PERMISSION_GRANTED`/`EXTRA_DEVICE`, which needs `FLAG_MUTABLE`, and
  mutable PendingIntents must wrap an explicit intent from API 34. New code uses an
  explicit intent (`setPackage`) with `FLAG_MUTABLE` on 31+, and re-checks
  `UsbManager.hasPermission()` instead of trusting the extra.
- **Main-thread USB I/O:** periodic sends run `bulkTransfer` (1000 ms timeout) on the main
  looper. ANR risk.
- **RX loop spin:** the PCAN RX loop catches every exception and continues, which can spin
  on a persistent error.
- **No TX/command serialisation:** `txCounter` and the endpoints are used from several
  threads without a lock.
- **device_filter.xml** is `<usb-device />`, which matches every USB device.

## 2. File layout

```
lib/
  can_bus_toolkit.dart          exports core, usb, obd, dbc
  core.dart  usb.dart  obd.dart  dbc.dart
  src/core/
    can_id.dart                 CanId value type (id + isExtended)
    can_frame.dart              CanFrame, CanDirection
    can_bitrate.dart            CanBitrate
    can_config.dart             CanConfig
    can_bus_state.dart          CanBusState, CanBusStatus, CanErrorCounters
    can_filter.dart             CanFilter
    can_statistics.dart         CanBusStatistics
    can_bus.dart                CanBus, PeriodicTask
    exceptions.dart             CanException hierarchy
    bus_load.dart               frame bit-length + bus-load estimator (shared formula)
    statistics_calculator.dart  Dart-side statistics for VirtualCanBus
    virtual_can_bus.dart        VirtualCanNetwork, VirtualCanBus
    candump.dart                CandumpLogWriter, CandumpLogReader, CandumpRecord
    log_replayer.dart           CanLogReplayer
    hex.dart                    hex helpers
  src/usb/
    can_usb.dart                CanUsb (static entry point)
    usb_can_device.dart         UsbCanDevice, UsbDeviceEvent, CanAdapterType
    adapter_capabilities.dart   CanAdapterCapabilities
    usb_can_bus.dart            UsbCanBus implements CanBus
    background_logging.dart     BackgroundLoggingStatus
    usb_platform.dart           internal seam (abstract); tests inject a fake
    pigeon_usb_platform.dart    UsbPlatform backed by generated Pigeon code
    frame_batch_codec.dart      decodes packed RX batches (layout in section 4)
    generated/can_bus_toolkit_api.g.dart   (Pigeon output, not exported)
  src/obd/
    exceptions.dart             IsoTpException, UdsNegativeResponseException,
                                CanWriteNotAllowedException, ObdException
    isotp/isotp_options.dart    IsoTpOptions, IsoTpPadding
    isotp/isotp_frame.dart      PCI encode/decode (SF/FF/CF/FC)
    isotp/isotp_channel.dart    IsoTpChannel (segmentation, flow control, timers)
    obd/obd_addressing.dart     ObdAddressing
    obd/obd_client.dart         ObdClient
    obd/obd_pids.dart           PID table + decoders
    obd/obd_dtc.dart            Dtc, DtcSystem
    obd/obd_auto_detect.dart    ObdDetection + detection procedure
    obd/obd_responses.dart      ObdEcuResponses<T>, ObdPidValue, ObdPidSample
    uds/uds_client.dart         UdsClient
    uds/uds_types.dart          UdsSession, UdsDtc, UdsDtcStatus, SeedKeyFunction
    uds/uds_nrc.dart            NRC names
  src/dbc/
    dbc_lexer.dart              tokenizer with line numbers
    dbc_parser.dart             statements -> model
    dbc_database.dart           DbcDatabase (lookup, decode, encode)
    dbc_message.dart  dbc_signal.dart  dbc_node.dart  dbc_value_table.dart
    signal_codec.dart           Intel/Motorola bit extraction and insertion
    decoded_message.dart        DecodedMessage, DecodedSignal
    dbc_exception.dart          DbcParseException
android/src/main/
  AndroidManifest.xml           uses-feature usb.host (required=false); see Q4
  kotlin/com/ahmadhussain/can_bus_toolkit/
    CanBusToolkitPlugin.kt
    api/        UsbHostApiImpl.kt, EventStreams.kt, Mappers.kt
    generated/  CanBusToolkitApi.g.kt (Pigeon output)
    model/      NativeFrame.kt, NativeConfig.kt, AdapterType.kt, Capabilities.kt, BusState.kt
    usb/        UsbDeviceManager.kt, DeviceTable.kt, PermissionRequester.kt,
                UsbIo.kt, AndroidUsbIo.kt, CdcAcmPort.kt
    adapter/    CanAdapter.kt, AdapterEvent.kt, AdapterFactory.kt
    adapter/pcan/  PcanUsbCodec.kt, PcanUsbAdapter.kt
    adapter/slcan/ SlcanCodec.kt, SlcanAdapter.kt
    adapter/gsusb/ GsUsbCodec.kt, GsUsbAdapter.kt, BitTimingCalculator.kt
    pipeline/   CanBusSession.kt, BusRegistry.kt, FrameBatcher.kt, PeriodicSender.kt,
                FilterSet.kt, StatisticsCollector.kt, BusLoadEstimator.kt,
                ReconnectController.kt
    logging/    CandumpFileWriter.kt, BackgroundLoggingService.kt, LoggingNotification.kt
android/src/test/kotlin/com/ahmadhussain/can_bus_toolkit/
    adapter/pcan/PcanUsbCodecTest.kt, adapter/pcan/PcanUsbAdapterTest.kt
    adapter/slcan/SlcanCodecTest.kt, adapter/slcan/SlcanAdapterTest.kt
    adapter/gsusb/GsUsbCodecTest.kt, adapter/gsusb/BitTimingCalculatorTest.kt
    usb/CdcAcmPortTest.kt, usb/DeviceTableTest.kt
    pipeline/FrameBatcherTest.kt, PeriodicSenderTest.kt, FilterSetTest.kt,
             StatisticsCollectorTest.kt, BusLoadEstimatorTest.kt, ReconnectControllerTest.kt
    logging/CandumpFileWriterTest.kt
    fakes/FakeUsbIo.kt
pigeons/can_bus_toolkit_api.dart
test/core/  test/usb/  test/obd/ (incl. simulated_ecu.dart helper)  test/dbc/ (fixtures/)
test/fixtures/candump_sample.log   shared by Dart and Kotlin candump tests
example/lib/  main.dart, app/, screens/{devices,connect,monitor,send,stats,logs,obd,dbc}/,
              demo/simulated_vehicle.dart
docs/PLAN.md  docs/RELEASE.md
```

Package dependencies: `flutter` and `meta` only. Dev: `flutter_test`, `flutter_lints`,
`pigeon` (29.x; needs Dart 3.11 for development only, consumers are unaffected).
Kotlin: `kotlinx-coroutines-android` (Maven Central). Tests: `kotlin-test`,
`kotlinx-coroutines-test`, MockK only where a fake is impractical.

## 3. Public Dart API

Signatures below are the contract. Dartdoc with a short example is written for every
member during implementation.

### 3.1 core (`package:can_bus_toolkit/core.dart`)

```dart
/// Arbitration ID plus format. Used as map key where 11- and 29-bit IDs could collide.
@immutable
final class CanId {
  const CanId(this.value, {this.isExtended = false}); // asserts range
  factory CanId.standard(int value);
  factory CanId.extended(int value);
  final int value;
  final bool isExtended;
  static const int maxStandard = 0x7FF;
  static const int maxExtended = 0x1FFFFFFF;
  String get hex;            // "123" or "18DAF110"
  // ==, hashCode, toString
}

enum CanDirection { rx, tx }

@immutable
final class CanFrame {
  /// Throws CanConfigException on ID out of range, data > 8 bytes or RTR with data,
  /// so callers handle one exception type for all frame validation.
  CanFrame({
    required int id,
    List<int> data = const [],
    bool isExtended = false,
    bool isRtr = false,
    bool isError = false,
    int? dlc,                         // only for RTR; defaults to data.length
    Duration timestamp = Duration.zero,
    CanDirection direction = CanDirection.tx,
  });
  factory CanFrame.standard(int id, List<int> data);
  factory CanFrame.extended(int id, List<int> data);
  factory CanFrame.remote(int id, {int dlc = 0, bool isExtended = false});
  /// Parses "123#DEADBEEF", "18DAF110#0201", "123#R", "123#R4" (cansend syntax).
  factory CanFrame.parse(String text);

  final int id;
  final Uint8List data;               // unmodifiable view
  final int dlc;
  final bool isExtended, isRtr, isError;
  final Duration timestamp;           // since bus open
  final CanDirection direction;

  CanId get canId;
  String get idHex;                   // 3 or 8 digits
  String get dataHex;                 // "DE AD BE EF"
  String toCandumpString();           // "123#DEADBEEF"
  CanFrame copyWith({...});
  // == compares id, format, flags, data (not timestamp/direction); hashCode
  // toString(): candump style "123   [4]  DE AD BE EF" / "123   [0]  remote request"
}

enum CanBitrate {
  k10, k20, k50, k100, k125, k250, k500, k800, m1;
  int get bitsPerSecond;
  static CanBitrate fromBitsPerSecond(int bps); // throws CanConfigException
}

@immutable
final class CanConfig {
  const CanConfig({this.bitrate = CanBitrate.k500, this.listenOnly = false, this.loopback = false});
  final CanBitrate bitrate;
  final bool listenOnly;
  final bool loopback;                // rejected with CanConfigException if adapter lacks it
  CanConfig copyWith({...});
}

enum CanBusState { connecting, active, errorWarning, errorPassive, busOff, disconnected }

@immutable
final class CanErrorCounters { const CanErrorCounters({required this.tx, required this.rx}); final int tx, rx; }

@immutable
final class CanBusStatus {
  const CanBusStatus(this.state, {this.errorCounters, this.reason});
  final CanBusState state;
  final CanErrorCounters? errorCounters;   // null when the adapter cannot report them
  final String? reason;                    // e.g. "device detached"
}

@immutable
final class CanFilter {
  const CanFilter({required this.id, required this.mask, this.isExtended = false});
  const CanFilter.exact(int id, {bool isExtended = false});
  final int id, mask;
  final bool isExtended;
  bool matches(CanFrame frame);            // (frame.id & mask) == (id & mask) && format equal
}

@immutable
final class CanBusStatistics {
  final Duration interval;                 // measurement window, normally 1 s
  final double framesPerSecond;
  final Map<CanId, double> perIdRate;      // frames/s per ID
  final double busLoadPercent;             // 0-100
  final int rxFrames, txFrames, errorFrames;   // totals since open
  final int droppedFrames;                 // native batch overflow, 0 for virtual buses
}

abstract interface class CanBus {
  /// Broadcast. RX frames (direction rx) and successfully sent frames (direction tx),
  /// after filters. Errors are reported as CanFrame.isError plus state changes.
  Stream<CanFrame> get frames;
  Stream<CanBusStatus> get state;
  CanBusStatus get currentState;
  Stream<CanBusStatistics> get statistics;
  CanConfig get config;
  bool get isClosed;
  Future<void> send(CanFrame frame);        // throws CanConfigException in listen-only
  Future<PeriodicTask> sendPeriodic(CanFrame frame, Duration period); // period >= 1 ms
  Future<void> setFilters(List<CanFilter> filters); // empty = accept all; OR semantics
  Future<void> close();                      // idempotent; cancels periodic tasks
}

abstract interface class PeriodicTask {
  CanFrame get frame;
  Duration get period;
  bool get isActive;
  Future<void> cancel();                     // idempotent
}

class CanException implements Exception { CanException(this.message, {this.cause}); final String message; final Object? cause; }
class CanPermissionDeniedException extends CanException {...}
class CanDeviceDisconnectedException extends CanException {...}
class CanTimeoutException extends CanException {...}
class CanConfigException extends CanException {...}
class CanBusClosedException extends CanException {...}   // added: send on closed bus

final class VirtualCanNetwork {
  VirtualCanNetwork();
  VirtualCanBus createBus({String name = 'vcan0', CanConfig config = const CanConfig()});
  List<VirtualCanBus> get buses;
  Future<void> close();
}

final class VirtualCanBus implements CanBus {
  /// Standalone bus (own private network).
  factory VirtualCanBus({String name = 'vcan0', CanConfig config = const CanConfig()});
  String get name;
  /// Delivers [frame] as RX on this bus only (simulates traffic without a peer).
  void inject(CanFrame frame);
  /// Forces a state, e.g. busOff, to test error handling.
  void setState(CanBusStatus status);
  // CanBus members. A frame sent on one bus is delivered as rx to all other open buses
  // on the network and as tx on the sender. Listen-only buses receive but cannot send.
}

@immutable
final class CandumpRecord { final DateTime timestamp; final String interface; final CanFrame frame; }

final class CandumpLogWriter {
  /// [startTime] maps CanFrame.timestamp (since bus open) to wall-clock time.
  CandumpLogWriter(StringSink sink, {String interface = 'can0', DateTime? startTime});
  void write(CanFrame frame);          // "(1436509052.249713) can0 123#DEADBEEF"
  void writeAll(Iterable<CanFrame> frames);
}

abstract final class CandumpLogReader {
  static CandumpRecord? parseLine(String line, {int? lineNumber}); // null for blank/comment
  static List<CandumpRecord> parse(String content);                 // FormatException w/ line
  static Stream<CandumpRecord> read(Stream<String> lines);
}
// Format notes: CAN FD lines ("##") are skipped, not errors. Direction is not part of
// candump -L and is not preserved; records read back have direction rx.

final class CanLogReplayer {
  CanLogReplayer({
    required CanBus bus,
    required List<CandumpRecord> records,
    double speed = 1.0,                // 1.0 original timing, 2.0 twice as fast
    bool asFastAsPossible = false,
    bool loop = false,
    bool Function(CandumpRecord record)? filter,
  });
  Stream<double> get progress;         // 0.0-1.0
  bool get isRunning;
  Future<void> start();                // completes when finished or stopped
  void pause();  void resume();  Future<void> stop();
}
```

Bus load formula (shared by Dart `bus_load.dart` and Kotlin `BusLoadEstimator`):
- Bits per frame without stuffing: standard `47 + 8n`, extended `67 + 8n`, RTR uses n = 0.
  (SOF, arbitration, control, data, CRC, delimiters, ACK, EOF 7, IFS 3.)
- Stuff bits: worst case `floor((stuffable - 1) / 4)` where stuffable is `34 + 8n`
  (standard) or `54 + 8n` (extended). Worst case is used so the estimate is
  deterministic and conservative; documented as an estimate.
- Load % = sum(bits in window) / (bitrate * window seconds) * 100, clamped to 100.
- Both implementations are tested against the same vectors.

### 3.2 usb (`package:can_bus_toolkit/usb.dart`)

```dart
enum CanAdapterType { pcanUsb, slcan, gsUsb }

@immutable
final class CanAdapterCapabilities {
  final bool listenOnly, loopback, errorCounters, hardwareTimestamps, busState;
  final Set<CanBitrate> bitrates;
  final bool isExperimental;
  static CanAdapterCapabilities forType(CanAdapterType type);
}

@immutable
final class UsbCanDevice {
  final String deviceName;          // Android device path, stable while attached
  final int vendorId, productId;
  final String? manufacturerName, productName, serialNumber; // serial needs permission
  final CanAdapterType adapterType;
  final String displayName;         // "PEAK PCAN-USB", or registered name
  final bool hasPermission;         // snapshot at listing time
  CanAdapterCapabilities get capabilities;
}

enum UsbDeviceEventType { attached, detached, permissionGranted, permissionDenied }
@immutable final class UsbDeviceEvent { final UsbDeviceEventType type; final UsbCanDevice device; }

abstract final class CanUsb {
  static Future<List<UsbCanDevice>> listDevices();
  static Stream<UsbDeviceEvent> get deviceEvents;          // broadcast
  /// Shows the system dialog if needed. Returns true if granted.
  static Future<bool> requestPermission(UsbCanDevice device);
  static Future<bool> hasPermission(UsbCanDevice device);
  /// Throws CanPermissionDeniedException, CanDeviceDisconnectedException,
  /// CanConfigException (unsupported bitrate/mode), CanException (already open).
  static Future<UsbCanBus> open(UsbCanDevice device,
      {CanConfig config = const CanConfig(), bool autoReconnect = false});
  /// Register a clone adapter that speaks SLCAN over CDC-ACM.
  static Future<void> registerSlcanDevice({required int vendorId, required int productId, required String name});
  /// General form (also used for gs_usb clones). registerSlcanDevice delegates to this.
  static Future<void> registerDevice({required int vendorId, required int productId,
      required CanAdapterType type, required String name});
  /// Keeps the bus open in a foreground service (type connectedDevice) and writes a
  /// candump log. Reuses an already open bus for [device]. Returns the log file path.
  static Future<String> startBackgroundLogging(UsbCanDevice device, {
      CanConfig config = const CanConfig(listenOnly: true),
      List<CanFilter> filters = const [],
      String? fileName,                       // default can_yyyyMMdd_HHmmss.log
      String notificationTitle = 'CAN logging',
  });
  /// Returns the finished log path, or null if logging was not running.
  static Future<String?> stopBackgroundLogging();
  static Future<BackgroundLoggingStatus> backgroundLoggingStatus();
  /// Directory where background logs are written (app-specific storage).
  static Future<String> logDirectory();
}

final class UsbCanBus implements CanBus {
  UsbCanDevice get device;
  CanAdapterCapabilities get capabilities;
  bool get autoReconnect;
  // CanBus members. state emits connecting/active/... and disconnected on detach.
  // With autoReconnect the bus object survives detach: state goes disconnected ->
  // connecting -> active and periodic tasks resume. Without it the bus closes itself and
  // send() throws CanDeviceDisconnectedException.
}

@immutable
final class BackgroundLoggingStatus {
  final bool isRunning; final String? filePath; final int framesWritten; final DateTime? startedAt;
}
```

Testability: `UsbPlatform` (internal, `src/usb/usb_platform.dart`) is the only thing
`CanUsb`/`UsbCanBus` talk to. `@visibleForTesting static set platform` on an internal class
lets Dart tests inject `FakeUsbPlatform`. Generated Pigeon types never leave
`pigeon_usb_platform.dart`.

### 3.3 obd (`package:can_bus_toolkit/obd.dart`)

```dart
enum IsoTpPadding { none, padded }   // padded uses IsoTpOptions.paddingByte

@immutable
final class IsoTpOptions {
  const IsoTpOptions({
    this.padding = IsoTpPadding.padded, this.paddingByte = 0xAA,
    this.blockSize = 0, this.stMin = Duration.zero,        // what we ask the sender for
    this.nBs = const Duration(milliseconds: 1000),          // wait for FC
    this.nCr = const Duration(milliseconds: 1000),          // wait for next CF
    this.maxWaitFrames = 10,                                 // FC.WAIT limit
  });
}

final class IsoTpChannel {
  IsoTpChannel(CanBus bus, {required int txId, required int rxId,
      bool isExtended = false, IsoTpOptions options = const IsoTpOptions()});
  Future<void> send(Uint8List payload);               // 1-4095 bytes
  Stream<Uint8List> get messages;                     // reassembled payloads from rxId
  Future<Uint8List> request(Uint8List payload, {Duration timeout = const Duration(seconds: 1)});
  Future<void> close();
}

enum ObdAddressing { standard11Bit, extended29Bit }
// 11-bit: request 0x7DF, responses 0x7E8-0x7EF, FC to (rx - 8).
// 29-bit: request 0x18DB33F1, responses 0x18DAF1xx, FC to 0x18DAxxF1.

@immutable final class ObdEcuResponses<T> { final Map<int, T> byEcu; T? get first; bool get isEmpty; }
@immutable final class ObdPidValue { final int pid; final String name; final double? value; final String unit; final Uint8List raw; }
@immutable final class ObdPidSample { final int ecu; final ObdPidValue value; final DateTime time; }
enum DtcSystem { powertrain, chassis, body, network }   // P C B U
@immutable final class Dtc { final int raw; final DtcSystem system; String get code; } // "P0301"

@immutable final class ObdDetection { final CanBitrate bitrate; final ObdAddressing addressing; final CanBus bus; final Set<int> ecus; }

final class ObdClient {
  ObdClient(CanBus bus, {
    ObdAddressing addressing = ObdAddressing.standard11Bit,
    Duration responseTimeout = const Duration(milliseconds: 1000),
    Duration collectWindow = const Duration(milliseconds: 100), // extra wait for other ECUs
    IsoTpOptions isoTp = const IsoTpOptions(),
    bool allowWrites = false,
  });

  /// Tries 500k/11, 500k/29, 250k/11, 250k/29. For each bitrate it first opens the bus
  /// listen-only and watches for traffic or error frames (see Q7), then opens it normally
  /// and sends 01 00. Buses that did not match are closed. Returns null if nothing answered.
  static Future<ObdDetection?> autoDetect(
      Future<CanBus> Function(CanBitrate bitrate, {required bool listenOnly}) openBus,
      {Duration attemptTimeout = const Duration(milliseconds: 500)});

  Future<ObdEcuResponses<Set<int>>> supportedPids();          // walks 00,20,...,C0
  Future<ObdEcuResponses<ObdPidValue>> readPid(int pid);
  Stream<ObdPidSample> poll(List<int> pids, {Duration interval = const Duration(milliseconds: 500)});
  Future<ObdEcuResponses<ObdPidValue>> readFreezeFrame(int pid, {int frame = 0}); // mode 02
  Future<ObdEcuResponses<List<Dtc>>> readStoredDtcs();          // 03
  Future<ObdEcuResponses<List<Dtc>>> readPendingDtcs();         // 07
  Future<ObdEcuResponses<List<Dtc>>> readPermanentDtcs();       // 0A
  /// WARNING: clears DTCs and readiness monitors in the vehicle. Requires allowWrites.
  Future<ObdEcuResponses<bool>> clearDtcs();                    // 04
  Future<ObdEcuResponses<String>> readVin();                    // 09 02
  Future<ObdEcuResponses<List<String>>> readCalibrationIds();   // 09 04
  Future<ObdEcuResponses<String>> readEcuName();                // 09 0A
  Future<void> close();
}
// Decoded PIDs: 04 05 0B 0C 0D 0F 10 11 1F 2F 33 42 46 5C 5E with SAE J1979 formulas.
// Unknown PIDs: value null, raw bytes populated.

enum UdsSession { defaultSession(0x01), programming(0x02), extended(0x03) ... ; final int value; }
typedef SeedKeyFunction = Future<Uint8List> Function(Uint8List seed, int level);
@immutable final class UdsDtc { final int code; final int status; String get hex; } // 3-byte DTC
@immutable final class UdsDtcCount { final int statusAvailabilityMask, formatIdentifier, count; }

final class UdsClient {
  UdsClient(CanBus bus, {required int txId, required int rxId, bool isExtended = false,
      Duration p2 = const Duration(milliseconds: 1000),       // per request
      Duration p2Star = const Duration(milliseconds: 5000),   // after NRC 0x78
      IsoTpOptions isoTp = const IsoTpOptions(), bool allowWrites = false});

  /// Raw request. Throws UdsNegativeResponseException(serviceId, nrc). Handles 0x78
  /// (response pending) by extending the timeout to p2Star, repeatedly.
  Future<Uint8List> request(Uint8List payload);
  /// WARNING: changes ECU state. Requires allowWrites.
  Future<void> diagnosticSessionControl(UdsSession session, {bool keepAlive = false});
  Future<void> testerPresent({bool suppressResponse = false});
  void startTesterPresent({Duration interval = const Duration(seconds: 2)});
  void stopTesterPresent();
  Future<Uint8List> readDataByIdentifier(int did);
  /// WARNING: writes ECU memory. Requires allowWrites.
  Future<void> writeDataByIdentifier(int did, Uint8List data);
  Future<UdsDtcCount> readDtcCountByStatusMask(int statusMask);   // 19 01
  Future<List<UdsDtc>> readDtcsByStatusMask(int statusMask);       // 19 02
  /// WARNING: clears ECU fault memory. Requires allowWrites.
  Future<void> clearDiagnosticInformation({int group = 0xFFFFFF}); // 14
  /// WARNING: unlocks protected ECU functions. Requires allowWrites. No OEM algorithms included.
  Future<void> securityAccess({required int level, required SeedKeyFunction computeKey}); // 27
  Future<void> close();                                           // stops keep-alive
}

class IsoTpException extends CanException {...}          // protocol violation, overflow
class ObdException extends CanException {...}
class UdsNegativeResponseException extends CanException { final int serviceId, nrc; String get nrcName; }
class CanWriteNotAllowedException extends CanException {...}
```

### 3.4 dbc (`package:can_bus_toolkit/dbc.dart`)

```dart
enum DbcByteOrder { intel, motorola }         // DBC "1" = Intel (little), "0" = Motorola (big)

sealed class DbcMultiplexing { }               // none / multiplexor (M) / multiplexed(mN)
final class DbcNotMultiplexed extends DbcMultiplexing {}
final class DbcMultiplexor extends DbcMultiplexing {}
final class DbcMultiplexed extends DbcMultiplexing { final int value; }

@immutable final class DbcSignal {
  final String name; final int startBit, length; final DbcByteOrder byteOrder;
  final bool isSigned; final double factor, offset, minimum, maximum; final String unit;
  final List<String> receivers; final DbcMultiplexing multiplexing;
  final Map<int, String> valueTable; final String? comment; final Map<String, String> attributes;
  double rawToPhysical(int raw); int physicalToRaw(num physical); // throws RangeError
}
@immutable final class DbcMessage {
  final CanId id; final String name; final int length; final String transmitter;
  final List<DbcSignal> signals; final String? comment; final Map<String, String> attributes;
  DbcSignal? signal(String name);
}
@immutable final class DbcNode { final String name; final String? comment; }

final class DbcDatabase {
  static DbcDatabase parse(String content);       // throws DbcParseException(line, column)
  final String? version;
  final List<DbcNode> nodes;
  final List<DbcMessage> messages;
  final Map<String, Map<int, String>> valueTables;  // VAL_TABLE_
  final Map<String, String> attributes;              // BA_ global, raw text
  DbcMessage? messageById(CanId id);
  DbcMessage? messageByName(String name);
  /// Null when the frame ID is not in the database.
  DecodedMessage? decode(CanFrame frame);
  /// Unlisted signals use GenSigStartValue if present, else raw 0. Throws ArgumentError
  /// for unknown names/out-of-range values.
  CanFrame encode(String messageName, Map<String, num> values);
}

@immutable final class DecodedSignal {
  final DbcSignal signal; final int raw; final double value; final String unit; final String? text;
}
@immutable final class DecodedMessage {
  final DbcMessage message; final CanFrame frame;
  final Map<String, DecodedSignal> signals;     // only active mux branch included
}
class DbcParseException extends FormatException { final int line; final int column; }
```
Parsed: `VERSION`, `BU_`, `BO_`, `SG_` (incl. `M`/`mN`), `VAL_`, `VAL_TABLE_`, `CM_`
(global, BU_, BO_, SG_), `BA_DEF_`/`BA_DEF_DEF_`/`BA_` (raw values). Skipped with no error:
`NS_`, `BS_`, `SIG_GROUP_`, `SIG_VALTYPE_` (float signals rejected with a clear message in
0.1.0), `EV_`, `BO_TX_BU_`, `SG_MUL_VAL_` (extended multiplexing not supported, noted).

## 4. Pigeon API (`pigeons/can_bus_toolkit_api.dart`)

```dart
@ConfigurePigeon(PigeonOptions(
  dartOut: 'lib/src/usb/generated/can_bus_toolkit_api.g.dart',
  kotlinOut: 'android/src/main/kotlin/com/ahmadhussain/can_bus_toolkit/generated/CanBusToolkitApi.g.kt',
  kotlinOptions: KotlinOptions(package: 'com.ahmadhussain.can_bus_toolkit.generated'),
))

enum AdapterTypeMsg { pcanUsb, slcan, gsUsb }
enum BusStateMsg { connecting, active, errorWarning, errorPassive, busOff, disconnected }
enum DeviceEventTypeMsg { attached, detached, permissionGranted, permissionDenied }
enum ErrorCodeMsg { permissionDenied, disconnected, timeout, config, alreadyOpen, closed, io }

class UsbDeviceMsg { String deviceName; int vendorId; int productId; String? manufacturerName;
  String? productName; String? serialNumber; AdapterTypeMsg adapterType; String displayName;
  bool hasPermission; }
class CapabilitiesMsg { bool listenOnly; bool loopback; bool errorCounters;
  bool hardwareTimestamps; bool busState; List<int> bitrates; bool isExperimental; }
class CanConfigMsg { int bitrate; bool listenOnly; bool loopback; }
class FrameMsg { int id; Uint8List data; int dlc; bool isExtended; bool isRtr; }
class FilterMsg { int id; int mask; bool isExtended; }
class OpenResultMsg { int busId; CapabilitiesMsg capabilities; }
class BackgroundLoggingRequestMsg { String deviceName; CanConfigMsg config;
  List<FilterMsg> filters; String? fileName; String notificationTitle; }
class BackgroundLoggingStatusMsg { bool isRunning; String? filePath; int framesWritten;
  int? startedAtEpochMs; }

// Event payloads
class FrameBatchMsg { int busId; Uint8List packed; int count; int dropped; }
class DeviceEventMsg { DeviceEventTypeMsg type; UsbDeviceMsg device; }
class BusStateEventMsg { int busId; BusStateMsg state; int? txErrors; int? rxErrors; String? reason; }
class StatisticsMsg { int busId; int intervalMs; double framesPerSecond; double busLoadPercent;
  int rxFrames; int txFrames; int errorFrames; int dropped;
  List<int> perIdKeys;     // id | (isExtended ? 1<<31 : 0)
  List<double> perIdRates; }

@HostApi()
abstract class CanUsbHostApi {
  List<UsbDeviceMsg> listDevices();
  bool hasPermission(String deviceName);
  @async bool requestPermission(String deviceName);
  void registerDevice(int vendorId, int productId, AdapterTypeMsg type, String name);
  @async OpenResultMsg open(String deviceName, CanConfigMsg config, bool autoReconnect);
  @async void close(int busId);
  @async void send(int busId, FrameMsg frame);
  int startPeriodic(int busId, FrameMsg frame, int periodMicros);   // returns taskId
  void stopPeriodic(int busId, int taskId);
  void setFilters(int busId, List<FilterMsg> filters);
  @async String startBackgroundLogging(BackgroundLoggingRequestMsg request);
  @async String? stopBackgroundLogging();
  BackgroundLoggingStatusMsg backgroundLoggingStatus();
  String logDirectory();
}

@EventChannelApi()
abstract class CanUsbEventApi {
  FrameBatchMsg frameBatches();      // all buses; Dart demultiplexes by busId
  DeviceEventMsg deviceEvents();
  BusStateEventMsg busStates();
  StatisticsMsg statistics();
}
```

Pigeon 29 supports `@EventChannelApi` for Kotlin, so no hand-written EventChannels.
Errors cross as `FlutterError(code = ErrorCodeMsg.name, message, details)` and are mapped to
the Dart exception types in `pigeon_usb_platform.dart`.

Packed RX batch record (24 bytes, little-endian), avoids per-frame codec objects:

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | CAN ID (no flag bits) |
| 4 | 1 | flags: bit0 extended, bit1 RTR, bit2 error, bit3 tx (own frame) |
| 5 | 1 | DLC |
| 6 | 2 | reserved (0) |
| 8 | 8 | timestamp, microseconds since bus open (int64) |
| 16 | 8 | data, zero-filled |

A batch is flushed after 10 ms or 256 records, whichever comes first (max 6 KB/batch).

## 5. Kotlin classes

| Class | Responsibility |
|---|---|
| `CanBusToolkitPlugin` | Registers `CanUsbHostApi` and event streams; on engine detach closes buses not owned by background logging |
| `api.UsbHostApiImpl` | Pigeon host API. Runs work on `Dispatchers.IO`, replies on main thread, maps exceptions to `FlutterError` |
| `api.EventStreams` | Pigeon stream handlers; holds the main-thread sinks; buffers nothing when no listener |
| `api.Mappers` | Pigeon messages <-> native model |
| `model.*` | `NativeFrame`, `NativeConfig`, `AdapterType`, `Capabilities`, `BusState` (pure Kotlin) |
| `usb.UsbDeviceManager` | Lists devices via `DeviceTable`, one attach/detach receiver (`RECEIVER_NOT_EXPORTED`), emits `Flow<DeviceEvent>`, matches detach by `deviceName` |
| `usb.PermissionRequester` | Explicit-intent PendingIntent (`setPackage`, `FLAG_MUTABLE` on 31+), suspend `request(device): Boolean`, concurrent requests for the same device share one dialog, verifies with `hasPermission` |
| `usb.DeviceTable` | Pure Kotlin. Default VID/PID entries + runtime registrations, thread-safe |
| `usb.UsbIo` | Interface: `bulkIn`, `bulkOut`, `control`, `close`. Lets adapters run against `FakeUsbIo` in JVM tests |
| `usb.AndroidUsbIo` | `UsbIo` over `UsbDeviceConnection` + claimed interfaces; uses queued `UsbRequest`s for RX |
| `usb.CdcAcmPort` | Finds CDC control/data interfaces (IAD composite and single-interface layouts), claims them, `SET_LINE_CODING` 115200 8N1, bulk read/write |
| `adapter.CanAdapter` | Interface: `capabilities`, `suspend open(config)`, `suspend send(frame)`, `events: Flow<AdapterEvent>`, `suspend close()` |
| `adapter.AdapterEvent` | `Frame`, `TxConfirmed`, `State(state, counters)`, `Error(throwable)` |
| `adapter.AdapterFactory` | `AdapterType` -> adapter instance with `UsbIo` |
| `PcanUsbCodec` | Pure. Command packets (16 B), TX packet (64 B + counter), RX packet -> records (data + status), BTR table |
| `PcanUsbAdapter` | Init/teardown sequence from reference, RX loop, TX serialisation (mutex), state from status records |
| `SlcanCodec` | Pure. Commands (`S`, `O`, `L`, `C`, `F`, `t/T/r/R`), streaming decoder that tolerates partial lines across reads, `\r` ack, `\a` error, `z/Z` TX ack |
| `SlcanAdapter` | Open sequence over `CdcAcmPort`, RX loop, TX |
| `GsUsbCodec` | Pure. Host config, bt_const parse, bittiming/mode structs, 20-byte (24 with HW ts) host frames, echo-ID allocation |
| `BitTimingCalculator` | Pure. Bit timing from `bt_const` + bitrate (target sample point 87.5 %) |
| `GsUsbAdapter` | Control-transfer setup, start/reset, RX/TX, TX confirmation via echo IDs |
| `pipeline.CanBusSession` | Owns one adapter + filters + periodic sender + stats + batcher; state machine; idempotent close |
| `pipeline.BusRegistry` | Process-wide map busId -> session, deviceName -> busId (double-open guard). Shared with the service |
| `pipeline.FrameBatcher` | Collects frames off the RX thread, flushes on main thread every 10 ms / 256 frames, counts drops when the queue cap is hit |
| `pipeline.PeriodicSender` | Coroutine per task, `delay`-based with drift correction, cancelled on close/detach, paused/resumed across reconnect |
| `pipeline.FilterSet` | Immutable list of id/mask filters, swapped atomically |
| `pipeline.StatisticsCollector` | 1 s window, per-ID counts, totals, bus load via `BusLoadEstimator` |
| `pipeline.BusLoadEstimator` | Pure; formula in 3.1 |
| `pipeline.ReconnectController` | On detach (autoReconnect): keep session, wait for attach with same VID/PID (+serial when known), re-check permission, reopen with last config, resume periodic tasks |
| `logging.CandumpFileWriter` | Pure; candump -L lines to a `Writer`, same format as Dart writer |
| `logging.BackgroundLoggingService` | Foreground service type `connectedDevice`; holds a session from `BusRegistry`, writes logs, stop action |
| `logging.LoggingNotification` | Channel + notification with stop `PendingIntent` (`FLAG_IMMUTABLE`, explicit) |

Threading model: each adapter has one RX coroutine on `Dispatchers.IO` (blocking USB reads),
TX guarded by a `Mutex` per adapter, session state behind a single-threaded dispatcher
(`limitedParallelism(1)`), all Flutter sink/reply calls on the main thread.

## 6. Mapping: reference -> new code

| Reference | New |
|---|---|
| `PeakCanConnectionManager.VENDOR_ID/PRODUCT_ID` | `DeviceTable` default entry |
| `PeakCanConnectionManager` constants `EP_*`, `CMD_*`, `SL_*`, `MSG_TX_CAN`, buffer sizes | `PcanUsbCodec` constants (see section 8) |
| `PeakCanConnectionManager.BTR_MAP` | `PcanUsbCodec.btrFor(bitrate)` (values unchanged) |
| `PeakCanConnectionManager.connect()` open/claim/endpoint lookup | `AndroidUsbIo` + `PcanUsbAdapter.open()` |
| `connect()` init sequence (bitrate, sleep 10, ext VCC off, ERR_FR 0x06, bus on, sleep 10) | `PcanUsbAdapter.open()` (same order and delays) |
| `disconnect()` (bus off, release, close) | `PcanUsbAdapter.close()` (idempotent) |
| `sendFrame()` | `PcanUsbCodec.encodeTx()` + `PcanUsbAdapter.send()` |
| `startReading()` | `PcanUsbAdapter` RX loop (bounded error handling) |
| `parseRxFrames()` | `PcanUsbCodec.decodeRx()` (RTR desync fixed, see Q5) |
| `decodeInternalRecord()` | `PcanUsbCodec.decodeStatus()` -> `AdapterEvent.State` (see Q1) |
| `sendCmd()` | `PcanUsbCodec.encodeCommand()` + adapter |
| `findEndpoint()` | `AndroidUsbIo` endpoint lookup |
| `requestPermission()` (both managers) | `PermissionRequester` |
| `detachReceiver` (both managers) | `UsbDeviceManager` (device-matched) |
| `UsbConnectionManager.connect()` 115200 8N1 via usb-serial-for-android | `CdcAcmPort` (direct `SET_LINE_CODING`) |
| `UsbConnectionManager.startReading()` line splitter | `SlcanCodec` streaming decoder |
| `UsbConnectionManager.sendCommand()` | `SlcanAdapter.send*()` |
| `UsbConnectionManager.findDevicesWithDiagnostics()` | `UsbDeviceManager.list()` (diagnostics not ported) |
| `CanFrameBuilder.setCanSpeed/openChannel/closeChannel/buildFrame` | `SlcanCodec` |
| `CanDevice` sealed class | `model.AdapterType` + `UsbDeviceMsg` / Dart `UsbCanDevice` |
| `SharedCanViewModel.sendCanFrame()` validation | Dart `CanFrame` constructor + `CanFrame.parse` |
| `SharedCanViewModel.scanDevices()` | `CanUsb.listDevices()` |
| `CommandAdapter.startPeriodic/stopPeriodic` (Handler) | `PeriodicSender` (coroutines, ms period) |
| `SharedCanViewModel` log cap (1000) | example app monitor (2000 rows) |
| `CommandRepository` / `SavedCommand` | example app saved commands (Dart) |
| Activities, adapters, layouts | example app screens (Flutter) |
| `res/xml/device_filter.xml` (`<usb-device />`) | example `device_filter.xml` with explicit VID/PIDs |

## 7. Default USB device table

| Adapter | VID:PID | Type | Status | Source |
|---|---|---|---|---|
| PEAK PCAN-USB | `0C72:000C` | pcanUsb | tested | Confirmed in reference (`PeakCanConnectionManager.VENDOR_ID/PRODUCT_ID`) |
| CANable (slcan firmware) | `16D0:117E` | slcan | experimental | Not in reference. Reference matched SLCAN adapters through the usb-serial-for-android default prober, not by VID/PID |
| STM32 Virtual COM Port | `0483:5740` | slcan | experimental | Not in reference. Generic ST VID/PID: also used by non-CAN STM32 boards; opening one that is not SLCAN fails at the open handshake |
| candleLight / CANable (gs_usb fw) | `1D50:606F` | gsUsb | experimental | Not in reference |

Only `0C72:000C` is matched for PEAK. Other PEAK products on the same VID (PCAN-USB Pro,
PCAN-USB FD, Pro FD, X6) use different protocols and are not listed. Further clones are
added at runtime with `CanUsb.registerSlcanDevice` / `registerDevice`.

## 8. GPL provenance flags

Flag only, no legal assessment.

- `PeakCanConnectionManager.kt` header states it is "based on the Linux kernel driver:
  drivers/net/can/usb/peak_usb/pcanusb.c" (the file in the kernel is `pcan_usb.c`,
  GPL-2.0-only).
- Constant set and names mirror the kernel's `PCAN_USB_*` macros: `CMD_BITRATE 0x01`,
  `CMD_SET_BUS 0x03`, `CMD_EXT_VCC 0x0A`, `CMD_ERR_FR 0x0B`, `CMD_SET 0x02`,
  `BUS_XCVER 0x02`, `SL_DLC_MASK/SL_RTR/SL_EXT_ID/SL_INTERNAL/SL_TIMESTAMP`
  (kernel `PCAN_USB_STATUSLEN_*`), `MSG_TX_CAN 0x02`, 16-byte commands, 64-byte buffers.
- `parseRxFrames()` follows the structure of the kernel's buffer/record decoder: record count
  at byte 1, records from byte 2, status-len byte, `>> 3` / `>> 5` ID unpacking, 2-byte
  timestamp for the first record and 1 byte after, internal records with function/number
  bytes.
- `sendFrame()` follows the kernel's TX encoder: `0x02`, record count 1, status-len byte,
  `<< 3` / `<< 5` ID packing, counter in the last byte.
- `decodeInternalRecord()` record types 1-5 match the kernel's `PCAN_USB_REC_*` values.
- `UsbConnectionManager.kt` and `CanFrameBuilder.kt`: no GPL indicators (SLCAN is the public
  Lawicel ASCII protocol; serial access came from usb-serial-for-android, MIT).
- The reference repo has no LICENSE file.

## 9. Risks and handling

**Permission flow**
- Explicit intent + `FLAG_MUTABLE` (API 31+), receiver registered with
  `RECEIVER_NOT_EXPORTED` (API 33+ flag; `ContextCompat`-style branch below 33).
- Result always re-checked with `UsbManager.hasPermission()`.
- Denial completes the future with `false` and emits `permissionDenied`; `open()` without
  permission throws `CanPermissionDeniedException` (no implicit dialog).
- Concurrent requests for one device are coalesced; a request for a device that detaches
  completes with `false`.
- Receiver unregistered in `finally` paths; no leaks if the engine detaches mid-request.

**Detach while open**
- Detach is matched by `deviceName`. The RX loop also treats `bulkTransfer`/`requestWait`
  failure plus "device no longer in `deviceList`" as detach (the broadcast can arrive late).
- Session closes the connection, cancels periodic tasks, flushes the batcher, emits
  `disconnected(reason)`. Pending `send()` calls fail with `CanDeviceDisconnectedException`.
- With autoReconnect: periodic task definitions are kept and restarted after reopen.
- No exception escapes a coroutine: each adapter scope has a `CoroutineExceptionHandler`
  that converts to `AdapterEvent.Error` and closes the session.

**Double open / double close**
- `BusRegistry` rejects a second open of the same device (`alreadyOpen`), except
  `startBackgroundLogging` which attaches to the existing session.
- `close()` is idempotent at every layer (Dart `UsbCanBus`, `CanBusSession`, adapters,
  `UsbIo`). Dart `close()` returns the same future on repeated calls.
- Dart side: methods on a closed bus throw `CanBusClosedException`.

**Throughput**
- Worst case 1 Mbit/s, 8-byte standard frames: ~8.7k frames/s (~17k at 0 bytes).
- PCAN-USB is a full-speed device delivering 64-byte packets; a single synchronous
  `bulkTransfer` per packet risks missed packets at full load. `AndroidUsbIo` keeps 4-8
  `UsbRequest`s queued. On API 26+ `requestWait(timeout)` is used; on API 24-25
  `requestWait()` blocks without timeout, so close cancels the requests to unblock it.
- RX path allocates no per-frame objects beyond the packed batch buffer.
- Platform channel: at most 100 batch messages/s per bus; each batch is one `Uint8List`.
- Batcher queue cap (e.g. 16k frames); overflow increments `dropped`, reported in stats.
- Dart side decodes lazily into `CanFrame`s; the example app rate-limits UI updates.

**Threading**
- USB callbacks and RX loops are never on the main thread; Flutter sinks and replies are
  always posted to the main thread.
- Per-adapter TX mutex (PCAN counter, gs_usb echo IDs, SLCAN byte stream).
- Pigeon host handlers return immediately and complete `@async` results later.
- Session state mutation is serialised on a single-parallelism dispatcher.

**ISO-TP timing on Android**
- RX frames reach Dart up to 10 ms late (batching) plus channel latency (~1-3 ms). Flow
  control is therefore sent 5-15 ms after a First Frame. ISO 15765-2 N_Bs on the ECU side is
  1000 ms by default, so this is fine for OBD/UDS; ECUs with very short custom timeouts
  could fail. Mitigation if hardware shows problems: flush the batcher immediately when a
  frame's first PCI nibble is 1 (First Frame) on a filtered ID (opt-in), or a native FC
  fast-path. Neither is planned for 0.1.0.
- STmin 0xF1-0xF9 (100-900 us) cannot be honoured with Dart timers; the sender rounds up to
  1 ms, which is allowed (STmin is a minimum).
- Consecutive frames are sent with `await bus.send()` per frame, so the CF rate is bounded by
  platform-call latency. Acceptable for 4095-byte payloads (~585 CFs).
- Timers use `Stopwatch` + `Timer` and are covered with `fake_async`-style tests on
  `VirtualCanNetwork`.

**Engine and service lifecycle**
- `onDetachedFromEngine` closes buses unless the background service owns them. Engine
  restart (hot restart) gets a fresh event subscription; stale busIds are rejected.
- Foreground service must be started while the app is in the foreground (Android 12+
  background-start restriction). `startBackgroundLogging` is only valid after USB permission
  (that permission is one of the runtime prerequisites for type `connectedDevice` on 14+).
- Android 13+: notification needs `POST_NOTIFICATIONS`; the plugin does not request it, the
  example app does. Logging works without it, the notification is just hidden.
- Google Play requires a foreground service type declaration for `connectedDevice`; see Q4.

**Data protection**
- Logs and VINs can be personal data. Logs go to app-specific storage
  (`context.getExternalFilesDir` fallback `filesDir`), never shared storage; nothing is
  uploaded. README notes this.

## 10. Open questions (need answers before phases 4-5)

**Q1. PCAN-USB bus state, error counters, hardware timestamps.** The reference does not
implement these. It logs status records but switches on the DLC nibble and prints
`TEC=func REC=num`. In the kernel driver the first byte after status-len is the record
function (type) and the second byte carries status flags; the DLC nibble is the payload
length. The reference interpretation looks wrong, and porting it "as is" would produce
meaningless counters. Options:
- (a) Write the status-record and timestamp decoding from a protocol description (record
  types, error-status bits, timestamp tick and wrap), verify on your PCAN-USB, and mark it
  as such in the code. This is new behaviour relative to the reference.
- (b) 0.1.0 ships PCAN-USB with host timestamps, bus state only from "bus off" / "bus on"
  events if verifiable, and no error counters; capability matrix says so.
Recommendation: (a), with (b) as the fallback if hardware tests disagree.

**Q2. PCAN-USB listen-only.** Not in the reference. The adapter supports silent mode via
the set-bus command with a different sub-function. Same question as Q1: implement from the
protocol description and test on hardware, or report `listenOnly: false` for PCAN-USB in
0.1.0? Listen-only is the documented safe first step for vehicles, so I recommend
implementing it.

**Q3. SLCAN and gs_usb sources.** The reference only covers SLCAN TX. RX parsing, `L`,
`r/R`, `F` would come from the public Lawicel SLCAN description and the CANable slcan
firmware behaviour; gs_usb from the candleLight_fw headers (MIT licence, to be verified
when fetched). Both stay EXPERIMENTAL. OK?

**Q4. Foreground service declaration.** If the plugin manifest declares
`BackgroundLoggingService` and `FOREGROUND_SERVICE_CONNECTED_DEVICE`, every app using the
package inherits them and must fill in the Play Console FGS declaration, even if it never
logs in the background. Options:
- (a) Plugin declares it; apps opt out with `tools:node="remove"`.
- (b) Plugin ships the service class but apps declare it in their own manifest;
  `startBackgroundLogging` throws `CanConfigException` with setup instructions if missing.
Recommendation: (b).

**Q5. Fix the reference RTR desync?** Porting "the same behaviour" would keep the bug. I
plan to skip data bytes only for non-RTR records and add a regression test.

**Q6. PCAN-USB sample point.** The reference BTR table uses 75 % sample point at all
bitrates. Many vehicle networks are configured at 80-87.5 %. 75 % usually still works but is
less robust. Keep the reference table unchanged for 0.1.0 (my recommendation, since it is
tested on your hardware) or switch to 87.5 % values?

**Q7. OBD auto-detect transmits.** Sending at a wrong bitrate on a live vehicle bus
produces error frames until the adapter goes error-passive. The plan adds a listen-only
probe per bitrate first and only transmits on the bitrate that showed clean traffic (or
after all silent probes, for vehicles whose OBD port is gatewayed and quiet). This changes
the callback to `openBus(bitrate, {listenOnly})`. OK?

**Q8. Dart SDK floor.** The package stays at `sdk: ^3.9.0`; Pigeon 29 needs 3.11 but only
as a dev dependency. Confirm that is acceptable, or raise the floor to ^3.11.0.

### Decisions (accepted 2026-10-16)
All recommendations accepted: Q1 (a) with (b) as fallback; Q2 implement PCAN-USB
listen-only and verify on hardware; Q3 Lawicel SLCAN + candleLight_fw sources; Q4 (b) apps
declare the service; Q5 fix the RTR desync; Q6 keep the reference BTR table; Q7 listen-only
probe before transmit; Q8 keep `sdk: ^3.9.0`.

### Phase 5 implementation notes
- Adapters report events through a callback (`AdapterEventSink`, called on the RX thread)
  instead of a Flow, to keep the RX path free of per-frame coroutine overhead.
- PCAN-USB status records, error counters, hardware timestamps and listen-only were
  checked against the published kernel driver behaviour (facts only, no code copied):
  record type = function byte after the status/len byte; counters from bus-event records
  (function 5, payload bytes 1 = RX, 2 = TX); error flags BUS_LIGHT 0x04 / BUS_HEAVY 0x08 /
  BUS_OFF 0x10 / RXQOVR 0x02; first timestamp per packet 16-bit, later ones 8-bit with
  carry; tick = 44739243 / 2^20 us; silent mode = SET_BUS sub-function 3, firmware rev > 3.
  All of this is pending hardware verification.
- PCAN-USB loopback is reported as unsupported (needs firmware 4.1 self-reception; not
  implemented).
- RX uses synchronous `bulkTransfer`; queued `UsbRequest`s for throughput move to phase 6
  together with the pipeline, after measuring on hardware.
- gs_usb: struct layouts from candleLight_fw `gs_usb.h` (MIT, verified). Bit timing is
  computed natively (CiA sample points, SJW 1).
- SLCAN: open sends `C` first (closes a channel left open), then `Sn`, then `O`/`L`.

### Phase 6 implementation notes
- The native host API (open/close/send/periodic/filters/logging) is implemented in this
  phase; phase 7 is the Dart side only.
- `ToolkitRuntime` is process-wide: device manager (one attach/detach receiver for the
  process lifetime), `BusRegistry` and `BackgroundLogging`. Sessions have owners (DART,
  LOGGING) and close when the last owner releases them; engine detach releases DART only.
- Statistics count all bus traffic including frames removed by filters (Dart
  `VirtualCanBus` changed to match).
- Auto-reconnect matches VID/PID and serial (when both sides know it). After re-plugging,
  Android needs USB permission again unless the app was opened through the
  USB_DEVICE_ATTACHED intent filter; the session reports CONNECTING with reason
  "USB permission required" and reconnects on the permission-granted event.
- Background logging writes on an I/O coroutine fed by a bounded channel (frames are
  dropped and counted if the file writer falls behind), never on the USB RX thread.
  Logging sessions do not auto-reconnect; detach stops logging and closes the file.
- If Dart opens a device that background logging already holds with the same config,
  both share the session; a different config fails with ALREADY_OPEN.

### Phase 7 implementation notes
- `BusRouter` (internal) subscribes once to the native frame/state/statistics streams and
  routes by bus ID. It subscribes before `open` reaches native code and holds back events
  for a bus whose open reply is still in flight; late events of closed buses are dropped.
  It unsubscribes when no bus is open.
- `UsbCanBus.frames` keeps frames that arrive before the first listener (up to 1024) and
  delivers them to that listener, so the first frames after `open` are not lost.
- A native `disconnected` state (device gone, no auto-reconnect) closes the Dart bus; later
  calls throw `CanDeviceDisconnectedException` with the native reason.

### Phase 8 implementation notes
- `ObdEcuSimulator` is part of the public `obd.dart` API (tests, demo mode, users' own
  tests). Its security algorithm (seed XOR 0xFF) is test-only.
- OBD requests that no ECU answers throw `CanTimeoutException` instead of returning an
  empty result. Negative OBD responses are ignored; NRC 0x78 extends the wait.
- `poll` sends one request per PID (no multi-PID requests), so unknown PIDs cannot break
  parsing of the others.
- `ObdClient.autoDetect` takes `openBus(bitrate, {listenOnly})` (decision Q7).
- `UdsClient.diagnosticSessionControl` requires `allowWrites` for every session,
  including the default session, as specified.
- ISO-TP: flow-control waits are armed before the triggering frame is sent, back-to-back
  FC frames are queued during a transfer, and responses that arrive before `receive()`
  is called are kept (up to 8), so fast ECUs and "response pending" sequences do not lose
  frames.

### Phase 9 implementation notes
- `SIG_VALTYPE_` float32/float64 signals are decoded and encoded (IEEE) instead of being
  rejected.
- Unknown statements, dangling references (CM_/BA_/VAL_ for unknown messages or signals),
  extended multiplexing and signals that do not fit their message are reported in
  `DbcDatabase.warnings`; structural errors throw `DbcParseException` with line/column.
- `VECTOR__INDEPENDENT_SIG_MSG` is parsed and dropped.
- `encode` rejects messages longer than 8 bytes (CAN FD) instead of truncating.
- `GenSigStartValue` is treated as a raw value (Vector convention).

### Phase 11 review notes
Three independent reviews (native threading/leaks, security/MASVS, Dart API/timing).
Behaviour changes worth knowing:
- Session ownership is per Flutter engine (`SessionOwner.Engine`), so a headless engine
  detaching no longer closes the UI engine's buses; Dart calls `resetEngine` before its
  first open so hot restart releases buses of the previous isolate.
- Background logs live in internal app storage (`files/can_logs`), not external app
  storage (readable by other apps before Android 10). Disk errors stop logging cleanly.
- The logging service always calls `startForeground` first and stops itself; the
  controller never calls `stopService` before the service started.
- `UdsClient.request` only allows read-only services (0x19, 0x22, 0x23, 0x24, 0x3E) without
  `allowWrites`. `allowWrites` is documented as a guard against accidents, not access
  control.
- `CanLogReplayer` skips OBD-II/UDS diagnostic frames unless `includeDiagnosticFrames`.
- OBD/UDS requests are bounded: at most `maxResponsePending` 0x78 answers, an N_Cr hard stop
  for stray multi-frame receptions, and no P2 extension by unrelated messages. Idle
  `ObdClient`s send no flow control.
- ISO-TP / OBD / UDS clients close themselves when their bus closes.
- gs_usb `bt_const` values are range-checked (a hostile adapter could hang `open()`).
- Example: backups disabled, share warns about VINs, STM32 VCP not in the auto-launch filter.
