import 'package:source_span/source_span.dart';

import '../../../graphql_parser2.dart';

/// A node of the abstract syntax tree of a GraphQL document.
abstract class Node {
  /// Where this node is in the source, or `null` if it has no location.
  FileSpan? get span;
}

/// A node that can have [directives].
mixin Directives {
  /// Any directives affixed to this node.
  final List<DirectiveContext> directives = [];
}
