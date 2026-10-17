import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';

import '../../core/can_bus.dart';
import '../../core/exceptions.dart';
import '../exceptions.dart';
import '../isotp/isotp_channel.dart';
import '../isotp/isotp_options.dart';
import '../serial_lock.dart';
import 'uds_types.dart';

/// UDS (ISO 14229-1) client over ISO-TP with physical addressing.
///
/// Reading services (read DID, read DTC information, tester present) are always
/// allowed. Every other service, through the typed methods or [request], throws
/// [CanWriteNotAllowedException] unless the client was created with
/// `allowWrites: true`.
///
/// `allowWrites` protects against accidental state changes; it is not an access
/// control. Code with access to the bus can still send any frame with
/// [IsoTpChannel] or `CanBus.send`.
///
/// Negative responses throw [UdsNegativeResponseException]. NRC 0x78 (response
/// pending) is handled by waiting [p2Star] for the next response, as often as the
/// ECU sends it.
///
/// ```dart
/// final uds = UdsClient(bus, txId: 0x7E0, rxId: 0x7E8);
/// final vin = await uds.readDataByIdentifier(0xF190);
/// print(String.fromCharCodes(vin));
/// await uds.close();
/// ```
final class UdsClient {
  /// Creates a client for the ECU reached at [txId] / [rxId].
  ///
  /// ```dart
  /// UdsClient(bus, txId: 0x18DA10F1, rxId: 0x18DAF110, isExtended: true);
  /// ```
  UdsClient(
    CanBus bus, {
    required int txId,
    required int rxId,
    bool isExtended = false,
    this.p2 = const Duration(milliseconds: 1000),
    this.p2Star = const Duration(milliseconds: 5000),
    IsoTpOptions isoTp = const IsoTpOptions(),
    this.allowWrites = false,
    this.maxResponsePending = 20,
  }) : _channel = IsoTpChannel(
         bus,
         txId: txId,
         rxId: rxId,
         isExtended: isExtended,
         options: isoTp,
       );

  /// Time to wait for a response.
  final Duration p2;

  /// Time to wait after a "response pending" negative response.
  final Duration p2Star;

  /// Whether state-changing services are allowed.
  final bool allowWrites;

  /// "Response pending" (NRC 0x78) answers accepted per request; protects against an
  /// ECU that keeps answering 0x78.
  final int maxResponsePending;

  /// Services that only read: allowed without [allowWrites] in [request].
  /// ReadDataByIdentifier, ReadMemoryByAddress, ReadScalingDataByIdentifier,
  /// ReadDTCInformation, TesterPresent.
  static const readOnlyServices = {0x22, 0x23, 0x24, 0x19, 0x3E};

  /// Whether [close] was called or the bus closed.
  ///
  /// ```dart
  /// if (!uds.isClosed) await uds.testerPresent();
  /// ```
  bool get isClosed => _closed || _channel.isClosed;

  final IsoTpChannel _channel;
  final SerialLock _lock = SerialLock();
  Timer? _keepAlive;
  bool _closed = false;

  /// Sends a raw request and returns the positive response (including the response
  /// SID). Throws [UdsNegativeResponseException], [CanTimeoutException].
  ///
  /// Services outside [readOnlyServices] need `allowWrites: true` (for example ECU
  /// reset 0x11, routine control 0x31, communication control 0x28).
  ///
  /// ```dart
  /// final r = await uds.request(Uint8List.fromList([0x22, 0xF1, 0x90]));
  /// ```
  Future<Uint8List> request(Uint8List payload) => Future.sync(() {
    if (payload.isEmpty) {
      throw ArgumentError.value(payload, 'payload', 'must not be empty');
    }
    _checkOpen();
    if (!readOnlyServices.contains(payload[0])) {
      _requireWrites('Service 0x${payload[0].toRadixString(16).toUpperCase()}');
    }
    return _lock.run(() => _exchange(payload));
  });

  /// Changes the diagnostic session (0x10). With [keepAlive], tester present is
  /// sent every 2 s until [stopTesterPresent] or [close].
  ///
  /// **Warning:** changes ECU state; non-default sessions can enable services that
  /// modify the ECU. Requires `allowWrites: true`.
  ///
  /// ```dart
  /// await uds.diagnosticSessionControl(UdsSession.extendedDiagnostic, keepAlive: true);
  /// ```
  Future<void> diagnosticSessionControl(
    UdsSession session, {
    bool keepAlive = false,
  }) async {
    _requireWrites('diagnosticSessionControl');
    final r = await request(Uint8List.fromList([0x10, session.value]));
    if (r.length < 2 || r[1] != session.value) {
      throw CanException('Unexpected session control response');
    }
    if (keepAlive) {
      startTesterPresent();
    } else {
      stopTesterPresent();
    }
  }

  /// Sends tester present (0x3E 0x00). With [suppressResponse] the ECU does not
  /// answer (0x3E 0x80) and this returns after sending.
  ///
  /// ```dart
  /// await uds.testerPresent();
  /// ```
  Future<void> testerPresent({bool suppressResponse = false}) async {
    _checkOpen();
    if (suppressResponse) {
      await _lock.run(() => _channel.send(Uint8List.fromList([0x3E, 0x80])));
      return;
    }
    await request(Uint8List.fromList([0x3E, 0x00]));
  }

  /// Sends suppressed tester present every [interval] to keep a non-default
  /// session alive. Errors are ignored.
  ///
  /// ```dart
  /// uds.startTesterPresent(interval: const Duration(seconds: 1));
  /// ```
  void startTesterPresent({Duration interval = const Duration(seconds: 2)}) {
    _checkOpen();
    _keepAlive?.cancel();
    _keepAlive = Timer.periodic(interval, (_) {
      if (isClosed) {
        stopTesterPresent();
        return;
      }
      unawaited(
        testerPresent(suppressResponse: true).catchError((Object _) {}),
      );
    });
  }

  /// Stops the tester present keep-alive.
  ///
  /// ```dart
  /// uds.stopTesterPresent();
  /// ```
  void stopTesterPresent() {
    _keepAlive?.cancel();
    _keepAlive = null;
  }

  /// Whether the tester present keep-alive runs.
  bool get isKeepAliveActive => _keepAlive?.isActive ?? false;

  /// Reads a data identifier (0x22) and returns its data.
  ///
  /// ```dart
  /// final vin = await uds.readDataByIdentifier(0xF190);
  /// ```
  Future<Uint8List> readDataByIdentifier(int did) async {
    _checkDid(did);
    final r = await request(Uint8List.fromList([0x22, did >> 8, did & 0xFF]));
    if (r.length < 3 || ((r[1] << 8) | r[2]) != did) {
      throw CanException('Response is for a different data identifier');
    }
    return r.sublist(3);
  }

  /// Writes a data identifier (0x2E).
  ///
  /// **Warning:** writes ECU memory; a wrong value can break vehicle functions.
  /// Usually needs an extended session and security access. Requires
  /// `allowWrites: true`.
  ///
  /// ```dart
  /// await uds.writeDataByIdentifier(0xF199, Uint8List.fromList([0x20, 0x26, 0x10, 0x17]));
  /// ```
  Future<void> writeDataByIdentifier(int did, Uint8List data) async {
    _requireWrites('writeDataByIdentifier');
    _checkDid(did);
    final r = await request(
      Uint8List.fromList([0x2E, did >> 8, did & 0xFF, ...data]),
    );
    if (r.length < 3 || ((r[1] << 8) | r[2]) != did) {
      throw CanException('Response is for a different data identifier');
    }
  }

  /// Number of DTCs matching [statusMask] (0x19 0x01).
  ///
  /// ```dart
  /// final c = await uds.readDtcCountByStatusMask(0x08);
  /// ```
  Future<UdsDtcCount> readDtcCountByStatusMask(int statusMask) async {
    _checkByte(statusMask, 'statusMask');
    final r = await request(Uint8List.fromList([0x19, 0x01, statusMask]));
    if (r.length < 6) {
      throw CanException('reportNumberOfDTCByStatusMask response too short');
    }
    return UdsDtcCount(
      statusAvailabilityMask: r[2],
      formatIdentifier: r[3],
      count: (r[4] << 8) | r[5],
    );
  }

  /// DTCs matching [statusMask] (0x19 0x02).
  ///
  /// ```dart
  /// final dtcs = await uds.readDtcsByStatusMask(0xFF);
  /// ```
  Future<List<UdsDtc>> readDtcsByStatusMask(int statusMask) async {
    _checkByte(statusMask, 'statusMask');
    final r = await request(Uint8List.fromList([0x19, 0x02, statusMask]));
    if (r.length < 3) {
      throw CanException('reportDTCByStatusMask response too short');
    }
    return [
      for (var i = 3; i + 3 < r.length; i += 4)
        UdsDtc(
          code: (r[i] << 16) | (r[i + 1] << 8) | r[i + 2],
          status: r[i + 3],
        ),
    ];
  }

  /// Clears fault memory (0x14) for [group] (0xFFFFFF = all groups).
  ///
  /// **Warning:** erases stored DTCs and related data in the ECU. Requires
  /// `allowWrites: true`.
  ///
  /// ```dart
  /// await uds.clearDiagnosticInformation();
  /// ```
  Future<void> clearDiagnosticInformation({int group = 0xFFFFFF}) async {
    _requireWrites('clearDiagnosticInformation');
    if (group < 0 || group > 0xFFFFFF) {
      throw ArgumentError.value(group, 'group');
    }
    await request(
      Uint8List.fromList([
        0x14,
        group >> 16,
        (group >> 8) & 0xFF,
        group & 0xFF,
      ]),
    );
  }

  /// Unlocks security [level] (odd sub-function, 0x27): requests a seed, computes
  /// the key with [computeKey] and sends it. An all-zero seed means the level is
  /// already unlocked and no key is sent. No OEM algorithms are included.
  ///
  /// **Warning:** unlocks protected ECU functions. Repeated invalid keys can lock
  /// the ECU for a delay period. Requires `allowWrites: true`.
  ///
  /// ```dart
  /// await uds.securityAccess(level: 0x01, computeKey: myOemSeedKey);
  /// ```
  Future<void> securityAccess({
    required int level,
    required SeedKeyFunction computeKey,
  }) async {
    _requireWrites('securityAccess');
    if (level < 1 || level > 0x7D || level.isEven) {
      throw ArgumentError.value(
        level,
        'level',
        'must be an odd value 0x01-0x7D',
      );
    }
    final seedResponse = await request(Uint8List.fromList([0x27, level]));
    if (seedResponse.length < 2 || seedResponse[1] != level) {
      throw CanException('Unexpected security access seed response');
    }
    final seed = seedResponse.sublist(2);
    if (seed.every((b) => b == 0)) return;
    final key = await computeKey(seed, level);
    await request(Uint8List.fromList([0x27, level + 1, ...key]));
  }

  /// Stops the keep-alive and the ISO-TP channel.
  ///
  /// ```dart
  /// await uds.close();
  /// ```
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    stopTesterPresent();
    await _channel.close();
  }

  Future<Uint8List> _exchange(Uint8List payload) async {
    final sid = payload[0];
    var deadline = clock.now().add(p2);
    var pending = 0;
    var response = await _channel.request(payload, timeout: p2);
    while (true) {
      if (response.length >= 3 && response[0] == 0x7F && response[1] == sid) {
        if (response[2] != 0x78) {
          throw UdsNegativeResponseException(sid, response[2]);
        }
        if (++pending > maxResponsePending) {
          throw CanTimeoutException(
            'ECU answered "response pending" more than $maxResponsePending times',
          );
        }
        deadline = clock.now().add(p2Star);
      } else if (response.isNotEmpty && response[0] == sid + 0x40) {
        return response;
      }
      // Wait again: after 0x78 with a fresh P2*, otherwise (an unrelated message such
      // as a late answer to an earlier request) only for what is left of the deadline.
      final remaining = deadline.difference(clock.now());
      if (remaining <= Duration.zero) {
        throw CanTimeoutException(
          'No UDS response to service 0x${sid.toRadixString(16)}',
        );
      }
      response = await _channel.receive(timeout: remaining);
    }
  }

  void _requireWrites(String what) {
    _checkOpen();
    if (!allowWrites) {
      throw CanWriteNotAllowedException(
        '$what changes ECU state; create UdsClient(allowWrites: true)',
      );
    }
  }

  void _checkOpen() {
    if (_closed) throw CanBusClosedException('UdsClient closed');
  }

  static void _checkDid(int did) {
    if (did < 0 || did > 0xFFFF) {
      throw ArgumentError.value(did, 'did', 'must be 0-0xFFFF');
    }
  }

  static void _checkByte(int v, String name) {
    if (v < 0 || v > 0xFF) throw ArgumentError.value(v, name, 'must be 0-255');
  }
}
