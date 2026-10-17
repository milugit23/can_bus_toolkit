/// USB OTG transport for Android: PEAK PCAN-USB (tested), SLCAN/CANable and
/// gs_usb/candleLight (experimental).
///
/// ```dart
/// import 'package:can_bus_toolkit/usb.dart';
///
/// final devices = await CanUsb.listDevices();
/// ```
library;

export 'src/usb/adapter_capabilities.dart' show CanAdapterCapabilities;
export 'src/usb/can_usb.dart' show CanUsb;
export 'src/usb/usb_can_device.dart'
    show CanAdapterType, UsbCanDevice, UsbDeviceEvent, UsbDeviceEventType;
