import '../token.dart';
import 'node.dart';

import 'package:source_span/source_span.dart';

import 'type.dart';

/// Represents a type that holds a list of another type.
class ListTypeContext extends Node {
  /// The source tokens.
  final Token lBracketToken, rBracketToken;

  /// The inner type.
  final TypeContext innerType;

  /// Creates this node from its tokens and child nodes.
  ListTypeContext(this.lBracketToken, this.innerType, this.rBracketToken);

  @override
  // Not of what is in between, which would be walked at each level.
  FileSpan get span => lBracketToken.span!.expand(rBracketToken.span!);
}
