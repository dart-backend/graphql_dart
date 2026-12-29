import 'input_value.dart';

/// Use [InputValueContext] instead. This class remains solely for backwards compatibility.
@Deprecated("Use [InputValueContext]")
abstract class ValueContext<T> extends InputValueContext<T> {
  /// Return a constant value.
  T get value;

  @override
  T computeValue(Map<String, dynamic> variables) => value;
}
