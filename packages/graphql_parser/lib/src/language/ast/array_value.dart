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
  FileSpan get span {
    var out = values.fold<FileSpan?>(
      lBracketToken.span,
      (o, v) => o!.expand(v.span!),
    )!;
    return out.expand(rBracketToken.span!);
  }

  @override
  List computeValue(Map<String, dynamic> variables) {
    return values.map((v) => v.computeValue(variables)).toList();
  }
}
