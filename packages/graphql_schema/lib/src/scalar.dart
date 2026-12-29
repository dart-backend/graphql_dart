part of 'schema.dart';

/// `true` or `false`.
final GraphQLScalarType<bool, bool> graphQLBoolean = GraphQLBoolType();

/// A UTF‐8 character sequence.
final GraphQLScalarType<String, String> graphQLString = GraphQLStringType();

/// The ID scalar type represents a unique identifier, often used to re-fetch an object or as the key for a cache.
///
/// The ID type is serialized in the same way as a String; however, defining it as an ID signifies that it is not intended to be human‐readable.
/// As input, it also accepts an integer, which it converts to a `String`.
final GraphQLScalarType<String, String> graphQLId = _GraphQLIdType();

/// A `String` of at least one character.
final graphQLNonEmptyString = GraphQLStringMinType(
  1,
  description: 'Non empty String',
);

/// A `String` of at least [min] characters.
GraphQLStringType graphQLStringMin(int min) => GraphQLStringMinType(min);

/// A `String` of at most [max] characters.
GraphQLStringType graphQLStringMax(int max) => GraphQLStringMaxType(max);

/// A `String` of [min] to [max] characters.
GraphQLStringType graphQLStringRange(int min, int max) =>
    GraphQLStringRangeType(min, max);

/// A [DateTime], serialized as an ISO-8601 string..
final GraphQLScalarType<DateTime, String> graphQLDate = _GraphQLDateType._();

/// A signed 32‐bit integer. For larger ones, such as a time in milliseconds,
/// use [graphQLFloat], or a [GraphQLNumType] of `int` with another name.
final graphQLInt = GraphQLNumType<int>('Int');

/// An `Int` of 1 or more.
final graphQLPositiveInt = GraphQLNumMinType<int>(
  'Int',
  1,
  description: 'Positive integer (>= 1)',
);

/// An `Int` of 0 or less.
final graphQLNonPositiveInt = GraphQLNumMaxType<int>(
  'Int',
  0,
  description: 'Non positive integer (<= 0)',
);

/// An `Int` of -1 or less.
final graphQLNegativeInt = GraphQLNumMaxType<int>(
  'Int',
  -1,
  description: 'Negative integer (<= -1)',
);

/// An `Int` of 0 or more.
final graphQLNonNegativeInt = GraphQLNumMinType<int>(
  'Int',
  0,
  description: 'Non negative integer (>= 0)',
);

/// An `Int` of [min] or more.
GraphQLNumMinType<int> graphQLIntMin(int min) => GraphQLNumMinType('Int', min);

/// An `Int` of [max] or less.
GraphQLNumMaxType<int> graphQLIntMax(int max) => GraphQLNumMaxType('Int', max);

/// An `Int` from [min] to [max], both included.
GraphQLNumRangedType<int> graphQLIntRange(int min, int max) =>
    GraphQLNumRangedType('Int', min, max);

/// A signed double-precision floating-point value.
final graphQLFloat = GraphQLNumType<double>(
  'Float',
  //'A signed double-precision floating-point value.'
);

/// A leaf type, whose values have no fields. Extend it for a custom scalar.
abstract class GraphQLScalarType<Value, Serialized>
    extends GraphQLType<Value, Serialized>
    with _NonNullableMixin<Value, Serialized> {
  /// The Dart type of this scalar's values.
  Type get valueType => Value;
}

/// The type of [graphQLBoolean].
class GraphQLBoolType extends GraphQLScalarType<bool, bool> {
  @override
  bool serialize(bool value) {
    return value;
  }

  @override
  String get name => 'Boolean';

  @override
  String get description => 'A boolean value; can be either true or false.';

  @override
  ValidationResult<bool> validate(String key, input) {
    if (input is! bool) {
      return ValidationResult._failure(['Expected "$key" to be a boolean.']);
    }
    return ValidationResult._ok(input);
  }

  @override
  bool deserialize(bool serialized) {
    return serialized;
  }

  @override
  GraphQLType<bool, bool> coerceToInputObject() => this;
}

/// A number type, of Dart values of type [T].
///
/// One named `Int` only has 32-bit integers, as the specification requires.
class GraphQLNumType<T extends num> extends GraphQLScalarType<T, T> {
  /// Creates a number type named [name].
  GraphQLNumType(this.name, {this.description = ''});

  @override
  final String name;
  @override
  String description;

  static const _minInt = -0x80000000, _maxInt = 0x7fffffff;

  bool _isTooLarge(num value) =>
      name == 'Int' && (value < _minInt || value > _maxInt);

  @override
  ValidationResult<T> validate(String key, input) {
    if (input is! T) {
      // GraphQL coerces Int input to Float.
      if (input is int && T == double) {
        return ValidationResult._ok(input.toDouble() as T);
      }
      return ValidationResult._failure(['Expected "$key" to be $name.']);
    }
    if (!input.isFinite) {
      return ValidationResult._failure(['Expected "$key" to be finite.']);
    }
    if (_isTooLarge(input)) {
      return ValidationResult._failure([
        'Expected "$key" to be a 32-bit integer, from $_minInt to $_maxInt.',
      ]);
    }

    return ValidationResult._ok(input);
  }

  /// Also converts an integer to a [double], if that is what [T] is.
  @override
  T? convert(value) => value is int && T == double
      ? value.toDouble() as T
      : super.convert(value);

  @override
  T deserialize(num serialized) {
    if (serialized is T) return serialized;
    if (serialized is int && T == double) return serialized.toDouble() as T;
    throw ArgumentError.value(serialized, 'serialized', 'Expected $name.');
  }

  /// Throws a [GraphQLException] for infinity and NaN, which JSON does not have,
  /// and for an `Int` of more than 32 bits.
  @override
  T serialize(T value) {
    if (!value.isFinite) {
      throw GraphQLException.fromMessage('$name cannot represent $value.');
    }
    if (_isTooLarge(value)) {
      throw GraphQLException.fromMessage(
        '$name cannot represent an integer of more than 32 bits.',
      );
    }
    return value;
  }

  @override
  GraphQLType<T, T> coerceToInputObject() => this;
}

/// A number type that rejects input lower than [min].
class GraphQLNumMinType<T extends num> extends GraphQLNumType<T> {
  /// Creates a number type with a minimum.
  GraphQLNumMinType(super.name, this.min, {String? description})
    : super(description: description ?? '$name with minimum of $min');

  /// The lowest value accepted.
  final T min;

  @override
  ValidationResult<T> validate(String key, input) {
    var ret = super.validate(key, input);
    var value = ret.value;

    if (value != null && value < min) {
      ret = ValidationResult._failure([
        'Value ($value) can not be lower than $min',
      ]);
    }

    return ret;
  }
}

/// A number type that rejects input greater than [max].
class GraphQLNumMaxType<T extends num> extends GraphQLNumType<T> {
  /// Creates a number type with a maximum.
  GraphQLNumMaxType(super.name, this.max, {String? description})
    : super(description: description ?? '$name with maximum of $max');

  /// The greatest value accepted.
  final T max;

  @override
  ValidationResult<T> validate(String key, input) {
    var ret = super.validate(key, input);
    var value = ret.value;

    if (value != null && value > max) {
      ret = ValidationResult._failure([
        'Value ($value) can not be greater than $max',
      ]);
    }

    return ret;
  }
}

/// A number type that rejects input outside of [min] to [max].
class GraphQLNumRangedType<T extends num> extends GraphQLNumType<T> {
  /// Creates a number type with a minimum and a maximum.
  GraphQLNumRangedType(super.name, this.min, this.max, {String? description})
    : super(
        description:
            description ?? '$name between $min and $max. (>= $min && <= $max)',
      );

  /// The lowest value accepted.
  final T min;

  /// The greatest value accepted.
  final T max;

  @override
  ValidationResult<T> validate(String key, input) {
    var ret = super.validate(key, input);
    var value = ret.value;

    if (value != null && (value < min || value > max)) {
      ret = ValidationResult._failure([
        'Value ($value) must be between $min and $max. (>= $min && <= $max)',
      ]);
    }

    return ret;
  }
}

/// A string type, such as [graphQLString] and [graphQLId].
class GraphQLStringType extends GraphQLScalarType<String, String> {
  /// Creates a string type named [name].
  GraphQLStringType({
    this.name = 'String',
    this.description = 'A character sequence.',
  });

  @override
  final String name;

  @override
  final String description;

  @override
  String serialize(String value) => value;

  @override
  String deserialize(String serialized) => serialized;

  @override
  ValidationResult<String> validate(String key, input) => input is String
      ? ValidationResult<String>._ok(input)
      : ValidationResult._failure(['Expected "$key" to be a string.']);

  @override
  GraphQLType<String, String> coerceToInputObject() => this;
}

class _GraphQLIdType extends GraphQLStringType {
  _GraphQLIdType() : super(name: 'ID');

  @override
  ValidationResult<String> validate(String key, input) =>
      super.validate(key, input is int ? '$input' : input);

  @override
  String? convert(value) => value is int ? '$value' : super.convert(value);
}

/// A string type that rejects input shorter than [min].
class GraphQLStringMinType extends GraphQLStringType {
  /// Creates a string type with a minimum length.
  GraphQLStringMinType(this.min, {String? description, super.name})
    : super(
        description: description ?? '$name with minimum of $min characters',
      );

  /// The fewest characters accepted.
  final int min;

  @override
  ValidationResult<String> validate(String key, input) {
    var ret = super.validate(key, input);

    if (ret.successful && ret.value!.length < min) {
      ret = ValidationResult._failure([
        'Value (${ret.value!.length} chars) can not be lower than $min',
      ]);
    }

    return ret;
  }
}

/// A string type that rejects input longer than [max].
class GraphQLStringMaxType extends GraphQLStringType {
  /// Creates a string type with a maximum length.
  GraphQLStringMaxType(this.max, {String? description, super.name})
    : super(description: description ?? '$name with max of $max characters');

  /// The most characters accepted.
  final int max;

  @override
  ValidationResult<String> validate(String key, input) {
    var ret = super.validate(key, input);

    if (ret.successful && ret.value!.length > max) {
      ret = ValidationResult._failure([
        'Value (${ret.value!.length} chars) can not be greater than $max',
      ]);
    }

    return ret;
  }
}

/// A string type that rejects input not of [min] to [max] characters.
class GraphQLStringRangeType extends GraphQLStringType {
  /// Creates a string type with a minimum and a maximum length.
  GraphQLStringRangeType(this.min, this.max, {String? description, super.name})
    : super(
        description:
            description ?? '$name with characters between $min and $max',
      );

  /// The fewest characters accepted.
  final int min;

  /// The most characters accepted.
  final int max;

  @override
  ValidationResult<String> validate(String key, input) {
    var ret = super.validate(key, input);

    if (ret.successful &&
        (ret.value!.length < min || ret.value!.length > max)) {
      ret = ValidationResult._failure([
        'Value (${ret.value!.length} chars) must have between $min and $max chars',
      ]);
    }

    return ret;
  }
}

class _GraphQLDateType extends GraphQLScalarType<DateTime, String> {
  _GraphQLDateType._();

  @override
  String get name => 'Date';

  @override
  String get description => 'An ISO-8601 Date.';

  @override
  String serialize(DateTime value) => value.toIso8601String();

  @override
  DateTime deserialize(String serialized) => DateTime.parse(serialized);

  @override
  String? convert(value) =>
      value is DateTime ? serialize(value) : super.convert(value);

  @override
  ValidationResult<String> validate(String key, input) {
    if (input is! String) {
      return ValidationResult<String>._failure([
        '$key must be an ISO 8601-formatted date string.',
      ]);
    }
    // else if (input == null) return ValidationResult<String>._ok(input);

    try {
      DateTime.parse(input);
      return ValidationResult<String>._ok(input);
    } on FormatException {
      return ValidationResult<String>._failure([
        '$key must be an ISO 8601-formatted date string.',
      ]);
    }
  }

  @override
  GraphQLType<DateTime, String> coerceToInputObject() => this;
}
