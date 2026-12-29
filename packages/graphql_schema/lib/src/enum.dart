part of 'schema.dart';

/// Shorthand for building a [GraphQLEnumType].
GraphQLEnumType enumType<Value>(
  String name,
  Map<String, Value> values, {
  String? description,
}) {
  return GraphQLEnumType<Value>(name, [
    for (var e in values.entries) GraphQLEnumValue(e.key, e.value),
  ], description: description);
}

/// Shorthand for building a [GraphQLEnumType] where all the possible values
/// are mapped to Dart strings.
///
/// Set [inDeclarationOrder] if [values] are those of a Dart enum, in the same
/// order, so that resolvers can return an index of that enum.
GraphQLEnumType<String> enumTypeFromStrings(
  String name,
  List<String> values, {
  String? description,
  bool inDeclarationOrder = false,
}) {
  return GraphQLEnumType<String>(
    name,
    values.map((s) => GraphQLEnumValue(s, s)).toList(),
    description: description,
    inDeclarationOrder: inDeclarationOrder,
  );
}

/// A [GraphQLType] with only a predetermined number of possible values.
///
/// Though these are serialized as strings, they carry special meaning with a type system.
class GraphQLEnumType<Value> extends GraphQLScalarType<Value, String> {
  /// The name of this enum type.
  @override
  final String name;

  /// The defined set of possible values for this type.
  ///
  /// No other values will be accepted than the ones you define.
  final List<GraphQLEnumValue<Value>> values;

  /// A description of this enum type, for tools like GraphiQL.
  @override
  final String? description;

  /// Whether [values] are those of a Dart enum, in the same order.
  ///
  /// A resolver can then return the index of a value, as in a model serialized
  /// to a map. Without it, that works only if the [values] hold Dart [Enum]s.
  final bool inDeclarationOrder;

  /// Creates an enum type of [values].
  GraphQLEnumType(
    this.name,
    this.values, {
    this.description,
    this.inDeclarationOrder = false,
  });

  /// The name of [value], a Dart value or already a name.
  @override
  String serialize(Value value) {
    var found =
        values.firstWhereOrNull((v) => v.value == value)?.name ??
        _nameOfDartEnum(value) ??
        values.firstWhereOrNull((v) => v.name == value)?.name;
    if (found == null) {
      throw StateError('"$value" is not a value of the enum "$name".');
    }
    return found;
  }

  /// Converts a Dart value, or the index of a Dart enum's value, to its name; a
  /// value that is already a name is returned unchanged, and anything else as
  /// `null`.
  @override
  String? convert(value) =>
      values.firstWhereOrNull((v) => v.value == value)?.name ??
      _nameOfDartEnum(value) ??
      _nameOfIndex(value) ??
      (value is String ? value : null);

  /// The name of a Dart [Enum] value that one of [values] is named after, as
  /// in a model serialized to a map, which keeps its enum values as they are.
  String? _nameOfDartEnum(Object? value) =>
      value is Enum && values.any((v) => v.name == value.name)
      ? value.name
      : null;

  /// The name of the value at the index [index], as in a model serialized by
  /// `angel3_serialize_generator` 10.1.0 or later, which writes an enum value
  /// as its index.
  ///
  /// It is the index of a Dart [Enum] value, or the position among [values]
  /// if they are [inDeclarationOrder], as those of a generated type.
  String? _nameOfIndex(Object? index) {
    if (index is! int || index < 0) return null;
    for (var v in values) {
      if (v.value case Enum e when e.index == index) return v.name;
    }
    return inDeclarationOrder && index < values.length
        ? values[index].name
        : null;
  }

  @override
  Value deserialize(String serialized) {
    return values.firstWhere((v) => v.name == serialized).value;
  }

  /// Accepts only a value's name. Resolver output holding a Dart value is
  /// passed through [convert] first.
  @override
  ValidationResult<String> validate(String key, input) {
    if (input is! String || !values.any((v) => v.name == input)) {
      return ValidationResult<String>._failure([
        '"$input" is not a valid value for the enum "$name".',
      ]);
    }

    return ValidationResult<String>._ok(input);
  }

  @override
  bool operator ==(other) =>
      other is GraphQLEnumType &&
      other.name == name &&
      other.description == description &&
      const ListEquality<GraphQLEnumValue>().equals(other.values, values);

  @override
  int get hashCode => hash3(
    name,
    description,
    const ListEquality<GraphQLEnumValue>().hash(values),
  );

  @override
  GraphQLType<Value, String> coerceToInputObject() => this;
}

/// A known value of a [GraphQLEnumType].
///
/// In practice, you might not directly call this constructor very often.
class GraphQLEnumValue<Value> {
  /// The name of this value.
  final String name;

  /// The Dart value associated with enum values bearing the given [name].
  final Value value;

  /// An optional description of this value; useful for tools like GraphiQL.
  final String? description;

  /// The reason, if any, that this value was deprecated, if it indeed is deprecated.
  final String? deprecationReason;

  /// Creates a value named [name], which stands for the Dart [value].
  GraphQLEnumValue(
    this.name,
    this.value, {
    this.description,
    this.deprecationReason,
  });

  /// Returns `true` if this value has a [deprecationReason].
  bool get isDeprecated => deprecationReason != null;

  @override
  bool operator ==(other) =>
      other is GraphQLEnumValue &&
      other.name == name &&
      other.value == value &&
      other.description == description &&
      other.deprecationReason == deprecationReason;

  @override
  int get hashCode => hash4(name, value, description, deprecationReason);
}
