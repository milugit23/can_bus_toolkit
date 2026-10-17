import 'dart:async';
import 'dart:typed_data';

import '../../core/can_bus.dart';
import '../../core/can_frame.dart';
import '../isotp/isotp_channel.dart';
import '../isotp/isotp_options.dart';
import '../obd/obd_addressing.dart';
import '../obd/obd_dtc.dart';
import '../uds/uds_types.dart';

/// Computes the key the simulator expects for a security access seed.
///
/// TEST ONLY: the simulator's default (seed XOR 0xFF) is not an OEM algorithm and
/// provides no security.
///
/// ```dart
/// Uint8List xorKey(Uint8List seed, int level) =>
///     Uint8List.fromList([for (final b in seed) b ^ 0xFF]);
/// ```
typedef SimulatorKeyFunction = Uint8List Function(Uint8List seed, int level);

/// A simulated ECU that answers OBD-II and UDS requests on any [CanBus], for tests
/// and demos without hardware. Usually run on a `VirtualCanNetwork` bus.
///
/// Answers OBD modes 01, 02, 03, 04, 07, 09 (VIN, calibration IDs, ECU name) and 0A on
/// the functional and physical addresses, and UDS services 0x10, 0x14, 0x19 (0x01,
/// 0x02), 0x22, 0x27, 0x2E and 0x3E on the physical address. Responses longer than 7
/// bytes use ISO-TP multi-frame transfer with flow control from the tester.
///
/// Its built-in security algorithm (key = seed XOR 0xFF) exists only for testing;
/// it is not an OEM algorithm.
///
/// ```dart
/// final network = VirtualCanNetwork();
/// final ecu = ObdEcuSimulator(network.createBus(name: 'ecu'))..start();
/// final obd = ObdClient(network.createBus(name: 'tester'));
/// print((await obd.readVin()).first);
/// ```
final class ObdEcuSimulator {
  /// Creates a simulator. Call [start] to begin answering.
  ///
  /// [ecuIndex] selects the 11-bit IDs (requests 0x7E0 + i, responses 0x7E8 + i);
  /// [ecuAddress] the 29-bit address (requests `0x18DA<addr>F1`, responses
  /// `0x18DAF1<addr>`). [responsePending] maps a service ID to the number of
  /// "response pending" (NRC 0x78) answers sent before the real one;
  /// [negativeResponses] makes a service always answer with the given NRC.
  ///
  /// ```dart
  /// ObdEcuSimulator(bus, ecuIndex: 1, vin: 'TESTVIN0000000002',
  ///     responsePending: {0x22: 2}, negativeResponses: {0x2E: 0x22});
  /// ```
  ObdEcuSimulator(
    this.bus, {
    this.addressing = ObdAddressing.standard11Bit,
    this.ecuIndex = 0,
    this.ecuAddress = 0x10,
    Map<int, List<int>>? pids,
    List<Dtc> storedDtcs = const [Dtc(0x0301), Dtc(0x0420)],
    List<Dtc> pendingDtcs = const [Dtc(0x0171)],
    List<Dtc> permanentDtcs = const [],
    List<UdsDtc> udsDtcs = const [UdsDtc(code: 0x012345, status: 0x09)],
    this.vin = 'TESTVIN0000000001',
    this.ecuName = 'ECM-EngineControl',
    this.calibrationIds = const ['CAL123456789'],
    Map<int, List<int>>? dataIdentifiers,
    SimulatorKeyFunction? computeKey,
    Map<int, int> responsePending = const {},
    Map<int, int> negativeResponses = const {},
    this.responseDelay = Duration.zero,
    this.isoTp = const IsoTpOptions(),
  }) : pids = {...(pids ?? defaultPids)},
       storedDtcs = [...storedDtcs],
       pendingDtcs = [...pendingDtcs],
       permanentDtcs = [...permanentDtcs],
       udsDtcs = [...udsDtcs],
       dataIdentifiers = {
         ...(dataIdentifiers ?? {0xF190: vin.codeUnits}),
       },
       _computeKey = computeKey ?? _xorKey,
       _responsePending = Map.of(responsePending),
       _negative = Map.of(negativeResponses);

  /// Plausible idle values: 25 % load, 83 °C coolant, 33 kPa MAP, 1726 rpm, 42 km/h,
  /// 28 °C intake, 3 g/s MAF, 20 % throttle, 300 s run time, 60 % fuel, 101 kPa,
  /// 14.1 V, 20 °C ambient, 90 °C oil, 5 L/h.
  ///
  /// ```dart
  /// ObdEcuSimulator.defaultPids[0x0C]; // [0x1A, 0xF8]
  /// ```
  static const Map<int, List<int>> defaultPids = {
    0x04: [0x40],
    0x05: [0x7B],
    0x0B: [0x21],
    0x0C: [0x1A, 0xF8],
    0x0D: [0x2A],
    0x0F: [0x44],
    0x10: [0x01, 0x2C],
    0x11: [0x33],
    0x1F: [0x01, 0x2C],
    0x2F: [0x99],
    0x33: [0x65],
    0x42: [0x37, 0x14],
    0x46: [0x3C],
    0x5C: [0x82],
    0x5E: [0x00, 0x64],
  };

  /// Bus the simulator runs on.
  final CanBus bus;

  /// Addressing it answers on.
  final ObdAddressing addressing;

  /// Index for 11-bit IDs (0-7).
  final int ecuIndex;

  /// ECU address for 29-bit IDs.
  final int ecuAddress;

  /// Mode 01 / 02 data bytes per PID. Change entries to simulate live data.
  final Map<int, List<int>> pids;

  /// Mode 03 DTCs.
  final List<Dtc> storedDtcs;

  /// Mode 07 DTCs.
  final List<Dtc> pendingDtcs;

  /// Mode 0A DTCs (not cleared by mode 04).
  final List<Dtc> permanentDtcs;

  /// UDS 0x19 DTCs.
  final List<UdsDtc> udsDtcs;

  /// VIN (mode 09 PID 02).
  final String vin;

  /// ECU name (mode 09 PID 0A).
  final String ecuName;

  /// Calibration IDs (mode 09 PID 04).
  final List<String> calibrationIds;

  /// UDS data identifiers for 0x22 / 0x2E.
  final Map<int, List<int>> dataIdentifiers;

  /// Delay before each response.
  final Duration responseDelay;

  /// ISO-TP settings for responses.
  final IsoTpOptions isoTp;

  final SimulatorKeyFunction _computeKey;
  final Map<int, int> _responsePending;
  final Map<int, int> _negative;

  IsoTpChannel? _channel;
  StreamSubscription<CanFrame>? _functional;
  StreamSubscription<Uint8List>? _physical;
  UdsSession _session = UdsSession.defaultSession;
  bool _unlocked = false;
  Uint8List? _lastSeed;
  int _clearCount = 0;

  /// Requests received, in order.
  ///
  /// ```dart
  /// expect(ecu.requests.last, [0x01, 0x0C]);
  /// ```
  final List<Uint8List> requests = [];

  /// Requests kept in [requests] (oldest dropped first), so a long demo does not grow
  /// memory without bound.
  static const maxLoggedRequests = 500;

  /// CAN ID the simulator answers on.
  int get responseId => addressing == ObdAddressing.standard11Bit
      ? 0x7E8 + ecuIndex
      : 0x18DAF100 | ecuAddress;

  /// CAN ID of physical requests to this ECU.
  int get physicalRequestId => addressing.physicalRequestId(responseId);

  /// Current UDS session.
  UdsSession get session => _session;

  /// Whether security access was unlocked.
  bool get isUnlocked => _unlocked;

  /// How often DTCs were cleared (mode 04 or UDS 0x14).
  int get clearCount => _clearCount;

  /// Whether [start] was called and [stop] was not.
  bool get isRunning => _channel != null;

  /// Starts answering.
  ///
  /// ```dart
  /// final ecu = ObdEcuSimulator(bus)..start();
  /// ```
  void start() {
    if (_channel != null) return;
    final channel = _channel = IsoTpChannel(
      bus,
      txId: responseId,
      rxId: physicalRequestId,
      isExtended: addressing.isExtended,
      options: isoTp,
    );
    _physical = channel.messages.listen(
      (p) => unawaited(_handle(p, functional: false)),
      onError: (Object _) {},
    );
    _functional = bus.frames.listen(onDone: () => unawaited(stop()), (f) {
      if (f.direction != CanDirection.rx || f.isError) return;
      if (f.id != addressing.functionalRequestId ||
          f.isExtended != addressing.isExtended) {
        return;
      }
      final d = f.data;
      if (d.isEmpty || d[0] >> 4 != 0) return;
      final len = d[0] & 0x0F;
      if (len == 0 || len > d.length - 1) return;
      unawaited(
        _handle(Uint8List.fromList(d.sublist(1, 1 + len)), functional: true),
      );
    });
  }

  /// Stops answering.
  ///
  /// ```dart
  /// await ecu.stop();
  /// ```
  Future<void> stop() async {
    unawaited(_functional?.cancel());
    unawaited(_physical?.cancel());
    await _channel?.close();
    _functional = null;
    _physical = null;
    _channel = null;
  }

  Future<void> _handle(Uint8List req, {required bool functional}) async {
    requests.add(req);
    if (requests.length > maxLoggedRequests) requests.removeAt(0);
    final sid = req[0];
    final nrc = _negative[sid];
    final Uint8List? response = nrc != null
        ? Uint8List.fromList([0x7F, sid, nrc])
        : (sid <= 0x0A
              ? _obd(req, functional: functional)
              : _uds(req, functional: functional));
    if (response == null) return;
    final pending = _responsePending[sid] ?? 0;
    for (var i = 0; i < pending; i++) {
      await _reply(Uint8List.fromList([0x7F, sid, 0x78]));
    }
    await _reply(response);
  }

  Future<void> _reply(Uint8List payload) async {
    if (responseDelay > Duration.zero) {
      await Future<void>.delayed(responseDelay);
    }
    final channel = _channel;
    if (channel == null) return;
    try {
      await channel.send(payload);
    } on Exception {
      // Tester went away or did not send flow control; a real ECU just gives up.
    }
  }

  Uint8List? _obd(Uint8List r, {required bool functional}) {
    Uint8List? notSupported() =>
        functional ? null : Uint8List.fromList([0x7F, r[0], 0x31]);
    switch (r[0]) {
      case 0x01 when r.length >= 2:
        final pid = r[1];
        if (pid % 0x20 == 0) {
          final bitmap = _bitmap(pid);
          return bitmap == null
              ? notSupported()
              : Uint8List.fromList([0x41, pid, ...bitmap]);
        }
        final data = pids[pid];
        return data == null
            ? notSupported()
            : Uint8List.fromList([0x41, pid, ...data]);
      case 0x02 when r.length >= 3:
        final data = pids[r[1]];
        if (data == null || r[2] != 0) return notSupported();
        return Uint8List.fromList([0x42, r[1], r[2], ...data]);
      case 0x03:
        return _dtcResponse(0x43, storedDtcs);
      case 0x07:
        return _dtcResponse(0x47, pendingDtcs);
      case 0x0A:
        return _dtcResponse(0x4A, permanentDtcs);
      case 0x04:
        storedDtcs.clear();
        pendingDtcs.clear();
        _clearCount++;
        return Uint8List.fromList([0x44]);
      case 0x09 when r.length >= 2:
        switch (r[1]) {
          case 0x02:
            return Uint8List.fromList([0x49, 0x02, 0x01, ...vin.codeUnits]);
          case 0x04:
            return Uint8List.fromList([
              0x49,
              0x04,
              calibrationIds.length,
              for (final id in calibrationIds) ..._padded(id, 16),
            ]);
          case 0x0A:
            return Uint8List.fromList([
              0x49,
              0x0A,
              0x01,
              ..._padded(ecuName, 20),
            ]);
        }
        return notSupported();
    }
    return notSupported();
  }

  Uint8List? _uds(Uint8List r, {required bool functional}) {
    final sid = r[0];
    Uint8List nrc(int code) => Uint8List.fromList([0x7F, sid, code]);
    if (functional && sid != 0x3E) return null;
    switch (sid) {
      case 0x10 when r.length >= 2:
        final s = UdsSession.values.where((v) => v.value == r[1]);
        if (s.isEmpty) return nrc(0x12);
        _session = s.first;
        if (_session == UdsSession.defaultSession) _unlocked = false;
        return Uint8List.fromList([0x50, r[1], 0x00, 0x32, 0x01, 0xF4]);
      case 0x3E when r.length >= 2:
        return r[1] & 0x80 != 0 ? null : Uint8List.fromList([0x7E, 0x00]);
      case 0x22 when r.length >= 3:
        final did = (r[1] << 8) | r[2];
        final data = dataIdentifiers[did];
        return data == null
            ? nrc(0x31)
            : Uint8List.fromList([0x62, r[1], r[2], ...data]);
      case 0x2E when r.length >= 4:
        if (_session == UdsSession.defaultSession) return nrc(0x7F);
        if (!_unlocked) return nrc(0x33);
        dataIdentifiers[(r[1] << 8) | r[2]] = r.sublist(3);
        return Uint8List.fromList([0x6E, r[1], r[2]]);
      case 0x19 when r.length >= 3 && (r[1] == 0x01 || r[1] == 0x02):
        final matching = udsDtcs.where((d) => d.status & r[2] != 0).toList();
        if (r[1] == 0x01) {
          return Uint8List.fromList([
            0x59,
            0x01,
            0xFF,
            0x01,
            matching.length >> 8,
            matching.length & 0xFF,
          ]);
        }
        return Uint8List.fromList([
          0x59,
          0x02,
          0xFF,
          for (final d in matching) ...[
            d.code >> 16,
            (d.code >> 8) & 0xFF,
            d.code & 0xFF,
            d.status,
          ],
        ]);
      case 0x14 when r.length >= 4:
        udsDtcs.clear();
        _clearCount++;
        return Uint8List.fromList([0x54]);
      case 0x27 when r.length >= 2:
        if (_session == UdsSession.defaultSession) return nrc(0x7F);
        final level = r[1];
        if (level.isOdd) {
          final seed = _lastSeed = _unlocked
              ? Uint8List(4)
              : Uint8List.fromList([0x12, 0x34, 0x56, 0x78]);
          return Uint8List.fromList([0x67, level, ...seed]);
        }
        final seed = _lastSeed;
        if (seed == null) return nrc(0x24);
        final expected = _computeKey(seed, level - 1);
        final key = r.sublist(2);
        final ok =
            key.length == expected.length &&
            Iterable<int>.generate(
              key.length,
            ).every((i) => key[i] == expected[i]);
        if (!ok) return nrc(0x35);
        _unlocked = true;
        _lastSeed = null;
        return Uint8List.fromList([0x67, level]);
    }
    return nrc(0x11);
  }

  List<int>? _bitmap(int range) {
    final maxPid = pids.keys.isEmpty
        ? 0
        : pids.keys.reduce((a, b) => a > b ? a : b);
    if (range != 0 && maxPid <= range) return null;
    final bits = [0, 0, 0, 0];
    for (var pid = range + 1; pid <= range + 0x20; pid++) {
      final supported =
          pids.containsKey(pid) || (pid == range + 0x20 && maxPid > pid);
      if (!supported) continue;
      final offset = pid - range - 1;
      bits[offset ~/ 8] |= 0x80 >> (offset % 8);
    }
    return bits;
  }

  static Uint8List _dtcResponse(int sid, List<Dtc> dtcs) => Uint8List.fromList([
    sid,
    dtcs.length,
    for (final d in dtcs) ...[d.raw >> 8, d.raw & 0xFF],
  ]);

  static List<int> _padded(String text, int length) {
    final units = text.codeUnits.take(length).toList();
    return [...units, for (var i = units.length; i < length; i++) 0];
  }

  static Uint8List _xorKey(Uint8List seed, int level) =>
      Uint8List.fromList([for (final b in seed) b ^ 0xFF]);
}
