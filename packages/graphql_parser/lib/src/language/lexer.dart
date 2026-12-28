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
// A string cannot hold a line break or other control character except a tab.
final RegExp _string = RegExp(
  r'"((\\(["\\/bfnrt]|(u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])))|([^"\\\x00-\x08\x0A-\x1F]))*"',
);
// Any characters up to the closing quotes; an escaped \""" does not close it.
final RegExp _blockString = RegExp(r'"""(\\"""|(?!""")[\s\S])*"""');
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
