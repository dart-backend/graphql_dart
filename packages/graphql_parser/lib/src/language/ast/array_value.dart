import 'package:source_span/source_span.dart';

import '../token.dart';
import 'input_value.dart';

/// A GraphQL list value literal.
class ListValueContext extends InputValueContext {
  /// The source tokens.
  final Token lBracketToken, rBracketToken;

  /// The child values.
  final List<InputValueContext> values = [];

  /// Creates this node from its tokens and child nodes.
  ListValueContext(this.lBracketToken, this.rBracketToken);

  /// Use [lBracketToken] instead.
  @Deprecated('Use [lBracketToken]')
  Token get LBRACKET => lBracketToken;

  /// Use [rBracketToken] instead.
  @Deprecated('Use [rBracketToken]')
  Token get RBRACKET => rBracketToken;

  @override
  // Not of what is in between, which would be walked at each level.
  FileSpan get span => lBracketToken.span!.expand(rBracketToken.span!);

  @override
  List computeValue(Map<String, dynamic> variables) {
    return values.map((v) => v.computeValue(variables)).toList();
  }
}
