/// USB OTG transport for Android: PEAK PCAN-USB (primary), SLCAN/CANable and
/// gs_usb/candleLight (experimental).
///
/// ```dart
/// import 'package:can_bus_toolkit/usb.dart';
///
/// final devices = await CanUsb.listDevices();
/// final device = devices.first;
/// if (!await CanUsb.requestPermission(device)) return;
/// final bus = await CanUsb.open(device,
///     config: const CanConfig(bitrate: CanBitrate.k500, listenOnly: true));
/// bus.frames.listen(print);
/// ```
library;

export 'src/usb/adapter_capabilities.dart' show CanAdapterCapabilities;
export 'src/usb/background_logging.dart' show BackgroundLoggingStatus;
export 'src/usb/can_usb.dart' show CanUsb;
export 'src/usb/usb_can_bus.dart' show UsbCanBus;
export 'src/usb/usb_can_device.dart'
    show CanAdapterType, UsbCanDevice, UsbDeviceEvent, UsbDeviceEventType;
