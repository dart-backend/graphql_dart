import 'node.dart';

import 'package:source_span/source_span.dart';

import '../token.dart';

/// The name of a GraphQL type.
class TypeNameContext extends Node {
  /// The source token.
  final Token? nameToken;

  /// Creates this node from its tokens and child nodes.
  TypeNameContext(this.nameToken);

  /// The [String] value of the [nameToken].
  String? get name => nameToken!.text;

  @override
  FileSpan? get span => nameToken!.span;
}
