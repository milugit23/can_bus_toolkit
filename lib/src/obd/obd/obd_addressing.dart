/// OBD-II addressing on CAN (ISO 15765-4).
///
/// ```dart
/// final obd = ObdClient(bus, addressing: ObdAddressing.extended29Bit);
/// ```
enum ObdAddressing {
  /// 11-bit: functional request 0x7DF, responses 0x7E8-0x7EF, physical request IDs
  /// 0x7E0-0x7E7 (response ID - 8).
  standard11Bit,

  /// 29-bit: functional request 0x18DB33F1, responses 0x18DAF1xx from ECU address xx,
  /// physical requests to 0x18DAxxF1.
  extended29Bit;

  /// Functional request ID.
  ///
  /// ```dart
  /// ObdAddressing.standard11Bit.functionalRequestId; // 0x7DF
  /// ```
  int get functionalRequestId => this == standard11Bit ? 0x7DF : 0x18DB33F1;

  /// Whether IDs are 29-bit.
  bool get isExtended => this == extended29Bit;

  /// Whether [id] is an ECU response ID for this addressing.
  ///
  /// ```dart
  /// ObdAddressing.standard11Bit.isResponseId(0x7E9); // true
  /// ```
  bool isResponseId(int id) => this == standard11Bit
      ? id >= 0x7E8 && id <= 0x7EF
      : (id & 0x1FFFFF00) == 0x18DAF100;

  /// Physical request ID of the ECU that responds on [responseId] (where flow
  /// control is sent).
  ///
  /// ```dart
  /// ObdAddressing.standard11Bit.physicalRequestId(0x7E8);         // 0x7E0
  /// ObdAddressing.extended29Bit.physicalRequestId(0x18DAF110);    // 0x18DA10F1
  /// ```
  int physicalRequestId(int responseId) => this == standard11Bit
      ? responseId - 8
      : 0x18DA00F1 | ((responseId & 0xFF) << 8);
}
