import 'dart:async';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/src/usb/frame_batch_codec.dart';
import 'package:can_bus_toolkit/src/usb/generated/can_bus_toolkit_api.g.dart'
    as api;
import 'package:can_bus_toolkit/src/usb/pigeon_usb_platform.dart';
import 'package:can_bus_toolkit/src/usb/usb_platform.dart';
import 'package:can_bus_toolkit/usb.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHost extends api.CanUsbHostApi {
  List<api.UsbDeviceMsg> devices = [];
  PlatformException? error;
  final calls = <String>[];

  Future<T> _answer<T>(String call, T value) async {
    calls.add(call);
    if (error != null) throw error!;
    return value;
  }

  @override
  Future<List<api.UsbDeviceMsg>> listDevices() => _answer('list', devices);

  @override
  Future<bool> hasPermission(String deviceName) =>
      _answer('has:$deviceName', true);

  @override
  Future<bool> requestPermission(String deviceName) =>
      _answer('request:$deviceName', false);

  api.CanConfigMsg? openedConfig;
  api.FrameMsg? lastFrame;
  int? lastPeriodMicros;
  List<api.FilterMsg>? lastFilters;
  api.BackgroundLoggingRequestMsg? loggingRequest;
  api.BackgroundLoggingStatusMsg loggingStatus = api.BackgroundLoggingStatusMsg(
    isRunning: false,
    framesWritten: 0,
  );

  @override
  Future<api.OpenResultMsg> open(
    String deviceName,
    api.CanConfigMsg config,
    bool autoReconnect,
  ) {
    openedConfig = config;
    return _answer(
      'open:$deviceName:$autoReconnect',
      api.OpenResultMsg(
        busId: 7,
        capabilities: api.CapabilitiesMsg(
          listenOnly: true,
          loopback: false,
          errorCounters: true,
          hardwareTimestamps: false,
          busState: true,
          bitrates: [500000, 250000, 33333],
          isExperimental: true,
        ),
      ),
    );
  }

  @override
  Future<void> close(int busId) => _answer('close:$busId', null);

  @override
  Future<void> send(int busId, api.FrameMsg frame) {
    lastFrame = frame;
    return _answer('send:$busId', null);
  }

  @override
  Future<int> startPeriodic(int busId, api.FrameMsg frame, int periodMicros) {
    lastFrame = frame;
    lastPeriodMicros = periodMicros;
    return _answer('periodic:$busId', 42);
  }

  @override
  Future<void> stopPeriodic(int busId, int taskId) =>
      _answer('stopPeriodic:$busId:$taskId', null);

  @override
  Future<void> setFilters(int busId, List<api.FilterMsg> filters) {
    lastFilters = filters;
    return _answer('filters:$busId', null);
  }

  @override
  Future<String> startBackgroundLogging(
    api.BackgroundLoggingRequestMsg request,
  ) {
    loggingRequest = request;
    return _answer('startLogging', '/logs/a.log');
  }

  @override
  Future<String?> stopBackgroundLogging() => _answer('stopLogging', null);

  @override
  Future<api.BackgroundLoggingStatusMsg> backgroundLoggingStatus() =>
      _answer('status', loggingStatus);

  @override
  Future<String> logDirectory() => _answer('dir', '/logs');

  @override
  Future<void> registerDevice(
    int vendorId,
    int productId,
    api.AdapterTypeMsg type,
    String name,
  ) => _answer('register:$vendorId:$productId:${type.name}:$name', null);
}

api.UsbDeviceMsg _msg({api.AdapterTypeMsg type = api.AdapterTypeMsg.pcanUsb}) =>
    api.UsbDeviceMsg(
      deviceName: '/dev/bus/usb/001/002',
      vendorId: 0x0C72,
      productId: 0x000C,
      manufacturerName: 'PEAK-System',
      productName: 'PCAN-USB',
      serialNumber: 'S1',
      adapterType: type,
      displayName: 'PEAK PCAN-USB',
      hasPermission: true,
    );

void main() {
  late _FakeHost host;
  late StreamController<api.DeviceEventMsg> events;
  late PigeonUsbPlatform platform;
  late StreamController<api.FrameBatchMsg> batches;
  late StreamController<api.BusStateEventMsg> states;
  late StreamController<api.StatisticsMsg> stats;

  setUp(() {
    host = _FakeHost();
    events = StreamController.broadcast();
    batches = StreamController.broadcast();
    states = StreamController.broadcast();
    stats = StreamController.broadcast();
    platform = PigeonUsbPlatform(
      hostApi: host,
      deviceEventSource: () => events.stream,
      frameBatchSource: () => batches.stream,
      busStateSource: () => states.stream,
      statisticsSource: () => stats.stream,
    );
  });

  group('bus calls', () {
    test('open maps config and capabilities', () async {
      final r = await platform.open(
        '/dev/x',
        const CanConfig(bitrate: CanBitrate.k250, listenOnly: true),
        autoReconnect: true,
      );
      expect(r.busId, 7);
      expect(host.openedConfig!.bitrate, 250000);
      expect(host.openedConfig!.listenOnly, isTrue);
      expect(host.openedConfig!.loopback, isFalse);
      expect(r.capabilities.bitrates, {CanBitrate.k500, CanBitrate.k250});
      expect(r.capabilities.hardwareTimestamps, isFalse);
      expect(r.capabilities.isExperimental, isTrue);
      expect(host.calls.single, 'open:/dev/x:true');
    });

    test('send, periodic, filters and close', () async {
      await platform.send(7, CanFrame.extended(0x18DB33F1, [2, 1, 0]));
      expect(host.lastFrame!.id, 0x18DB33F1);
      expect(host.lastFrame!.isExtended, isTrue);
      expect(host.lastFrame!.data, [2, 1, 0]);
      expect(host.lastFrame!.dlc, 3);
      expect(
        await platform.startPeriodic(
          7,
          CanFrame.remote(0x10, dlc: 4),
          const Duration(milliseconds: 20),
        ),
        42,
      );
      expect(host.lastPeriodMicros, 20000);
      expect(host.lastFrame!.isRtr, isTrue);
      expect(host.lastFrame!.dlc, 4);
      await platform.stopPeriodic(7, 42);
      await platform.setFilters(7, [
        const CanFilter(id: 0x18DAF100, mask: 0x1FFFFF00, isExtended: true),
      ]);
      expect(host.lastFilters!.single.mask, 0x1FFFFF00);
      expect(host.lastFilters!.single.isExtended, isTrue);
      await platform.close(7);
      expect(host.calls, [
        'send:7',
        'periodic:7',
        'stopPeriodic:7:42',
        'filters:7',
        'close:7',
      ]);
      host.error = PlatformException(code: 'closed');
      await expectLater(
        platform.send(7, CanFrame.standard(1, [])),
        throwsA(isA<CanBusClosedException>()),
      );
    });

    test('background logging calls', () async {
      expect(
        await platform.startBackgroundLogging((
          deviceName: '/dev/x',
          config: const CanConfig(),
          filters: [const CanFilter.exact(0x7E8)],
          fileName: 'a.log',
          notificationTitle: 'T',
        )),
        '/logs/a.log',
      );
      final r = host.loggingRequest!;
      expect(r.deviceName, '/dev/x');
      expect(r.fileName, 'a.log');
      expect(r.notificationTitle, 'T');
      expect(r.filters.single.id, 0x7E8);
      expect(r.config.bitrate, 500000);
      expect(await platform.stopBackgroundLogging(), isNull);
      expect(await platform.logDirectory(), '/logs');
      expect(
        await platform.backgroundLoggingStatus(),
        const BackgroundLoggingStatus(isRunning: false, framesWritten: 0),
      );
      host.loggingStatus = api.BackgroundLoggingStatusMsg(
        isRunning: true,
        framesWritten: 9,
        filePath: '/logs/a.log',
        startedAtEpochMs: 1767225600000,
      );
      final status = await platform.backgroundLoggingStatus();
      expect(status.isRunning, isTrue);
      expect(status.framesWritten, 9);
      expect(
        status.startedAt,
        DateTime.fromMillisecondsSinceEpoch(1767225600000),
      );
    });
  });

  group('bus streams', () {
    test('frame batches', () async {
      final got = platform.frameBatches.first;
      expect(identical(platform.frameBatches, platform.frameBatches), isTrue);
      final packed = FrameBatchCodec.encode([CanFrame.standard(1, [])]);
      batches.add(
        api.FrameBatchMsg(busId: 3, packed: packed, count: 1, dropped: 2),
      );
      final b = await got;
      expect((b.busId, b.count, b.dropped), (3, 1, 2));
    });

    test('states for every enum value, with and without counters', () async {
      final got = platform.busStates
          .take(api.BusStateMsg.values.length + 1)
          .toList();
      for (final s in api.BusStateMsg.values) {
        states.add(api.BusStateEventMsg(busId: 1, state: s));
      }
      states.add(
        api.BusStateEventMsg(
          busId: 1,
          state: api.BusStateMsg.errorPassive,
          txErrors: 130,
          rxErrors: 2,
          reason: 'r',
        ),
      );
      final list = await got;
      expect(list.take(6).map((u) => u.status.state), CanBusState.values);
      expect(
        list.last.status.errorCounters,
        const CanErrorCounters(tx: 130, rx: 2),
      );
      expect(list.last.status.reason, 'r');
      expect(
        statusFromMsg(
          api.BusStateEventMsg(
            busId: 1,
            state: api.BusStateMsg.active,
            txErrors: 1,
          ),
        ).errorCounters,
        isNull,
      );
    });

    test('statistics decode per-ID keys', () async {
      final got = platform.statistics.first;
      stats.add(
        api.StatisticsMsg(
          busId: 2,
          intervalMs: 1000,
          framesPerSecond: 3,
          busLoadPercent: 1.5,
          rxFrames: 10,
          txFrames: 4,
          errorFrames: 1,
          dropped: 7,
          perIdKeys: [0x7E8, 0x18DAF110 | (1 << 31), 0x900, 0x123],
          perIdRates: [2.0, 1.0, 5.0],
        ),
      );
      final u = await got;
      expect(u.busId, 2);
      final st = u.statistics;
      expect(st.interval, const Duration(seconds: 1));
      expect(st.perIdRate, {
        CanId.standard(0x7E8): 2.0,
        CanId.extended(0x18DAF110): 1.0,
      });
      expect(
        (st.rxFrames, st.txFrames, st.errorFrames, st.droppedFrames),
        (10, 4, 1, 7),
      );
      expect(st.busLoadPercent, 1.5);
    });
  });

  test('maps device messages', () async {
    host.devices = [
      _msg(),
      _msg(type: api.AdapterTypeMsg.slcan),
      _msg(type: api.AdapterTypeMsg.gsUsb),
    ];
    final devices = await platform.listDevices();
    expect(devices.map((d) => d.adapterType), [
      CanAdapterType.pcanUsb,
      CanAdapterType.slcan,
      CanAdapterType.gsUsb,
    ]);
    final d = devices.first;
    expect(d.vidPid, '0C72:000C');
    expect(d.manufacturerName, 'PEAK-System');
    expect(d.productName, 'PCAN-USB');
    expect(d.serialNumber, 'S1');
    expect(d.hasPermission, isTrue);
  });

  test('forwards permission and registration calls', () async {
    expect(await platform.hasPermission('/dev/x'), isTrue);
    expect(await platform.requestPermission('/dev/x'), isFalse);
    for (final t in CanAdapterType.values) {
      await platform.registerDevice(1, 2, t, 'n');
    }
    expect(host.calls, [
      'has:/dev/x',
      'request:/dev/x',
      'register:1:2:pcanUsb:n',
      'register:1:2:slcan:n',
      'register:1:2:gsUsb:n',
    ]);
  });

  test('maps error codes to exceptions', () async {
    final expected = <String, TypeMatcher<CanException>>{
      'permissionDenied': isA<CanPermissionDeniedException>(),
      'disconnected': isA<CanDeviceDisconnectedException>(),
      'timeout': isA<CanTimeoutException>(),
      'config': isA<CanConfigException>(),
      'unsupported': isA<CanConfigException>(),
      'closed': isA<CanBusClosedException>(),
      'alreadyOpen': isA<CanException>(),
      'io': isA<CanException>(),
    };
    for (final MapEntry(key: code, value: matcher) in expected.entries) {
      host.error = PlatformException(code: code, message: 'm-$code');
      await expectLater(
        platform.listDevices(),
        throwsA(matcher.having((e) => e.message, 'message', 'm-$code')),
        reason: code,
      );
    }
    final e = exceptionFromPlatform(PlatformException(code: 'weird'));
    expect(e.message, 'weird');
    expect(e.cause, isA<PlatformException>());
  });

  test('maps device events and their errors', () async {
    final stream = platform.deviceEvents;
    expect(identical(stream, platform.deviceEvents), isTrue);
    final got = <Object>[];
    final sub = stream.listen(got.add, onError: got.add);
    for (final t in api.DeviceEventTypeMsg.values) {
      events.add(api.DeviceEventMsg(type: t, device: _msg()));
    }
    events.addError(PlatformException(code: 'disconnected'));
    events.addError(StateError('other'));
    await pumpEventQueue();
    expect(
      got.whereType<UsbDeviceEvent>().map((e) => e.type),
      UsbDeviceEventType.values,
    );
    expect(got[4], isA<CanDeviceDisconnectedException>());
    expect(got[5], isA<StateError>());
    await sub.cancel();
  });

  test('default instance is the Pigeon platform', () {
    expect(PigeonUsbPlatform(), isA<UsbPlatform>());
    expect(adapterTypeToMsg(CanAdapterType.slcan), api.AdapterTypeMsg.slcan);
  });
}
