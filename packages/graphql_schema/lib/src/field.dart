part of 'schema.dart';

/// Typedef for a function that resolves the value of a [GraphQLObjectField], whether asynchronously or not.
///
/// It receives the [parent] value the field is resolved on, such as a model
/// object returned by the parent field's resolver, and the field's
/// [argumentValues]. [Serialized] does not affect the signature; it is kept so
/// that existing type arguments still compile.
typedef GraphQLFieldResolver<Value, Serialized> = FutureOr<Value> Function(
  dynamic parent,
  Map<String, dynamic> argumentValues,
);

/// A field on a [GraphQLObjectType].
///
/// It can have input values and additional documentation, and explicitly declares it shape
/// within the schema.
class GraphQLObjectField<Value, Serialized> {
  /// The list of input values this field accepts, if any.
  final List<GraphQLFieldInput> inputs = <GraphQLFieldInput>[];

  /// The name of this field in serialized input.
  final String name;

  /// A function used to evaluate the value of this field, with respect to an arbitrary Dart value.
  final GraphQLFieldResolver<Value, Serialized>? resolve;

  /// The [GraphQLType] associated with values that this field's [resolve] callback returns.
  final GraphQLType<Value, Serialized> type;

  /// An optional description of this field; useful for tools like GraphiQL.
  final String? description;

  /// The reason that this field, if it is deprecated, was deprecated.
  final String? deprecationReason;

  /// Creates a field; the `field` helper is a shorthand for this.
  GraphQLObjectField(
    this.name,
    this.type, {
    Iterable<GraphQLFieldInput> arguments = const <GraphQLFieldInput>[],
    required this.resolve,
    this.deprecationReason,
    this.description,
  }) {
    //    assert(type != null, 'GraphQL fields must specify a `type`.');
    //    assert(
    //        resolve != null, 'GraphQL fields must specify a `resolve` callback.');
    //    this.inputs.addAll(arguments ?? <GraphQLFieldInput>[]);
    inputs.addAll(arguments);
  }

  /// Returns `true` if this field has a [deprecationReason].
  bool get isDeprecated => deprecationReason?.isNotEmpty == true;

  /// Serializes [value] with this field's [type].
  FutureOr<Serialized> serialize(Value value) {
    return type.serialize(value);
  }

  /// Calls [resolve] with [serialized] as the parent, or deserializes it with
  /// [type] if this field has no resolver.
  FutureOr<Value>? deserialize(
    Serialized serialized, [
    Map<String, dynamic> argumentValues = const <String, dynamic>{},
  ]) {
    if (resolve != null) return resolve!(serialized, argumentValues);
    return type.deserialize(serialized);
  }

  @override
  bool operator ==(other) =>
      other is GraphQLObjectField &&
      other.name == name &&
      other.deprecationReason == deprecationReason &&
      other.type == type &&
      other.resolve == resolve &&
      const ListEquality<GraphQLFieldInput>().equals(other.inputs, inputs);

  @override
  int get hashCode => hash4(name, deprecationReason, type, resolve);
}
