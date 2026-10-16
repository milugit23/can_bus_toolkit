import 'dart:async';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

import '../core/exceptions.dart';
import 'generated/can_bus_toolkit_api.g.dart' as api;
import 'usb_can_device.dart';
import 'usb_platform.dart';

/// [UsbPlatform] backed by the generated Pigeon API.
@internal
final class PigeonUsbPlatform implements UsbPlatform {
  /// Creates the platform. Parameters exist for tests.
  PigeonUsbPlatform({
    api.CanUsbHostApi? hostApi,
    Stream<api.DeviceEventMsg> Function()? deviceEventSource,
  }) : _host = hostApi ?? api.CanUsbHostApi(),
       _deviceEventSource = deviceEventSource ?? api.deviceEvents;

  final api.CanUsbHostApi _host;
  final Stream<api.DeviceEventMsg> Function() _deviceEventSource;
  Stream<UsbDeviceEvent>? _deviceEvents;

  @override
  Future<List<UsbCanDevice>> listDevices() => guardPlatform(
    () async => (await _host.listDevices()).map(deviceFromMsg).toList(),
  );

  @override
  Stream<UsbDeviceEvent> get deviceEvents =>
      _deviceEvents ??= _deviceEventSource()
          .map(
            (m) => UsbDeviceEvent(_eventType(m.type), deviceFromMsg(m.device)),
          )
          .transform(mapStreamErrors())
          .asBroadcastStream();

  @override
  Future<bool> hasPermission(String deviceName) =>
      guardPlatform(() => _host.hasPermission(deviceName));

  @override
  Future<bool> requestPermission(String deviceName) =>
      guardPlatform(() => _host.requestPermission(deviceName));

  @override
  Future<void> registerDevice(
    int vendorId,
    int productId,
    CanAdapterType type,
    String name,
  ) => guardPlatform(
    () =>
        _host.registerDevice(vendorId, productId, adapterTypeToMsg(type), name),
  );

  static UsbDeviceEventType _eventType(api.DeviceEventTypeMsg t) => switch (t) {
    api.DeviceEventTypeMsg.attached => UsbDeviceEventType.attached,
    api.DeviceEventTypeMsg.detached => UsbDeviceEventType.detached,
    api.DeviceEventTypeMsg.permissionGranted =>
      UsbDeviceEventType.permissionGranted,
    api.DeviceEventTypeMsg.permissionDenied =>
      UsbDeviceEventType.permissionDenied,
  };
}

/// Converts a Pigeon device message.
@internal
UsbCanDevice deviceFromMsg(api.UsbDeviceMsg m) => UsbCanDevice(
  deviceName: m.deviceName,
  vendorId: m.vendorId,
  productId: m.productId,
  manufacturerName: m.manufacturerName,
  productName: m.productName,
  serialNumber: m.serialNumber,
  adapterType: switch (m.adapterType) {
    api.AdapterTypeMsg.pcanUsb => CanAdapterType.pcanUsb,
    api.AdapterTypeMsg.slcan => CanAdapterType.slcan,
    api.AdapterTypeMsg.gsUsb => CanAdapterType.gsUsb,
  },
  displayName: m.displayName,
  hasPermission: m.hasPermission,
);

/// Converts an adapter type to its Pigeon message.
@internal
api.AdapterTypeMsg adapterTypeToMsg(CanAdapterType t) => switch (t) {
  CanAdapterType.pcanUsb => api.AdapterTypeMsg.pcanUsb,
  CanAdapterType.slcan => api.AdapterTypeMsg.slcan,
  CanAdapterType.gsUsb => api.AdapterTypeMsg.gsUsb,
};

/// Maps a native error to the public exception type.
@internal
CanException exceptionFromPlatform(PlatformException e) {
  final message = e.message ?? e.code;
  return switch (e.code) {
    'permissionDenied' => CanPermissionDeniedException(message, cause: e),
    'disconnected' => CanDeviceDisconnectedException(message, cause: e),
    'timeout' => CanTimeoutException(message, cause: e),
    'config' || 'unsupported' => CanConfigException(message, cause: e),
    'closed' => CanBusClosedException(message, cause: e),
    _ => CanException(message, cause: e),
  };
}

/// Runs [call] and converts [PlatformException]s with [exceptionFromPlatform].
@internal
Future<T> guardPlatform<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on PlatformException catch (e) {
    throw exceptionFromPlatform(e);
  }
}

/// Stream transformer that converts [PlatformException] errors.
@internal
StreamTransformer<T, T> mapStreamErrors<T>() =>
    StreamTransformer<T, T>.fromHandlers(
      handleError: (error, stack, sink) => sink.addError(
        error is PlatformException ? exceptionFromPlatform(error) : error,
        stack,
      ),
    );
