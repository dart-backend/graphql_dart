import 'field.dart';
import 'fragment_spread.dart';
import 'inline_fragment.dart';
import 'node.dart';

import 'package:source_span/source_span.dart';

/// One selection of a `SelectionSetContext`: exactly one of [field],
/// [fragmentSpread] and [inlineFragment] is set.
class SelectionContext extends Node {
  /// The field selected, if this is a field.
  final FieldContext? field;

  /// The fragment spread, such as `...Name`, if this is one.
  final FragmentSpreadContext? fragmentSpread;

  /// The inline fragment, such as `... on Type { }`, if this is one.
  final InlineFragmentContext? inlineFragment;

  /// Creates a selection of a field, a fragment spread or an inline fragment.
  SelectionContext(this.field, [this.fragmentSpread, this.inlineFragment]) {
    assert(field != null || fragmentSpread != null || inlineFragment != null);
  }

  @override
  FileSpan? get span =>
      field?.span ?? fragmentSpread?.span ?? inlineFragment?.span;
}
