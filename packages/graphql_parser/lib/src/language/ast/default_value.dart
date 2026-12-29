import 'package:source_span/source_span.dart';

import '../token.dart';
import 'input_value.dart';
import 'node.dart';

/// The default value to be passed to a `VariableDefinitionContext`.
class DefaultValueContext extends Node {
  /// The source token.
  final Token equalsToken;

  /// The default value of the variable.
  final InputValueContext value;

  /// Creates this node from its tokens and child nodes.
  DefaultValueContext(this.equalsToken, this.value);

  // Use [equalsToken] instead.
  //@deprecated
  //Token? get EQUALS => equalsToken;

  @override
  FileSpan get span => equalsToken.span!.expand(value.span!);
}
