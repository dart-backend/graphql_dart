import 'package:string_scanner/string_scanner.dart';

import 'syntax_error.dart';
import 'token.dart';
import 'token_type.dart';

final RegExp _comment = RegExp(r'#[^\n]*');
final RegExp _whitespace = RegExp('[ \t\n\r]+');
// final RegExp _boolean = RegExp(r'true|false');
// No leading zeros, and a number cannot run straight into a digit, "." or name.
final RegExp _number = RegExp(
  r'-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?(?![0-9._A-Za-z])',
);
const Pattern _string = _Scanned(_endOfString);
const Pattern _blockString = _Scanned(_endOfBlockString);
final RegExp _name = RegExp(r'[_A-Za-z][_0-9A-Za-z]*');

final Map<Pattern, TokenType> _patterns = {
  '@': TokenType.ARROBA,
  ':': TokenType.COLON,
  r'$': TokenType.DOLLAR,
  '...': TokenType.ELLIPSIS,
  '=': TokenType.EQUALS,
  '!': TokenType.EXCLAMATION,
  '{': TokenType.LBRACE,
  '}': TokenType.RBRACE,
  '[': TokenType.LBRACKET,
  ']': TokenType.RBRACKET,
  '(': TokenType.LPAREN,
  ')': TokenType.RPAREN,
  // 'fragment': TokenType.FRAGMENT,
  // 'mutation': TokenType.MUTATION,
  // 'subscription': TokenType.SUBSCRIPTION,
  // 'on': TokenType.ON,
  // 'query': TokenType.QUERY,
  // 'null': TokenType.NULL,
  // _boolean: TokenType.BOOLEAN,
  _number: TokenType.NUMBER,
  _string: TokenType.STRING,
  _blockString: TokenType.BLOCK_STRING,
  _name: TokenType.NAME,
};

/// Splits [text] into the tokens a `Parser` reads.
///
/// White space, comments and commas are skipped. [sourceUrl], a [Uri] or
/// [String], names the source in error locations. Throws a [SyntaxError] on
/// text that is not a token, such as an unterminated string.
List<Token> scan(String text, {sourceUrl}) {
  var out = <Token>[];
  var scanner = SpanScanner(text, sourceUrl: sourceUrl);

  while (!scanner.isDone) {
    var potential = <Token>[];

    if (scanner.scan(_comment) ||
        scanner.scan(_whitespace) ||
        scanner.scan(',') ||
        scanner.scan('\ufeff')) {
      continue;
    }

    for (var pattern in _patterns.keys) {
      if (scanner.matches(pattern)) {
        var pat = _patterns[pattern];
        var scan = scanner.lastMatch?[0];
        if (pat != null && scan != null) {
          potential.add(Token(pat, scan, scanner.lastSpan));
        }
      }
    }

    if (potential.isEmpty) {
      var start = scanner.state;
      var ch = String.fromCharCode(scanner.readChar());
      if (ch == '"') {
        // A `""` just before was read as an empty string: of a `"""` not closed.
        var empty = out.lastOrNull;
        if (empty != null &&
            empty.text == '""' &&
            empty.span?.end.offset == start.position) {
          throw SyntaxError(
            'Unterminated block string.',
            empty.span!.expand(scanner.spanFrom(start)),
          );
        }
        throw SyntaxError(_stringError(scanner.rest), scanner.spanFrom(start));
      }
      throw SyntaxError("Unexpected token '$ch'.", scanner.emptySpan);
    } else {
      // Choose longest token
      potential.sort((a, b) => b.text.length.compareTo(a.text.length));
      var chosen = potential.first;
      out.add(chosen);
      scanner.scan(chosen.text);
    }
  }

  return out;
}

/// Why a string, of which [rest] follows the opening quote, could not be read.
///
/// A `"..."` string ends on its line, so one closed on it has an invalid
/// escape or character, and one that is not, no end.
String _stringError(String rest) {
  for (var i = 0; i < rest.length; i++) {
    var c = rest[i];
    if (c == '\n' || c == '\r') break;
    if (c == '\\') {
      i++;
    } else if (c == '"') {
      return 'Invalid escape sequence or character in string.';
    }
  }
  return 'Unterminated string.';
}

/// Matches the text up to the end that [_endOf] finds, or nothing if that is
/// `null`. A [RegExp] would overflow the stack on a long string.
class _Scanned implements Pattern {
  const _Scanned(this._endOf);

  final int? Function(String text, int start) _endOf;

  @override
  Match? matchAsPrefix(String string, [int start = 0]) {
    var end = _endOf(string, start);
    if (end == null) return null;
    return string.substring(start, end).matchAsPrefix(string, start);
  }

  @override
  Iterable<Match> allMatches(String string, [int start = 0]) sync* {
    while (start < string.length) {
      var match = matchAsPrefix(string, start);
      if (match != null) yield match;
      start = match?.end ?? start + 1;
    }
  }
}

const _quote = 0x22, _backslash = 0x5C;
final RegExp _escape = RegExp(r'\\(["\\/bfnrt]|u[0-9a-fA-F]{4})');

/// The end of the `"..."` string at [start] of [text], or `null` if there is
/// none. It cannot hold a line break or other control character except a tab.
int? _endOfString(String text, int start) {
  if (!text.startsWith('"', start)) return null;
  var i = start + 1;
  while (i < text.length) {
    var c = text.codeUnitAt(i);
    if (c == _quote) return i + 1;
    if (c == _backslash) {
      var escape = _escape.matchAsPrefix(text, i);
      if (escape == null) return null;
      i = escape.end;
    } else if (c < 0x20 && c != 0x09) {
      return null;
    } else {
      i++;
    }
  }
  return null;
}

/// The end of the block string at [start] of [text], or `null` if there is
/// none. It holds any characters; an escaped `\"""` does not close it.
int? _endOfBlockString(String text, int start) {
  if (!text.startsWith('"""', start)) return null;
  var i = start + 3;
  while (true) {
    var end = text.indexOf('"""', i);
    if (end < 0) return null;
    if (end == i || text.codeUnitAt(end - 1) != _backslash) return end + 3;
    i = end + 3;
  }
}
