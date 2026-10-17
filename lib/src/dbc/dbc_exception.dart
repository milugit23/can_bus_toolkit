/// A DBC file could not be parsed.
///
/// ```dart
/// try {
///   DbcDatabase.parse(text);
/// } on DbcParseException catch (e) {
///   print('line ${e.line}, column ${e.column}: ${e.message}');
/// }
/// ```
class DbcParseException extends FormatException {
  /// Creates the exception for a position in the file (1-based).
  ///
  /// ```dart
  /// throw DbcParseException('expected ":"', line: 12, column: 30);
  /// ```
  DbcParseException(String message, {required this.line, required this.column})
    : super('Line $line, column $column: $message');

  /// 1-based line number.
  final int line;

  /// 1-based column number.
  final int column;
}
