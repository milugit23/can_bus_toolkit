/// Base class for errors from bus, transport, diagnostic and parsing operations in
/// can_bus_toolkit. Invalid arguments (a PID above 0xFF, a negative period) are
/// programming errors and throw [ArgumentError] / [RangeError] as usual in Dart.
///
/// Catch this type to handle every runtime toolkit error in one place:
///
/// ```dart
/// try {
///   await bus.send(CanFrame.standard(0x123, [0x01]));
/// } on CanException catch (e) {
///   print('CAN error: ${e.message}');
/// }
/// ```
class CanException implements Exception {
  /// Creates an exception with a human-readable [message] and an optional [cause].
  ///
  /// ```dart
  /// throw CanException('adapter returned an error');
  /// ```
  CanException(this.message, {this.cause});

  /// Description of what went wrong.
  final String message;

  /// Underlying error, if this exception wraps another one.
  final Object? cause;

  @override
  String toString() {
    final name = runtimeType.toString();
    return cause == null ? '$name: $message' : '$name: $message ($cause)';
  }
}

/// The user or system denied access to a USB device.
///
/// ```dart
/// on CanPermissionDeniedException { showPermissionHint(); }
/// ```
class CanPermissionDeniedException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw CanPermissionDeniedException('USB permission denied');
  /// ```
  CanPermissionDeniedException(super.message, {super.cause});
}

/// The adapter was unplugged or stopped responding.
///
/// ```dart
/// on CanDeviceDisconnectedException { reconnectLater(); }
/// ```
class CanDeviceDisconnectedException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw CanDeviceDisconnectedException('device detached');
  /// ```
  CanDeviceDisconnectedException(super.message, {super.cause});
}

/// An operation did not complete within its time limit.
///
/// ```dart
/// on CanTimeoutException { print('no response from ECU'); }
/// ```
class CanTimeoutException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw CanTimeoutException('no flow control within 1000 ms');
  /// ```
  CanTimeoutException(super.message, {super.cause});
}

/// A frame, filter or bus configuration is invalid or not supported.
///
/// Thrown for out-of-range IDs, more than 8 data bytes, sending on a listen-only bus,
/// or an option the adapter cannot provide.
///
/// ```dart
/// CanFrame.standard(0x800, []); // throws CanConfigException
/// ```
class CanConfigException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw CanConfigException('loopback not supported by this adapter');
  /// ```
  CanConfigException(super.message, {super.cause});
}

/// A method was called on a bus that has already been closed.
///
/// ```dart
/// await bus.close();
/// await bus.send(frame); // throws CanBusClosedException
/// ```
class CanBusClosedException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw CanBusClosedException('bus vcan0 is closed');
  /// ```
  CanBusClosedException(super.message, {super.cause});
}
