import 'node.dart';

import 'package:source_span/source_span.dart';

import 'type_name.dart';

/// The type a fragment applies to, as in `on Type`.
class TypeConditionContext extends Node {
  /// The name of the type.
  final TypeNameContext typeName;

  /// Creates a condition on the type named [typeName].
  TypeConditionContext(this.typeName);

  @override
  FileSpan? get span => typeName.span;
}
