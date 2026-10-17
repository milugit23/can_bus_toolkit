import '../core/exceptions.dart';

/// An ISO-TP protocol error: unexpected sequence number, overflow reported by the
/// receiver, or a malformed flow control frame.
///
/// ```dart
/// on IsoTpException catch (e) { print('transport error: ${e.message}'); }
/// ```
class IsoTpException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw IsoTpException('wrong sequence number');
  /// ```
  IsoTpException(super.message, {super.cause});
}

/// An OBD-II request failed or returned data that cannot be decoded.
///
/// ```dart
/// on ObdException catch (e) { print(e.message); }
/// ```
class ObdException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw ObdException('VIN response too short');
  /// ```
  ObdException(super.message, {super.cause});
}

/// A request that changes vehicle or ECU state was made without `allowWrites: true`.
///
/// ```dart
/// final obd = ObdClient(bus); // allowWrites defaults to false
/// await obd.clearDtcs();      // throws CanWriteNotAllowedException
/// ```
class CanWriteNotAllowedException extends CanException {
  /// Creates the exception.
  ///
  /// ```dart
  /// throw CanWriteNotAllowedException('clearDtcs needs allowWrites: true');
  /// ```
  CanWriteNotAllowedException(super.message, {super.cause});
}

/// A UDS (ISO 14229) negative response `7F <service> <NRC>`.
///
/// ```dart
/// try {
///   await uds.readDataByIdentifier(0xF190);
/// } on UdsNegativeResponseException catch (e) {
///   print('${e.nrcName} (0x${e.nrc.toRadixString(16)})');
/// }
/// ```
class UdsNegativeResponseException extends CanException {
  /// Creates the exception for [serviceId] and negative response code [nrc].
  ///
  /// ```dart
  /// throw UdsNegativeResponseException(0x22, 0x31);
  /// ```
  UdsNegativeResponseException(this.serviceId, this.nrc)
    : super(
        'Negative response to service 0x${_hex(serviceId)}: '
        '${udsNrcName(nrc)} (0x${_hex(nrc)})',
      );

  /// Request service identifier that was rejected.
  final int serviceId;

  /// Negative response code.
  final int nrc;

  /// Readable name of [nrc], for example `requestOutOfRange`.
  String get nrcName => udsNrcName(nrc);

  static String _hex(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');
}

/// Readable name of a UDS negative response code (ISO 14229-1 Annex A).
///
/// ```dart
/// udsNrcName(0x78); // 'requestCorrectlyReceivedResponsePending'
/// ```
String udsNrcName(int nrc) => _nrcNames[nrc] ?? 'unknownNrc';

const _nrcNames = <int, String>{
  0x10: 'generalReject',
  0x11: 'serviceNotSupported',
  0x12: 'subFunctionNotSupported',
  0x13: 'incorrectMessageLengthOrInvalidFormat',
  0x14: 'responseTooLong',
  0x21: 'busyRepeatRequest',
  0x22: 'conditionsNotCorrect',
  0x24: 'requestSequenceError',
  0x25: 'noResponseFromSubnetComponent',
  0x26: 'failurePreventsExecutionOfRequestedAction',
  0x31: 'requestOutOfRange',
  0x33: 'securityAccessDenied',
  0x35: 'invalidKey',
  0x36: 'exceedNumberOfAttempts',
  0x37: 'requiredTimeDelayNotExpired',
  0x70: 'uploadDownloadNotAccepted',
  0x71: 'transferDataSuspended',
  0x72: 'generalProgrammingFailure',
  0x73: 'wrongBlockSequenceCounter',
  0x78: 'requestCorrectlyReceivedResponsePending',
  0x7E: 'subFunctionNotSupportedInActiveSession',
  0x7F: 'serviceNotSupportedInActiveSession',
};
