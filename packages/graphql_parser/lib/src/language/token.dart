import 'package:source_span/source_span.dart';

import 'token_type.dart';

/// A lexical token of a GraphQL document, as returned by `scan`.
class Token {
  /// The kind of token.
  final TokenType type;

  /// The source text of the token.
  final String text;

  /// Where the token is in the source.
  FileSpan? span;

  /// Creates a token of [text].
  Token(this.type, this.text, [this.span]);

  @override
  String toString() {
    if (span == null) {
      return "'$text' -> $type";
    } else {
      return "(${span!.start.line}:${span?.start.column}) '$text' -> $type";
    }
  }
}
