import 'package:meta/meta.dart';

import 'dbc_exception.dart';

/// Token kinds.
@internal
enum DbcTokenType {
  /// Identifier or keyword.
  identifier,

  /// Integer or decimal number, optionally signed.
  number,

  /// Quoted string, unescaped.
  string,

  /// One of `: | @ ( ) [ ] , ; + -`.
  punct,

  /// End of input.
  eof,
}

/// A token with its position.
@internal
final class DbcToken {
  /// Creates a token.
  const DbcToken(
    this.type,
    this.text,
    this.line,
    this.column, {
    required this.startsLine,
  });

  /// Kind.
  final DbcTokenType type;

  /// Text (unescaped content for strings).
  final String text;

  /// 1-based line.
  final int line;

  /// 1-based column.
  final int column;

  /// Whether this is the first token on its line.
  final bool startsLine;

  @override
  String toString() => '$type "$text" at $line:$column';
}

/// Splits DBC text into tokens. `//` comments are skipped. The `NS_` symbol block
/// (whose indented entries look like keywords) is skipped as a whole.
@internal
List<DbcToken> tokenizeDbc(String input) {
  final text = _blankNamespaceBlock(input);
  final tokens = <DbcToken>[];
  var i = 0;
  var line = 1;
  var lineStart = 0;
  var lastTokenLine = 0;

  DbcToken make(
    DbcTokenType t,
    String s,
    int startIndex,
    int startLine,
    int startCol,
  ) {
    final starts = startLine != lastTokenLine;
    lastTokenLine = startLine;
    return DbcToken(t, s, startLine, startCol, startsLine: starts);
  }

  bool isDigit(int c) => c >= 0x30 && c <= 0x39;
  bool isIdentStart(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F;
  bool isIdent(int c) => isIdentStart(c) || isDigit(c);

  while (i < text.length) {
    final c = text.codeUnitAt(i);
    if (c == 0x0A) {
      line++;
      i++;
      lineStart = i;
      continue;
    }
    if (c == 0x20 || c == 0x09 || c == 0x0D) {
      i++;
      continue;
    }
    final col = i - lineStart + 1;
    if (c == 0x2F && i + 1 < text.length && text.codeUnitAt(i + 1) == 0x2F) {
      while (i < text.length && text.codeUnitAt(i) != 0x0A) {
        i++;
      }
      continue;
    }
    if (c == 0x22) {
      final startLine = line;
      final sb = StringBuffer();
      i++;
      var closed = false;
      while (i < text.length) {
        final d = text.codeUnitAt(i);
        if (d == 0x5C && i + 1 < text.length) {
          sb.writeCharCode(text.codeUnitAt(i + 1));
          i += 2;
          continue;
        }
        if (d == 0x22) {
          closed = true;
          i++;
          break;
        }
        if (d == 0x0A) {
          line++;
          lineStart = i + 1;
        }
        sb.writeCharCode(d);
        i++;
      }
      if (!closed) {
        throw DbcParseException(
          'Unterminated string',
          line: startLine,
          column: col,
        );
      }
      tokens.add(make(DbcTokenType.string, sb.toString(), i, startLine, col));
      continue;
    }
    final signedNumber =
        (c == 0x2D || c == 0x2B) &&
        i + 1 < text.length &&
        (isDigit(text.codeUnitAt(i + 1)) || text.codeUnitAt(i + 1) == 0x2E);
    if (isDigit(c) ||
        signedNumber ||
        (c == 0x2E && i + 1 < text.length && isDigit(text.codeUnitAt(i + 1)))) {
      final m = _number.matchAsPrefix(text, i);
      if (m != null) {
        tokens.add(make(DbcTokenType.number, m.group(0)!, i, line, col));
        i = m.end;
        continue;
      }
    }
    if (isIdentStart(c)) {
      var j = i + 1;
      while (j < text.length && isIdent(text.codeUnitAt(j))) {
        j++;
      }
      tokens.add(
        make(DbcTokenType.identifier, text.substring(i, j), i, line, col),
      );
      i = j;
      continue;
    }
    if (':|@()[],;+-'.contains(String.fromCharCode(c))) {
      tokens.add(
        make(DbcTokenType.punct, String.fromCharCode(c), i, line, col),
      );
      i++;
      continue;
    }
    throw DbcParseException(
      'Unexpected character "${String.fromCharCode(c)}"',
      line: line,
      column: col,
    );
  }
  tokens.add(
    DbcToken(DbcTokenType.eof, '', line, i - lineStart + 1, startsLine: true),
  );
  return tokens;
}

final _number = RegExp(r'[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?');

/// Replaces the `NS_ :` block with blank lines so line numbers stay correct.
String _blankNamespaceBlock(String input) {
  final lines = input.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (!RegExp(r'^\s*NS_\s*:').hasMatch(lines[i])) continue;
    lines[i] = '';
    for (var j = i + 1; j < lines.length; j++) {
      final l = lines[j];
      if (l.trim().isEmpty || l.startsWith(' ') || l.startsWith('\t')) {
        lines[j] = '';
      } else {
        break;
      }
    }
    break;
  }
  return lines.join('\n');
}
