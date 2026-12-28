import 'package:source_span/source_span.dart';

/// An error in the syntax of a GraphQL document.
class SyntaxError implements Exception {
  /// What is wrong.
  final String message;

  /// Where the error is in the source.
  final FileSpan? span;

  /// Creates an error at [span].
  SyntaxError(this.message, this.span);

  @override
  String toString() =>
      'Syntax error at ${span?.start.toolString}: $message\n${span?.highlight()}';
}
