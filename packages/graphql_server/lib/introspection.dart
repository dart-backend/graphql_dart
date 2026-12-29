import 'dart:convert';

import 'package:collection/collection.dart' show IterableExtension;
import 'package:recase/recase.dart';
import 'package:graphql_schema2/graphql_schema2.dart';

/// Performs introspection over a GraphQL [schema], and returns a one, containing
/// introspective information.
///
/// [allTypes] should contain all types, not directly defined in the schema, that you
/// would like to have introspection available for.
GraphQLSchema reflectSchema(GraphQLSchema schema, List<GraphQLType?> allTypes) {
  var typeType = _reflectSchemaTypes()!;
  var directiveType = _reflectDirectiveType();

  // One type of each name. A restricted one, such as graphQLPositiveInt, has
  // the name of the built-in type, which is listed instead.
  late final typesByName = () {
    var byName = <String, GraphQLType>{};
    for (var type in allTypes.nonNulls) {
      if (type.name case var name?) byName.putIfAbsent(name, () => type);
    }
    for (var type in [
      graphQLBoolean,
      graphQLString,
      graphQLId,
      graphQLFloat,
      graphQLInt,
    ]) {
      byName[type.name!] = type;
    }
    return byName;
  }();

  var schemaType = objectType(
    '__Schema',
    fields: [
      field('description', graphQLString, resolve: (_, _) => null),
      field(
        'types',
        listOf(typeType),
        resolve: (_, _) => typesByName.values.toList(),
      ),
      field('queryType', typeType, resolve: (_, _) => schema.queryType),
      field('mutationType', typeType, resolve: (_, _) => schema.mutationType),
      field(
        'subscriptionType',
        typeType,
        resolve: (_, _) => schema.subscriptionType,
      ),
      field(
        'directives',
        listOf(directiveType),
        resolve: (_, _) => {
          for (var type in [...builtInDirectives, ...?schema.directiveTypes])
            type.name: type,
        }.values.toList(),
      ),
    ],
  );

  allTypes.addAll([
    graphQLBoolean,
    graphQLString,
    graphQLId,
    graphQLDate,
    graphQLFloat,
    graphQLInt,
    directiveType,
    typeType,
    schemaType,
    _typeKindType,
    _directiveLocationType,
    _reflectFields(),
    _reflectInputValueType(),
    _reflectEnumValueType(),
  ]);

  var fields = <GraphQLObjectField>[
    field('__schema', schemaType, resolve: (_, _) => schemaType),
    field(
      '__type',
      typeType,
      inputs: [GraphQLFieldInput('name', graphQLString.nonNullable())],
      resolve: (_, args) => typesByName[args['name']],
    ),
  ];

  fields.addAll(schema.queryType!.fields);

  return GraphQLSchema(
    queryType: objectType(
      schema.queryType!.name,
      description: schema.queryType!.description,
      polymorphicName: schema.queryType!.polymorphicName,
      fields: fields,
    ),
    mutationType: schema.mutationType,
    subscriptionType: schema.subscriptionType,
    directiveTypes: schema.directiveTypes,
  );
}

/// The directives that requests can use with any schema: `@skip`, `@include`
/// and `@jsonpath`.
final List<GraphQLDirectiveType> builtInDirectives = [
  for (var (name, description) in [
    ('skip', 'Leaves out this field or fragment if the argument is true.'),
    (
      'include',
      'Includes this field or fragment only if the argument is true.',
    ),
  ])
    GraphQLDirectiveType(
      name,
      description: description,
      locations: {
        DirectiveLocation.field,
        DirectiveLocation.fragmentSpread,
        DirectiveLocation.inlineFragment,
      },
      inputFields: [inputField('if', graphQLBoolean.nonNullable())],
    ),
  GraphQLDirectiveType(
    'jsonpath',
    description:
        'Reads the variable from the result of an earlier field, such as '
        r'`$.create.id`.',
    locations: {DirectiveLocation.variableDefinition},
    inputFields: [inputField('path', graphQLString.nonNullable())],
  ),
];

GraphQLObjectType? _typeType;

GraphQLObjectType? _reflectSchemaTypes() {
  if (_typeType == null) {
    _typeType = _createTypeType();
    _typeType!.fields.add(
      field(
        'ofType',
        _reflectSchemaTypes()!,
        resolve: (type, _) {
          if (type is GraphQLListType) {
            return type.ofType;
          } else if (type is GraphQLNonNullableType) {
            return type.ofType;
          }
          return null;
        },
      ),
    );

    _typeType!.fields.add(
      field(
        'interfaces',
        listOf(_reflectSchemaTypes()!.nonNullable()),
        resolve: (type, _) {
          if (type is GraphQLObjectType) {
            return type.interfaces;
          } else {
            return <GraphQLType>[];
          }
        },
      ),
    );

    _typeType!.fields.add(
      field(
        'possibleTypes',
        listOf(_reflectSchemaTypes()!.nonNullable()),
        resolve: (type, _) {
          if (type is GraphQLObjectType && type.isInterface) {
            return type.possibleTypes.where((t) => !t.isInterface).toList();
          } else if (type is GraphQLUnionType) {
            return type.possibleTypes;
          } else {
            return null;
          }
        },
      ),
    );

    var fieldType = _reflectFields()!;
    var inputValueType = _reflectInputValueType();
    var typeField = fieldType.fields.firstWhereOrNull((f) => f.name == 'type');

    if (typeField == null) {
      fieldType.fields.add(
        field(
          'type',
          _reflectSchemaTypes()!,
          resolve: (f, _) => (f as GraphQLObjectField).type,
        ),
      );
    }

    typeField = inputValueType.fields.firstWhereOrNull((f) => f.name == 'type');

    if (typeField == null) {
      inputValueType.fields.add(
        field(
          'type',
          _reflectSchemaTypes()!,
          resolve: (f, _) =>
              _fetchFromInputValue(f, (f) => f.type, (f) => f.type),
        ),
      );
    }
  }

  return _typeType;
}

final GraphQLEnumType<String> _typeKindType = enumTypeFromStrings(
  '__TypeKind',
  [
    'SCALAR',
    'OBJECT',
    'INTERFACE',
    'UNION',
    'ENUM',
    'INPUT_OBJECT',
    'LIST',
    'NON_NULL',
  ],
);

GraphQLObjectType _createTypeType() {
  var enumValueType = _reflectEnumValueType();
  var fieldType = _reflectFields()!;
  var inputValueType = _reflectInputValueType();

  return objectType(
    '__Type',
    fields: [
      field('specifiedByURL', graphQLString, resolve: (_, _) => null),
      field('isOneOf', graphQLBoolean, resolve: (_, _) => false),
      field(
        'name',
        graphQLString,
        resolve: (type, _) => (type as GraphQLType).name,
      ),
      field(
        'description',
        graphQLString,
        resolve: (type, _) => (type as GraphQLType).description,
      ),
      field(
        'kind',
        _typeKindType,
        resolve: (type, _) {
          var t = type as GraphQLType;

          if (t is GraphQLEnumType) {
            return 'ENUM';
          } else if (t is GraphQLScalarType) {
            return 'SCALAR';
          } else if (t is GraphQLInputObjectType) {
            return 'INPUT_OBJECT';
          } else if (t is GraphQLObjectType) {
            return t.isInterface ? 'INTERFACE' : 'OBJECT';
          } else if (t is GraphQLListType) {
            return 'LIST';
          } else if (t is GraphQLNonNullableType) {
            return 'NON_NULL';
          } else if (t is GraphQLUnionType) {
            return 'UNION';
          } else {
            throw UnsupportedError('Cannot get the kind of $t.');
          }
        },
      ),
      field(
        'fields',
        listOf(fieldType),
        inputs: [
          GraphQLFieldInput(
            'includeDeprecated',
            graphQLBoolean,
            defaultValue: false,
          ),
        ],
        resolve: (type, args) => type is GraphQLObjectType
            ? type.fields
                  .where(
                    (f) => !f.isDeprecated || args['includeDeprecated'] == true,
                  )
                  .toList()
            : null,
      ),
      field(
        'enumValues',
        listOf(enumValueType.nonNullable()),
        inputs: [
          GraphQLFieldInput(
            'includeDeprecated',
            graphQLBoolean,
            defaultValue: false,
          ),
        ],
        resolve: (obj, args) {
          if (obj is GraphQLEnumType) {
            return obj.values
                .where(
                  (f) => !f.isDeprecated || args['includeDeprecated'] == true,
                )
                .toList();
          } else {
            return null;
          }
        },
      ),
      field(
        'inputFields',
        listOf(inputValueType.nonNullable()),
        inputs: [
          GraphQLFieldInput(
            'includeDeprecated',
            graphQLBoolean,
            defaultValue: false,
          ),
        ],
        resolve: (obj, _) {
          if (obj is GraphQLInputObjectType) {
            return obj.inputFields;
          }

          return null;
        },
      ),
    ],
  );
}

GraphQLObjectType? _fieldType;

GraphQLObjectType? _reflectFields() {
  _fieldType ??= _createFieldType();

  return _fieldType;
}

GraphQLObjectType _createFieldType() {
  var inputValueType = _reflectInputValueType();

  return objectType(
    '__Field',
    fields: [
      field(
        'name',
        graphQLString,
        resolve: (f, _) => (f as GraphQLObjectField).name,
      ),
      field(
        'description',
        graphQLString,
        resolve: (f, _) => (f as GraphQLObjectField).description,
      ),
      field(
        'isDeprecated',
        graphQLBoolean,
        resolve: (f, _) => (f as GraphQLObjectField).isDeprecated,
      ),
      field(
        'deprecationReason',
        graphQLString,
        resolve: (f, _) => (f as GraphQLObjectField).deprecationReason,
      ),
      field(
        'args',
        listOf(inputValueType.nonNullable()).nonNullable(),
        inputs: [
          GraphQLFieldInput(
            'includeDeprecated',
            graphQLBoolean,
            defaultValue: false,
          ),
        ],
        resolve: (f, _) => (f as GraphQLObjectField).inputs,
      ),
    ],
  );
}

GraphQLObjectType? _inputValueType;

T? _fetchFromInputValue<T>(
  dynamic x,
  T Function(GraphQLFieldInput) ifInput,
  T Function(GraphQLInputObjectField) ifObjectField,
) {
  if (x is GraphQLFieldInput) {
    return ifInput(x);
  } else if (x is GraphQLInputObjectField) {
    return ifObjectField(x);
  } else {
    return null;
  }
}

/// The default value of an input as a GraphQL literal, which clients parse.
String? _defaultLiteral(GraphQLType type, Object? value) =>
    value == null ? null : _literal(type, type.serialize(value));

/// The GraphQL literal of [value], a serialized value of [type].
String _literal(GraphQLType? type, Object? value) => switch ((type, value)) {
  (_, null) => 'null',
  (GraphQLNonNullableType(:var ofType), _) => _literal(ofType, value),
  (GraphQLEnumType(), _) => '$value',
  (_, List list) =>
    '[${list.map((v) => _literal(type is GraphQLListType ? type.ofType : null, v)).join(', ')}]',
  (_, Map map) =>
    '{${map.entries.map((e) => '${e.key}: ${_literal(_inputFieldType(type, e.key), e.value)}').join(', ')}}',
  (_, num() || bool()) => '$value',
  _ => json.encode('$value'),
};

GraphQLType? _inputFieldType(GraphQLType? type, Object? name) =>
    type is GraphQLInputObjectType
    ? type.inputFields.firstWhereOrNull((f) => f.name == name)?.type
    : null;

GraphQLObjectType _reflectInputValueType() {
  return _inputValueType ??= objectType(
    '__InputValue',
    fields: [
      field(
        'isDeprecated',
        graphQLBoolean.nonNullable(),
        resolve: (_, _) => false,
      ),
      field('deprecationReason', graphQLString, resolve: (_, _) => null),
      field(
        'name',
        graphQLString.nonNullable(),
        resolve: (obj, _) =>
            _fetchFromInputValue(obj, (f) => f.name, (f) => f.name),
      ),
      field(
        'description',
        graphQLString,
        resolve: (obj, _) => _fetchFromInputValue(
          obj,
          (f) => f.description,
          (f) => f.description,
        ),
      ),
      field(
        'defaultValue',
        graphQLString,
        resolve: (obj, _) => _fetchFromInputValue(
          obj,
          (f) => _defaultLiteral(f.type, f.defaultValue),
          (f) => _defaultLiteral(f.type, f.defaultValue),
        ),
      ),
    ],
  );
}

GraphQLObjectType? _directiveType;

final GraphQLEnumType<String> _directiveLocationType = enumTypeFromStrings(
  '__DirectiveLocation',
  DirectiveLocation.values.map((v) => v.name.snakeCase.toUpperCase()).toList(),
);

GraphQLObjectType _reflectDirectiveType() {
  var inputValueType = _reflectInputValueType();

  return _directiveType ??= objectType(
    '__Directive',
    fields: [
      field(
        'isRepeatable',
        graphQLBoolean.nonNullable(),
        resolve: (_, _) => false,
      ),
      field(
        'name',
        graphQLString.nonNullable(),
        resolve: (obj, _) => (obj as GraphQLDirectiveType).name,
      ),
      field(
        'description',
        graphQLString,
        resolve: (obj, _) => (obj as GraphQLDirectiveType).description,
      ),
      field(
        'locations',
        listOf(_directiveLocationType.nonNullable()).nonNullable(),
        resolve: (obj, _) => (obj as GraphQLDirectiveType).locations
            .map((v) => v.name.snakeCase.toUpperCase())
            .toList(),
      ),
      field(
        'args',
        listOf(inputValueType.nonNullable()).nonNullable(),
        inputs: [
          GraphQLFieldInput(
            'includeDeprecated',
            graphQLBoolean,
            defaultValue: false,
          ),
        ],
        resolve: (obj, _) => (obj as GraphQLDirectiveType).inputFields,
      ),
    ],
  );
}

GraphQLObjectType? _enumValueType;

GraphQLObjectType _reflectEnumValueType() {
  return _enumValueType ??= objectType(
    '__EnumValue',
    fields: [
      field(
        'name',
        graphQLString.nonNullable(),
        resolve: (obj, _) => (obj as GraphQLEnumValue).name,
      ),
      field(
        'description',
        graphQLString,
        resolve: (obj, _) => (obj as GraphQLEnumValue).description,
      ),
      field(
        'isDeprecated',
        graphQLBoolean.nonNullable(),
        resolve: (obj, _) => (obj as GraphQLEnumValue).isDeprecated,
      ),
      field(
        'deprecationReason',
        graphQLString,
        resolve: (obj, _) => (obj as GraphQLEnumValue).deprecationReason,
      ),
    ],
  );
}

/// All types [schema] refers to, and [specifiedTypes] with theirs.
List<GraphQLType?> fetchAllTypes(
  GraphQLSchema schema,
  List<GraphQLType?> specifiedTypes,
) {
  var data = <GraphQLType?>{}
    ..add(schema.queryType)
    ..addAll(specifiedTypes);

  if (schema.mutationType != null) {
    data.add(schema.mutationType);
  }

  if (schema.subscriptionType != null) {
    data.add(schema.subscriptionType);
  }

  for (var directive
      in schema.directiveTypes ?? const <GraphQLDirectiveType>[]) {
    data.addAll(directive.inputFields.map((field) => field.type));
  }

  return CollectTypes(data).types.toList();
}

/// Collects the types that some types refer to, themselves included.
class CollectTypes {
  /// The types found.
  Set<GraphQLType?> traversedTypes = {};

  /// The types found; the same as [traversedTypes].
  Set<GraphQLType?> get types => traversedTypes;

  /// Collects from each of [types].
  CollectTypes(Iterable<GraphQLType?> types) {
    types.forEach(_fetchAllTypesFromType);
  }

  /// Collects from one object [type].
  CollectTypes.fromRootObject(GraphQLObjectType type) {
    _fetchAllTypesFromObject(type);
  }

  void _fetchAllTypesFromObject(GraphQLObjectType objectType) {
    if (traversedTypes.contains(objectType)) {
      return;
    }

    traversedTypes.add(objectType);

    for (var field in objectType.fields) {
      if (field.type is GraphQLObjectType) {
        _fetchAllTypesFromObject(field.type as GraphQLObjectType);
      } else if (field.type is GraphQLInputObjectType) {
        for (var v in (field.type as GraphQLInputObjectType).inputFields) {
          _fetchAllTypesFromType(v.type);
        }
      } else {
        _fetchAllTypesFromType(field.type);
      }

      for (var input in field.inputs) {
        _fetchAllTypesFromType(input.type);
      }
    }

    for (var i in objectType.interfaces) {
      _fetchAllTypesFromObject(i);
    }

    for (var i in objectType.possibleTypes) {
      _fetchAllTypesFromObject(i);
    }
  }

  void _fetchAllTypesFromType(GraphQLType? type) {
    if (traversedTypes.contains(type)) {
      return;
    }

    /*
     * Unwrap generics
     */
    if (type is GraphQLNonNullableType) {
      return _fetchAllTypesFromType(type.ofType);
    }
    if (type is GraphQLListType) {
      return _fetchAllTypesFromType(type.ofType);
    }

    /*
     * Handle simple types
     */
    if (type is GraphQLEnumType) {
      traversedTypes.add(type);
      return;
    }
    // A custom scalar, such as `Upload`, so that variables can be of it and
    // introspection lists it.
    if (type is GraphQLScalarType) {
      traversedTypes.add(type);
      return;
    }
    if (type is GraphQLUnionType) {
      traversedTypes.add(type);
      for (var t in type.possibleTypes) {
        _fetchAllTypesFromType(t);
      }
      return;
    }
    if (type is GraphQLInputObjectType) {
      traversedTypes.add(type);
      for (var v in type.inputFields) {
        _fetchAllTypesFromType(v.type);
      }
      return;
    }

    /*
     * defer to object type traverser
     */
    if (type is GraphQLObjectType) {
      return _fetchAllTypesFromObject(type);
    }

    return;
  }
}
