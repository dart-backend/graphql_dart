import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart' show IterableExtension;
import 'package:graphql_parser2/graphql_parser2.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:source_span/source_span.dart';

import 'introspection.dart';

/// Transforms any [Map] into `Map<String, dynamic>`.
Map<String, dynamic> foldToStringDynamic(Map? map) {
  if (map == null) {
    return {};
  }
  return map.keys.fold<Map<String, dynamic>>(
    <String, dynamic>{},
    (out, k) => out..[k.toString()] = map[k],
  );
}

/// A variable with a `@jsonpath` directive, whose value is read from the result
/// of an earlier field of the same operation.
class JsonPathArgument {
  /// Creates an argument; throws if [path] is not like `$.field.name`.
  JsonPathArgument(
    this.path,
    this.definition,
    this.defaultValue,
    this.variableValues,
  ) : _spl = path.split('.') {
    if (_spl.isEmpty || _spl.length < 2 || _spl.first != r'$') {
      throw GraphQLException.fromSourceSpan(
        'Bad JSON path "$path": it must be like "\$.field.name".',
        definition.span,
      );
    }

    _spl.removeAt(0);
  }

  /// The path to read, such as `$.create.id`.
  final String path;

  /// The operation's variables, which [complete] updates.
  final Map<String, dynamic> variableValues;
  final List<String> _spl;

  /// The value used when the path leads to `null`.
  final dynamic defaultValue;

  /// The parts of [path], without the leading `$`.
  Iterable<String> get splitted => _spl;

  /// The definition of the variable.
  final VariableDefinitionContext definition;

  /// Sets the variable to [value], or to [defaultValue] if it is `null`.
  void complete(dynamic value) {
    variableValues[definition.variable.name] = value ?? defaultValue;
  }
}

/// The variables of a running operation.
class _Variables {
  /// Their declared types.
  final types = <String, TypeContext>{};

  /// The values the client gave, or the defaults, before conversion.
  final given = <String, dynamic>{};

  /// As [given], but without those that were omitted, and a `@jsonpath`
  /// variable is its [JsonPathArgument] until its value is read.
  final inputs = <String, dynamic>{};

  /// The errors of the `@jsonpath` variables whose value did not fit them, for
  /// the fields that use them.
  final failures = <String, GraphQLException>{};

  _Variables();

  _Variables._copy(_Variables other) {
    types.addAll(other.types);
    given.addAll(other.given);
    inputs.addAll(other.inputs);
    failures.addAll(other.failures);
  }
}

/// A Dart implementation of a GraphQL server.
class GraphQL {
  /// Any custom types to include in introspection information.
  final List<GraphQLType> customTypes = [];

  /// An optional callback that can be used to resolve fields from objects that are not [Map]s,
  /// when the related field has no resolver.
  final FutureOr<T> Function<T>(T, String?, Map<String, dynamic>)?
  defaultFieldResolver;

  /// Whether clients are given the message of whatever a resolver throws, which
  /// may hold SQL, file paths or other secrets; only meant for development.
  ///
  /// Otherwise they get "Internal server error", and only the messages of a
  /// [GraphQLException] are given as they are. Either way, what was thrown is
  /// the [GraphQLExceptionError.originalError], for your logs.
  final bool showInternalErrors;

  /// How many fields a request can select, or `null` for no limit; one that
  /// selects more is rejected before it runs.
  ///
  /// The fields of a fragment count each time it is spread, as a short request
  /// whose fragments spread each other can select millions. A field of a list
  /// counts once, whatever the length of the list: limit that in resolvers.
  final int? maxFields;

  GraphQLSchema _schema;

  /// The query type as it was given: [_schema]'s may be a copy with the fields
  /// of introspection, which does not have its interfaces.
  final GraphQLObjectType? _queryType;

  /// What is known of the variables whose values are a map that
  /// [coerceVariableValues] returned.
  static final _variables = Expando<_Variables>();

  /// The errors of the subscription events that have any.
  static final _eventErrors = Expando<List<GraphQLExceptionError>>();

  /// The fragments of the documents that are run, by name.
  static final _fragments = Expando<Map<String?, FragmentDefinitionContext>>();

  /// The fragments of [document] by name; the first, if several have it.
  static Map<String?, FragmentDefinitionContext> _fragmentsOf(
    DocumentContext document,
  ) => _fragments[document] ??= _readFragments(document);

  static Map<String?, FragmentDefinitionContext> _readFragments(
    DocumentContext document,
  ) {
    var out = <String?, FragmentDefinitionContext>{};
    for (var f in document.definitions.whereType<FragmentDefinitionContext>()) {
      out.putIfAbsent(f.name, () => f);
    }
    return out;
  }

  /// The errors of [event], one of the results of a subscription, with the
  /// `originalError` and `stackTrace` that its JSON does not have, for logging.
  static List<GraphQLExceptionError> errorsOf(Map<String, dynamic> event) =>
      _eventErrors[event] ?? const [];

  /// Creates a server of [schema].
  ///
  /// It answers introspection queries unless [introspect] is `false`. Give
  /// [customTypes] for types the schema does not refer to, and
  /// [showInternalErrors] during development, to see what resolvers throw.
  /// Requests can select up to [maxFields] fields.
  GraphQL(
    GraphQLSchema schema, {
    bool introspect = true,
    this.defaultFieldResolver,
    this.showInternalErrors = false,
    this.maxFields = 50000,
    List<GraphQLType> customTypes = const <GraphQLType>[],
  }) : _schema = schema,
       _queryType = schema.queryType {
    if (customTypes.isNotEmpty == true) {
      this.customTypes.addAll(customTypes);
    }

    var allTypes = fetchAllTypes(schema, [...this.customTypes]);

    if (introspect) {
      _schema = reflectSchema(_schema, allTypes);
    }

    for (var type in allTypes.toSet()) {
      if (!this.customTypes.contains(type)) {
        if (type != null) {
          this.customTypes.add(type);
        }
      }
    }

    if (_schema.queryType != null) {
      this.customTypes.add(_schema.queryType!);
    }
    if (_schema.mutationType != null) {
      this.customTypes.add(_schema.mutationType!);
    }
    if (_schema.subscriptionType != null) {
      this.customTypes.add(_schema.subscriptionType!);
    }
  }

  /// The type that [ctx] refers to; throws an [ArgumentError] if it is unknown.
  ///
  /// Whether [ctx] itself is non-null is left out; its list items' is not.
  GraphQLType convertType(
    TypeContext ctx, {
    bool usePolymorphicName = false,
    GraphQLObjectType? parent,
  }) {
    var listType = ctx.listType;
    var typeName = ctx.typeName;
    if (listType != null) {
      var innerType = convertType(listType.innerType);
      return GraphQLListType(
        listType.innerType.isNullable ? innerType : innerType.nonNullable(),
      );
    } else if (typeName != null) {
      final name = typeName.name;

      switch (name) {
        case 'Int':
          return graphQLInt;
        case 'Float':
          return graphQLFloat;
        case 'String':
          return graphQLString;
        case 'Boolean':
          return graphQLBoolean;
        case 'ID':
          return graphQLId;
        case 'Date' || 'DateTime':
          // The schema may have a scalar of its own of this name.
          return customTypes.firstWhereOrNull((t) => t.name == name) ??
              graphQLDate;
        default:
          usePolymorphicName = usePolymorphicName && parent != null;

          if (usePolymorphicName) {
            final ret = customTypes.firstWhereOrNull((t) {
              return t is GraphQLObjectType &&
                  t.polymorphicName == name &&
                  parent.possibleTypes.contains(t);
            });

            if (ret != null) {
              return ret;
            }
          }

          return customTypes.firstWhere(
            (t) {
              return t.name == name;
            },
            orElse: () => throw ArgumentError('Unknown GraphQL type: "$name"'),
          );
      }
    } else {
      throw ArgumentError('Invalid GraphQL type: "${ctx.span.text}"');
    }
  }

  /// Parses and executes the request [text].
  ///
  /// Completes with the data of a query or mutation, or with a [Stream] of
  /// results for a subscription. [operationName] is needed if [text] has
  /// several operations. Resolvers find [globalVariables] among their
  /// arguments, and [initialValue] is the parent of the root fields.
  ///
  /// Errors are thrown as a [GraphQLException], or a [SyntaxError] if [text]
  /// has an invalid token. If only some fields of a query or mutation failed,
  /// it has the data of the others: see [GraphQLException.data].
  ///
  /// What resolvers throw is the `originalError` of an error, whose message
  /// does not tell it unless [showInternalErrors] is set. For the events of a
  /// subscription, see [errorsOf].
  Future parseAndExecute(
    String text, {
    String? operationName,
    sourceUrl,
    Map<String, dynamic> variableValues = const {},
    initialValue,
    Map<String, dynamic> globalVariables = const {},
  }) {
    var tokens = scan(text, sourceUrl: sourceUrl);
    var parser = Parser(tokens);
    var document = parser.parseDocument();

    if (parser.errors.isNotEmpty) {
      throw GraphQLException(
        parser.errors
            .map(
              (e) => GraphQLExceptionError(
                e.message,
                locations: [
                  GraphExceptionErrorLocation.fromSourceLocation(e.span!.start),
                ],
              ),
            )
            .toList(),
      );
    }

    return executeRequest(
      _schema,
      document,
      operationName: operationName,
      initialValue: initialValue,
      variableValues: variableValues,
      globalVariables: globalVariables,
    );
  }

  /// Executes an operation of a parsed [document]; see [parseAndExecute].
  Future executeRequest(
    GraphQLSchema schema,
    DocumentContext document, {
    String? operationName,
    Map<String, dynamic> variableValues = const <String, dynamic>{},
    initialValue,
    Map<String, dynamic> globalVariables = const <String, dynamic>{},
  }) async {
    var operation = getOperation(document, operationName);
    // Read again, in case the document was changed since it last ran.
    _fragments[document] = _readFragments(document);
    _checkFragmentCycles(document);
    _checkFields(document, operation, schema);
    Map<String, dynamic> coercedVariableValues;
    try {
      coercedVariableValues = coerceVariableValues(
        schema,
        operation,
        variableValues,
      );
    } catch (e, st) {
      _throw(e, st);
    }
    if (operation.isSubscription) {
      return await subscribe(
        document,
        operation,
        schema,
        coercedVariableValues,
        globalVariables,
        initialValue,
      );
    }

    var execute = operation.isQuery ? executeQuery : executeMutation;
    var errors = <GraphQLExceptionError>[];
    Object? data;
    try {
      data = await execute(
        document,
        operation,
        schema,
        coercedVariableValues,
        initialValue,
        globalVariables,
        errors: errors,
      );
    } catch (e, st) {
      errors.addAll(_errorsOf(e, st));
    }
    if (errors.isNotEmpty) throw GraphQLException.withData(errors, data);
    return data;
  }

  /// Throws if [operation], or a fragment it uses, is invalid: for example, if it
  /// selects a field its type does not define, refers to an unknown argument,
  /// directive, fragment, type or variable, or has a value of the wrong type.
  void _checkFields(
    DocumentContext document,
    OperationDefinitionContext operation,
    GraphQLSchema schema,
  ) {
    var (kind, root) = operation.isMutation
        ? ('mutation', schema.mutationType)
        : operation.isSubscription
        ? ('subscription', schema.subscriptionType)
        : ('query', schema.queryType);
    if (root == null) {
      throw GraphQLException.fromSourceSpan(
        'The schema does not define a $kind type.',
        operation.span!,
      );
    }

    var errors = <GraphQLExceptionError>[];
    void report(String message, FileSpan? span) =>
        errors.addAll(_errorsAt([message], _locationOf(span!)).errors);

    /// The type of the fragment condition [condition], within [parent].
    GraphQLType? typeOf(TypeConditionContext condition, GraphQLType parent) {
      var name = condition.typeName.name;
      // Introspection extends a copy of the query type, so the root is not
      // looked up among the other types.
      for (var type in [
        parent,
        root,
        if (parent is GraphQLUnionType) ...parent.possibleTypes,
      ]) {
        if (type.name == name) return type;
        if (type is GraphQLObjectType && type.polymorphicName == name) {
          return type;
        }
      }
      GraphQLType? type;
      try {
        type = convertType(
          TypeContext(condition.typeName, null),
          usePolymorphicName: true,
          parent: parent is GraphQLObjectType ? parent : null,
        );
      } on ArgumentError {
        report('Unknown type "$name".', condition.span);
        return null;
      }
      if (type is GraphQLObjectType || type is GraphQLUnionType) return type;
      report('A fragment cannot be on type "$name".', condition.span);
      return null;
    }

    // The declared type of each variable, or null if it is reported here.
    var defined = <String, TypeContext?>{};
    for (var definition
        in operation.variableDefinitions?.variableDefinitions ??
            const <VariableDefinitionContext>[]) {
      var VariableDefinitionContext(:variable, type: declared) = definition;
      if (defined.containsKey(variable.name)) {
        report(
          'There can be only one variable named "\$${variable.name}".',
          variable.span,
        );
        continue;
      }
      defined[variable.name] = null;
      GraphQLType type;
      try {
        type = _innermost(convertType(declared));
      } on ArgumentError {
        report('Unknown type "${declared.span.text}".', declared.span);
        continue;
      }
      // Converting input of an object type would call its resolvers.
      if (type is GraphQLObjectType || type is GraphQLUnionType) {
        report(
          'Variable "\$${variable.name}" cannot be of type '
          '"${declared.span.text}", which is not an input type.',
          declared.span,
        );
        continue;
      }
      defined[variable.name] = declared;
    }

    void checkVariables(InputValueContext? value) {
      for (var variable in _variablesIn(value)) {
        if (!defined.containsKey(variable.name)) {
          report(
            'Variable "\$${variable.name}" is not defined.',
            variable.span,
          );
        }
      }
    }

    void checkArguments(
      String owner,
      FileSpan? span,
      List<ArgumentContext> arguments,
      Map<String, ({GraphQLType type, bool isOptional})> inputs,
    ) {
      var given = <String>{};
      for (var argument in arguments) {
        var ArgumentContext(:name, :value) = argument;
        checkVariables(value);
        if (!given.add(name)) {
          report(
            'There can be only one argument named "$name".',
            argument.span,
          );
          continue;
        }
        var type = inputs[name]?.type;
        if (type == null) {
          report('Unknown argument "$name" of $owner.', argument.span);
          continue;
        }
        for (var repeated in _repeatedFieldsIn(value)) {
          report(
            'There can be only one input field named "${repeated.text}".',
            repeated.span,
          );
        }
        if (value is VariableContext) {
          var declared = defined[value.name];
          if (declared != null && !_variableFits(declared, type)) {
            errors.addAll(_misfit(value, declared, name, type).errors);
          }
        } else if (_variablesIn(value).isEmpty) {
          // A value with variables is checked with theirs, when it is used.
          try {
            _coerceInput(name, type, owner, value, value.computeValue({}));
          } on GraphQLException catch (e) {
            errors.addAll(e.errors);
          } catch (_) {
            // Thrown by a custom type: an error of the field, once it is run.
          }
        }
      }
      for (var MapEntry(key: name, value: input) in inputs.entries) {
        if (!input.isOptional && !given.contains(name)) {
          report('Missing value for argument "$name" of $owner.', span);
        }
      }
    }

    var directiveTypes = {
      for (var type in [...builtInDirectives, ...?schema.directiveTypes])
        type.name: type,
    };
    void checkDirectives(
      Iterable<DirectiveContext> directives,
      DirectiveLocation location,
    ) {
      var given = <String>{};
      for (var directive in directives) {
        // The syntax `@name: value` is not of the specification.
        if (directive.value != null) {
          checkVariables(directive.value);
          continue;
        }
        var name = directive.nameToken!.text;
        var type = directiveTypes[name];
        if (type == null) {
          report('Unknown directive "@$name".', directive.span);
          continue;
        }
        if (!type.locations.contains(location)) {
          report('Directive "@$name" cannot be used here.', directive.span);
          continue;
        }
        if (!given.add(name)) {
          report('Directive "@$name" can be used only once.', directive.span);
          continue;
        }
        checkArguments(
          'directive "@$name"',
          directive.span,
          directive.arguments,
          {
            for (var input in type.inputFields)
              input.name: (
                type: input.type,
                isOptional:
                    input.type is! GraphQLNonNullableType ||
                    input.defaultValue != null,
              ),
          },
        );
      }
    }

    for (var definition
        in operation.variableDefinitions?.variableDefinitions ??
            const <VariableDefinitionContext>[]) {
      checkDirectives(
        definition.directives,
        DirectiveLocation.variableDefinition,
      );
    }

    var visited = <(String?, GraphQLType)>{};
    void check(SelectionSetContext selectionSet, GraphQLType type) {
      for (var selection in selectionSet.selections) {
        if (selection.field case var field?) {
          checkDirectives(field.directives, DirectiveLocation.field);
          var name = field.fieldName.alias?.name ?? field.fieldName.name;
          var definition = name == '__typename'
              ? _typenameField
              : type is GraphQLObjectType
              ? type.fields.firstWhereOrNull((f) => f.name == name)
              : null;
          if (definition == null) {
            report(
              'Cannot query field "$name" on type "${type.name}".',
              field.fieldName.span,
            );
            continue;
          }
          checkArguments(
            'field "$name"',
            field.fieldName.span,
            field.arguments,
            {
              for (var input in definition.inputs)
                input.name: (
                  type: input.type,
                  isOptional:
                      input.type is! GraphQLNonNullableType ||
                      input.defaultValue != null ||
                      input.defaultsToNull,
                ),
            },
          );
          var fields = field.selectionSet;
          var inner = _innermost(definition.type);
          if (inner is GraphQLObjectType || inner is GraphQLUnionType) {
            if (fields != null) {
              check(fields, inner);
            } else {
              report(
                'Field "$name" must have a selection of the fields of type '
                '"${inner.name}".',
                field.fieldName.span,
              );
            }
          } else if (fields != null) {
            report(
              'Field "$name" cannot have a selection, since type "${inner.name}" '
              'has no fields.',
              field.fieldName.span,
            );
          }
        } else if (selection.fragmentSpread case var spread?) {
          checkDirectives(spread.directives, DirectiveLocation.fragmentSpread);
          var fragment = _fragmentsOf(document)[spread.name];
          if (fragment == null) {
            report('Unknown fragment "${spread.name}".', spread.span);
            continue;
          }
          var on = typeOf(fragment.typeCondition, type);
          if (on != null && visited.add((fragment.name, on))) {
            checkDirectives(
              fragment.directives,
              DirectiveLocation.fragmentDefinition,
            );
            check(fragment.selectionSet, on);
          }
        } else if (selection.inlineFragment case var fragment?) {
          checkDirectives(
            fragment.directives,
            DirectiveLocation.inlineFragment,
          );
          var condition = fragment.typeCondition;
          var on = condition == null ? type : typeOf(condition, type);
          if (on != null) check(fragment.selectionSet, on);
        }
      }
    }

    checkDirectives(
      operation.directives,
      operation.isMutation
          ? DirectiveLocation.mutation
          : operation.isSubscription
          ? DirectiveLocation.subscription
          : DirectiveLocation.query,
    );
    check(operation.selectionSet, root);
    if (errors.isNotEmpty) throw GraphQLException(errors);

    _MergeCheck(
      _fragmentsOf(document),
      typeOf,
      _innermost,
      maxFields,
    ).check(operation.selectionSet, root);
  }

  static final _typenameField = GraphQLObjectField(
    '__typename',
    graphQLString.nonNullable(),
    resolve: null,
  );

  /// The names of the fields that an input object within [value] repeats.
  Iterable<Token> _repeatedFieldsIn(InputValueContext value) sync* {
    if (value is ListValueContext) {
      yield* value.values.expand(_repeatedFieldsIn);
    }
    if (value is ObjectValueContext) {
      var names = <String>{};
      for (var field in value.fields) {
        if (!names.add(field.nameToken.text)) yield field.nameToken;
        yield* _repeatedFieldsIn(field.value);
      }
    }
  }

  /// The error of [variable], of type [declared], as the argument [name] of
  /// [type].
  GraphQLException _misfit(
    VariableContext variable,
    TypeContext declared,
    String name,
    GraphQLType type,
  ) => GraphQLException.fromSourceSpan(
    'Variable "\$${variable.name}" of type "${declared.span.text}" cannot '
    'be used for argument "$name" of type "$type".',
    variable.span,
  );

  /// Validates [input], the value of [source], for the argument [name] of
  /// [owner], and converts it to a Dart value of [type].
  Object? _coerceInput(
    String name,
    GraphQLType type,
    String owner,
    InputValueContext source,
    Object? input,
  ) {
    // An explicit null is a value of any nullable type.
    if (input == null && type is! GraphQLNonNullableType) return null;

    var location = _locationOf(source.span!);
    var message =
        'Type coercion error for value of argument "$name" of $owner.';
    type = GraphQLListType.holding(type, input);
    try {
      var validation = type.validate(name, input);
      if (validation.successful) return type.deserialize(validation.value);
      throw _errorsAt(['$message ($input)', ...validation.errors], location);
    } on TypeError catch (e) {
      throw _errorsAt(['$message [$input]', '$e'], location);
    }
  }

  /// The [value] an argument of [type] has by default, with the defaults of the
  /// fields of input objects in it.
  Object? _defaultOf(GraphQLType type, Object? value) {
    if (value == null || _innermost(type) is! GraphQLInputObjectType) {
      return value;
    }
    var validation = type.validate('default', type.serialize(value));
    return validation.successful ? type.deserialize(validation.value) : value;
  }

  /// The variables that [value] is, or has within its lists and objects.
  Iterable<VariableContext> _variablesIn(InputValueContext? value) =>
      switch (value) {
        VariableContext() => [value],
        ListValueContext(:var values) => values.expand(_variablesIn),
        ObjectValueContext(:var fields) => fields.expand(
          (field) => _variablesIn(field.value),
        ),
        _ => const [],
      };

  /// The value of [value], given the [variables] that have one.
  ///
  /// A field of an input object whose variable has none is left out, so that it
  /// takes its default.
  Object? _inputOf(InputValueContext value, Map<String, dynamic> variables) =>
      switch (value) {
        ListValueContext(:var values) => [
          for (var item in values) _inputOf(item, variables),
        ],
        ObjectValueContext(:var fields) => {
          for (var ObjectFieldContext(:nameToken, :value) in fields)
            if (value is! VariableContext || variables.containsKey(value.name))
              nameToken.text: _inputOf(value, variables),
        },
        _ => value.computeValue(variables),
      };

  /// Throws the error of a variable in [value] whose `@jsonpath` led to a value
  /// that does not fit it, or was not read yet.
  void _checkRead(
    InputValueContext value,
    Map<String?, dynamic> variableValues,
  ) {
    var failures = _variables[variableValues]?.failures;
    for (var variable in _variablesIn(value)) {
      if (failures?[variable.name] case var failure?) throw failure;
      if (variableValues[variable.name] case JsonPathArgument(:var path)) {
        throw GraphQLException.fromSourceSpan(
          'Variable "\$${variable.name}" has no value yet: select "$path" '
          'before the fields that use it.',
          variable.span,
        );
      }
    }
  }

  /// The type within any lists and non-null types that [type] is made of.
  GraphQLType _innermost(GraphQLType type) => switch (type) {
    GraphQLNonNullableType(:var ofType) => _innermost(ofType),
    GraphQLListType(:var ofType) => _innermost(ofType),
    _ => type,
  };

  GraphExceptionErrorLocation _locationOf(FileSpan span) =>
      GraphExceptionErrorLocation.fromSourceLocation(span.start);

  /// Throws [e] as a [GraphQLException].
  Never _throw(Object e, StackTrace stackTrace) => Error.throwWithStackTrace(
    e is GraphQLException ? e : GraphQLException(_errorsOf(e, stackTrace)),
    stackTrace,
  );

  /// The exception of a resolver's value that cannot be output: its [message],
  /// and the [details], which quote the value, only for the logs.
  GraphQLException _invalidValue(String message, String details) =>
      GraphQLException([
        GraphQLExceptionError(
          showInternalErrors ? details : message,
          originalError: StateError(details),
          stackTrace: StackTrace.current,
        ),
      ]);

  /// The errors of [e], thrown while resolving the field at [path] of the
  /// response, selected by [field]. Those that already have a path, of a field
  /// within it, keep it.
  List<GraphQLExceptionError> _errorsOf(
    Object e,
    StackTrace stackTrace, [
    List<Object>? path,
    SelectionContext? field,
  ]) {
    var span = field?.field?.fieldName.span;
    var errors = e is GraphQLException
        ? e.errors
        : [
            GraphQLExceptionError(
              showInternalErrors ? e.toString() : 'Internal server error',
              originalError: e,
              stackTrace: stackTrace,
            ),
          ];
    return [
      for (var error in errors)
        error.path != null
            ? error
            : GraphQLExceptionError(
                error.message,
                locations: error.locations.isEmpty && span != null
                    ? [_locationOf(span)]
                    : error.locations,
                path: path,
                originalError: error.originalError,
                stackTrace: error.stackTrace,
              ),
    ];
  }

  /// Runs [resolve] for the value at [path] of the response, of [type].
  ///
  /// If it throws, its errors are added to [errors] and the value is `null`; or
  /// if [type] is non-null, thrown again, to make its parent `null` instead.
  /// Without [errors], whatever it throws is thrown again.
  Future<dynamic> _nullOnError(
    GraphQLType type,
    SelectionContext field,
    List<Object> path,
    List<GraphQLExceptionError>? errors,
    Future<dynamic> Function() resolve,
  ) async {
    try {
      return await resolve();
    } catch (e, st) {
      if (errors == null) rethrow;
      var located = _errorsOf(e, st, path, field);
      if (type is GraphQLNonNullableType) throw GraphQLException(located);
      errors.addAll(located);
      return null;
    }
  }

  /// Throws if a fragment of [document] spreads itself, directly or through
  /// others: on data that refers back to itself, it would never end. So does
  /// one nested deeper than [_maxDepth] with its fragments, which could overflow
  /// the stack.
  void _checkFragmentCycles(DocumentContext document) {
    var fragments = _fragmentsOf(document);
    var open = <String?>{};
    // How deep each fragment checked is nested.
    var checked = <String?, int>{};

    // How deep [selectionSet], within [depth] others, is nested.
    int check(SelectionSetContext? selectionSet, int depth) {
      if (selectionSet == null) return 0;
      void checkDepth(int depth, FileSpan? span) {
        if (depth <= _maxDepth) return;
        throw GraphQLException.fromSourceSpan(
          'The document is nested more than $_maxDepth levels deep.',
          span!,
        );
      }

      checkDepth(depth + 1, selectionSet.span);
      var inner = 0;
      for (var selection in selectionSet.selections) {
        inner = max(inner, check(selection.field?.selectionSet, depth + 1));
        inner = max(
          inner,
          check(selection.inlineFragment?.selectionSet, depth + 1),
        );

        var spread = selection.fragmentSpread;
        var fragment = fragments[spread?.name];
        if (spread == null || fragment == null) continue;
        var name = fragment.name;
        if (open.contains(name)) {
          throw GraphQLException.fromSourceSpan(
            'Cannot spread fragment "$name" within itself.',
            spread.span!,
          );
        }
        var levels = checked[name];
        if (levels == null) {
          open.add(name);
          levels = checked[name] = check(fragment.selectionSet, depth + 1);
          open.remove(name);
        }
        checkDepth(depth + 1 + levels, spread.span);
        inner = max(inner, levels);
      }
      return inner + 1;
    }

    for (var MapEntry(key: name, value: fragment) in fragments.entries) {
      if (checked.containsKey(name)) continue;
      open.add(name);
      checked[name] = check(fragment.selectionSet, 0);
      open.remove(name);
    }
    for (var definition in document.definitions) {
      if (definition is OperationDefinitionContext) {
        check(definition.selectionSet, 0);
      }
    }
  }

  /// How deep requests can be nested: the limit of the [Parser].
  static const _maxDepth = 500;

  /// Whether lists and objects are nested more than [levels] deep in [value].
  static bool _isDeeperThan(int levels, Object? value) {
    var items = switch (value) {
      Map() => value.values,
      List() => value,
      _ => null,
    };
    if (items == null) return false;
    return levels == 0 || items.any((v) => _isDeeperThan(levels - 1, v));
  }

  /// The operation to run: [operationName], or the only one of [document].
  OperationDefinitionContext getOperation(
    DocumentContext document,
    String? operationName,
  ) {
    var ops = document.definitions.whereType<OperationDefinitionContext>();
    if (ops.isEmpty) {
      throw GraphQLException.fromMessage(
        'This document does not define any operations.',
      );
    } else if (operationName == null) {
      return ops.length == 1
          ? ops.first
          : throw GraphQLException.fromMessage(
              'Must provide operation name if query contains multiple '
              'operations.',
            );
    } else {
      return ops.firstWhere(
        (d) => d.name == operationName,
        orElse: (() => throw GraphQLException.fromMessage(
          'Missing required operation "$operationName".',
        )),
      );
    }
  }

  /// Validates [variableValues] against the variables [operation] defines, and
  /// converts them to Dart values.
  Map<String, dynamic> coerceVariableValues(
    GraphQLSchema schema,
    OperationDefinitionContext operation,
    Map<String, dynamic> variableValues,
  ) {
    var coercedValues = <String, dynamic>{};
    var variables = _variables[coercedValues] = _Variables();
    var variableDefinitions =
        operation.variableDefinitions?.variableDefinitions ?? [];

    for (var variableDefinition in variableDefinitions) {
      var variableName = variableDefinition.variable.name;
      var variableType = variableDefinition.type;
      var defaultValue = variableDefinition.defaultValue;

      //if (variableName == null) {
      //  continue;
      //}
      // A given null is not replaced by the default.
      var isGiven = variableValues.containsKey(variableName);
      var value = isGiven
          ? variableValues[variableName]
          : defaultValue?.value.computeValue(variableValues);
      dynamic toSet;

      final jp = getDirectiveValue(
        'jsonpath',
        'path',
        variableDefinition,
        variableValues,
      );

      if (value == null) {
        if (!variableType.isNullable && jp == null) {
          throw GraphQLException.fromSourceSpan(
            'Missing required variable "$variableName".',
            variableDefinition.span,
          );
        }
      } else {
        toSet = _coerceVariable(variableDefinition, value);
      }

      if (jp != null) {
        toSet = JsonPathArgument(jp, variableDefinition, toSet, coercedValues);
      }

      coercedValues[variableName] = toSet;
      variables.types[variableName] = variableType;
      variables.given[variableName] = value;
      if (jp != null) {
        variables.inputs[variableName] = toSet;
      } else if (isGiven || defaultValue != null) {
        variables.inputs[variableName] = value;
      }
    }

    return coercedValues;
  }

  /// Validates [value], which is not `null`, against the type of [definition],
  /// and converts it to a Dart value.
  dynamic _coerceVariable(VariableDefinitionContext definition, Object value) {
    if (_isDeeperThan(_maxDepth, value)) {
      throw GraphQLException.fromSourceSpan(
        'The value of variable "${definition.variable.name}" is nested more '
        'than $_maxDepth levels deep.',
        definition.span,
      );
    }
    var type = convertType(definition.type);
    var validation = type.validate(definition.variable.name, value);
    if (!validation.successful) {
      throw _errorsAt(validation.errors, _locationOf(definition.span));
    }
    // Deserialize the validated value, which carries coercions such as Int to
    // Float, rather than the raw input.
    return type.deserialize(validation.value);
  }

  GraphQLException _errorsAt(
    List<String> messages,
    GraphExceptionErrorLocation location,
  ) => GraphQLException([
    for (var message in messages)
      GraphQLExceptionError(message, locations: [location]),
  ]);

  /// Whether a variable declared as [declared] can be the value of an argument
  /// of [type].
  ///
  /// Nullness is left to [_hasForbiddenNull], which looks at the value. `ID`
  /// and `String` stand for each other, as their values are the same.
  bool _variableFits(TypeContext declared, GraphQLType type) {
    if (type is GraphQLNonNullableType) type = type.ofType;
    var listType = declared.listType;
    if (listType != null) {
      return type is GraphQLListType &&
          _variableFits(listType.innerType, type.ofType);
    }
    var name = declared.typeName?.name;
    return switch (type.name) {
      'String' || 'ID' => name == 'String' || name == 'ID',
      // convertType takes both names for a Date, unless the schema has a
      // DateTime of its own.
      'Date' =>
        name == 'Date' ||
            (name == 'DateTime' &&
                !customTypes.any((t) => t.name == 'DateTime')),
      var expected => expected != null && name == expected,
    };
  }

  /// Whether [value] is, or has an item that is, `null` where [type] does not
  /// allow it.
  bool _hasForbiddenNull(GraphQLType type, Object? value) {
    if (value == null) return type is GraphQLNonNullableType;
    if (type is GraphQLNonNullableType) type = type.ofType;
    return type is GraphQLListType &&
        value is Iterable &&
        value.any(
          (item) => _hasForbiddenNull((type as GraphQLListType).ofType, item),
        );
  }

  /// Whether [type], or that of its items, restricts a built-in type whose name
  /// it has, as `graphQLPositiveInt` does `Int`.
  bool _isRestricted(GraphQLType type) => switch (type) {
    GraphQLNonNullableType(:var ofType) => _isRestricted(ofType),
    GraphQLListType(:var ofType) => _isRestricted(ofType),
    GraphQLType(name: 'Int') => type != graphQLInt,
    GraphQLType(name: 'Float') => type != graphQLFloat,
    GraphQLType(name: 'String') => type != graphQLString,
    GraphQLType(name: 'ID') => type != graphQLId,
    _ => false,
  };

  /// A copy of [variableValues], whose `@jsonpath` variables are read anew.
  Map<String, dynamic> _copyOf(Map<String, dynamic> variableValues) {
    var copy = <String, dynamic>{};
    var variables = _variables[variableValues];
    if (variables != null) {
      variables = _variables[copy] = _Variables._copy(variables);
    }
    for (var MapEntry(key: name, :value) in variableValues.entries) {
      if (value is JsonPathArgument) {
        value = JsonPathArgument(
          value.path,
          value.definition,
          value.defaultValue,
          copy,
        );
        variables?.inputs[name] = value;
      }
      copy[name] = value;
    }
    return copy;
  }

  /// The `@jsonpath` variables in [map], each as its path followed by the
  /// [JsonPathArgument] to complete. They are only ever top-level variable
  /// values: nested values come from the client's input.
  List<List> makeLazy(Map<String, dynamic> map) => [
    for (final val in map.values)
      if (val is JsonPathArgument) [...val.splitted, val],
  ];

  /// Executes a query and returns its data.
  ///
  /// The errors of a nullable field are added to [errors], and it is `null`;
  /// without [errors], they are thrown.
  Future<Map<String, dynamic>> executeQuery(
    DocumentContext document,
    OperationDefinitionContext query,
    GraphQLSchema schema,
    Map<String, dynamic> variableValues,
    initialValue,
    Map<String, dynamic> globalVariables, {
    List<GraphQLExceptionError>? errors,
  }) async {
    var queryType = schema.queryType;
    var selectionSet = query.selectionSet;

    return await executeSelectionSet(
      document,
      selectionSet,
      queryType,
      initialValue,
      variableValues,
      globalVariables,
      lazy: makeLazy(variableValues),
      errors: errors,
    );
  }

  /// Executes a mutation, its fields one after the other, and returns its data.
  ///
  /// The errors of a nullable field are added to [errors], and it is `null`;
  /// without [errors], they are thrown.
  Future<Map<String, dynamic>> executeMutation(
    DocumentContext document,
    OperationDefinitionContext mutation,
    GraphQLSchema schema,
    Map<String, dynamic> variableValues,
    initialValue,
    Map<String, dynamic> globalVariables, {
    List<GraphQLExceptionError>? errors,
  }) async {
    var mutationType = schema.mutationType;

    if (mutationType == null) {
      throw GraphQLException.fromMessage(
        'The schema does not define a mutation type.',
      );
    }

    var selectionSet = mutation.selectionSet;
    return await executeSelectionSet(
      document,
      selectionSet,
      mutationType,
      initialValue,
      variableValues,
      globalVariables,
      lazy: makeLazy(variableValues),
      errors: errors,
    );
  }

  /// Starts a subscription and returns the stream of its results.
  Future<Stream<Map<String, dynamic>>> subscribe(
    DocumentContext document,
    OperationDefinitionContext subscription,
    GraphQLSchema schema,
    Map<String, dynamic> variableValues,
    Map<String, dynamic> globalVariables,
    initialValue,
  ) async {
    Stream sourceStream;
    try {
      sourceStream = await createSourceEventStream(
        document,
        subscription,
        schema,
        variableValues,
        initialValue,
        globalVariables: globalVariables,
      );
    } catch (e, st) {
      _throw(e, st);
    }
    return mapSourceToResponseEvent(
      sourceStream,
      subscription,
      schema,
      document,
      initialValue,
      variableValues,
      globalVariables,
    ).handleError(_throw);
  }

  /// The stream of events of the only root field of [subscription], whose
  /// resolver finds [globalVariables] among its arguments.
  Future<Stream> createSourceEventStream(
    DocumentContext document,
    OperationDefinitionContext subscription,
    GraphQLSchema schema,
    Map<String?, dynamic> variableValues,
    initialValue, {
    Map<String, dynamic> globalVariables = const {},
  }) {
    var selectionSet = subscription.selectionSet;
    var subscriptionType = schema.subscriptionType;
    if (subscriptionType == null) {
      throw GraphQLException.fromSourceSpan(
        'The schema does not define a subscription type.',
        subscription.span!,
      );
    }
    var groupedFieldSet = collectFields(
      document,
      subscriptionType,
      selectionSet,
      variableValues,
    );
    if (groupedFieldSet.length != 1) {
      throw GraphQLException.fromSourceSpan(
        'The grouped field set from this query must have exactly one entry.',
        selectionSet.span!,
      );
    }
    var fields = groupedFieldSet.entries.first.value;
    var fieldName =
        fields.first.field!.fieldName.alias?.name ??
        fields.first.field!.fieldName.name;
    var field = fields.first;
    var argumentValues = coerceArgumentValues(
      subscriptionType,
      field,
      variableValues,
    );
    return resolveFieldEventStream(subscriptionType, initialValue, fieldName, {
      ...globalVariables,
      ...argumentValues,
    });
  }

  /// Maps each event of [sourceStream] to an execution result.
  Stream<Map<String, dynamic>> mapSourceToResponseEvent(
    Stream sourceStream,
    OperationDefinitionContext subscription,
    GraphQLSchema schema,
    DocumentContext document,
    initialValue,
    Map<String, dynamic> variableValues,
    Map<String, dynamic> globalVariables,
  ) {
    // Not an `async*` loop, whose cancellation would wait for the source's
    // next event: a cancelled subscription stops listening to its source at
    // once. The future of its cancellation waits for the event being resolved,
    // so that what its resolvers use can be released after it.
    Future<void>? running;
    return sourceStream
        .asyncMap((event) {
          var result = executeSubscriptionEvent(
            document,
            subscription,
            schema,
            event,
            variableValues,
            globalVariables,
          );
          running = result.then<void>((_) {}, onError: (_) {});
          return result;
        })
        .transform(
          StreamTransformer(
            (events, cancelOnError) => _EventSubscription(
              events.listen(null, cancelOnError: cancelOnError),
              () => running,
            ),
          ),
        );
  }

  /// Executes [subscription] on one event, given as [initialValue].
  ///
  /// Returns its `data`, and its `errors` if any field failed.
  Future<Map<String, dynamic>> executeSubscriptionEvent(
    DocumentContext document,
    OperationDefinitionContext subscription,
    GraphQLSchema schema,
    initialValue,
    Map<String, dynamic> variableValues,
    Map<String, dynamic> globalVariables,
  ) async {
    var selectionSet = subscription.selectionSet;
    var subscriptionType = schema.subscriptionType;
    if (subscriptionType == null) {
      throw GraphQLException.fromSourceSpan(
        'The schema does not define a subscription type.',
        subscription.span!,
      );
    }
    // Its own, as a `@jsonpath` variable has another value in each event.
    variableValues = _copyOf(variableValues);
    var errors = <GraphQLExceptionError>[];
    Object? data;
    try {
      data = await executeSelectionSet(
        document,
        selectionSet,
        subscriptionType,
        initialValue,
        variableValues,
        globalVariables,
        lazy: makeLazy(variableValues),
        errors: errors,
      );
    } catch (e, st) {
      errors.addAll(_errorsOf(e, st));
    }
    var event = {
      'data': data,
      if (errors.isNotEmpty) 'errors': [for (var e in errors) e.toJson()],
    };
    if (errors.isNotEmpty) _eventErrors[event] = errors;
    return event;
  }

  /// Calls the resolver of a subscription field; a result that is not a
  /// [Stream] becomes a stream of that one event.
  Future<Stream> resolveFieldEventStream(
    GraphQLObjectType subscriptionType,
    rootValue,
    String? fieldName,
    Map<String, dynamic> argumentValues,
  ) async {
    var field = subscriptionType.fields.firstWhere(
      (f) => f.name == fieldName,
      orElse: () {
        throw GraphQLException.fromMessage(
          'No subscription field named "$fieldName" is defined.',
        );
      },
    );
    var resolver = field.resolve!;
    var result = await resolver(rootValue, argumentValues);
    if (result is Stream) {
      return result;
    } else {
      return Stream.fromIterable([result]);
    }
  }

  /// Gives the variable of [argument] the [value] at its path, or if that is
  /// `null`, its default.
  void _fill(JsonPathArgument argument, Object? value) {
    var name = argument.definition.variable.name;
    var variables = _variables[argument.variableValues];
    try {
      argument.complete(
        value == null ? null : _coerceVariable(argument.definition, value),
      );
    } on GraphQLException catch (e) {
      // The field that was read did not fail: those that use it do.
      if (variables == null) rethrow;
      argument.complete(null);
      variables.failures[name] = e;
    }
    var input = value ?? variables?.given[name];
    if (input != null) {
      variables?.inputs[name] = input;
    } else {
      variables?.inputs.remove(name);
    }
  }

  /// Resolves the fields [selectionSet] selects on [objectValue], one after the
  /// other. Fields that [objectType] does not define are left out.
  ///
  /// The errors of a nullable field are added to [errors], with its path within
  /// [path], and it is `null`; without [errors], they are thrown.
  Future<Map<String, dynamic>> executeSelectionSet(
    DocumentContext document,
    SelectionSetContext selectionSet,
    GraphQLObjectType? objectType,
    objectValue,
    Map<String, dynamic> variableValues,
    Map<String, dynamic> globalVariables, {
    List<List> lazy = const [],
    GraphQLObjectType? parentType,
    List<Object> path = const [],
    List<GraphQLExceptionError>? errors,
  }) async {
    var groupedFieldSet = collectFields(
      document,
      objectType!,
      selectionSet,
      variableValues,
      parentType: parentType,
    );
    var resultMap = <String, dynamic>{};

    for (var responseKey in groupedFieldSet.keys) {
      if (responseKey == null) {
        continue;
      }

      final nextLazy = <List>[];
      final doneLazy = <List>[];

      for (final l in lazy) {
        if (l.first == responseKey) {
          // A copy, as what is left of the path is only for this field, not
          // for the ones after it.
          final rest = l.sublist(1);
          (rest.length > 1 ? nextLazy : doneLazy).add(rest);
        }
      }

      // Fields of one response key are merged: resolved once, with all their
      // selection sets, so a repeated mutation does not run twice.
      final fields = groupedFieldSet[responseKey]!;
      final fieldNameContext = fields.first.field?.fieldName;
      final fieldName = fieldNameContext?.alias?.name ?? fieldNameContext?.name;
      dynamic value;

      if (fieldName == '__typename') {
        if (objectType.isInterface) {
          throw GraphQLException(
            _errorsOf(
              GraphQLException.fromMessage(
                'Cannot tell which type of "${objectType.name}" this is, as it '
                'fits several. Give the Map a "__typename", or the types an '
                'isTypeOf callback.',
              ),
              StackTrace.current,
              [...path, responseKey],
              fields.first,
            ),
          );
        }
        value = objectType.name;
      } else {
        final fieldType = objectType.fields
            .firstWhereOrNull((f) => f.name == fieldName)
            ?.type;

        if (fieldType == null) {
          continue;
        }

        final fieldPath = [...path, responseKey];
        value = await _nullOnError(
          fieldType,
          fields.first,
          fieldPath,
          errors,
          () => executeField(
            document,
            fieldName,
            objectType,
            objectValue,
            fields,
            fieldType,
            variableValues,
            globalVariables,
            lazy: nextLazy,
            path: fieldPath,
            errors: errors,
          ),
        );
      }

      resultMap[responseKey] = value;

      for (final lz in doneLazy) {
        _fill(lz.last as JsonPathArgument, value);
      }
      for (final lz in nextLazy) {
        // The path goes on within this field, but ended at a null or a list.
        final argument = lz.last as JsonPathArgument;
        final name = argument.definition.variable.name;
        if (identical(argument.variableValues[name], argument)) {
          _fill(argument, null);
        }
      }
    }

    return resultMap;
  }

  /// Resolves one field, given all its selections, and completes its value.
  Future executeField(
    DocumentContext document,
    String? fieldName,
    GraphQLObjectType objectType,
    dynamic objectValue,
    List<SelectionContext> fields,
    GraphQLType fieldType,
    Map<String, dynamic> variableValues,
    Map<String, dynamic> globalVariables, {
    List<List> lazy = const [],
    List<Object> path = const [],
    List<GraphQLExceptionError>? errors,
  }) async {
    var field = fields[0];
    var argumentValues = coerceArgumentValues(
      objectType,
      field,
      variableValues,
    );
    var resolvedValue = await resolveFieldValue(
      objectType,
      objectValue,
      fieldName,
      Map<String, dynamic>.from(globalVariables)..addAll(argumentValues),
    );
    return completeValue(
      document,
      fieldName,
      fieldType,
      fields,
      resolvedValue,
      variableValues,
      globalVariables,
      lazy: lazy,
      path: path,
      errors: errors,
    );
  }

  /// Validates the arguments of [field] and converts them to Dart values.
  Map<String, dynamic> coerceArgumentValues(
    GraphQLObjectType objectType,
    SelectionContext field,
    Map<String?, dynamic> variableValues,
  ) {
    var coercedValues = <String, dynamic>{};
    var argumentValues = field.field?.arguments;
    var fieldName =
        field.field?.fieldName.alias?.name ?? field.field?.fieldName.name;
    var desiredField = objectType.fields.firstWhere(
      (f) => f.name == fieldName,
      orElse: (() => throw FormatException(
        '${objectType.name} has no field named "$fieldName".',
      )),
    );
    var argumentDefinitions = desiredField.inputs;

    for (var argumentDefinition in argumentDefinitions) {
      var argumentName = argumentDefinition.name;
      var argumentType = argumentDefinition.type;
      var defaultValue = argumentDefinition.defaultValue;

      var argumentValue = argumentValues?.firstWhereOrNull(
        (a) => a.name == argumentName,
      );

      final value = argumentValue?.value;
      if (value != null) {
        _checkRead(value, variableValues);
      }
      if (value is VariableContext) {
        final declared = _variables[variableValues]?.types[value.name];
        if (declared != null && !_variableFits(declared, argumentType)) {
          throw _misfit(value, declared, argumentName, argumentType);
        }
      }

      // A variable's value was already validated and coerced by
      // coerceVariableValues, so it is used as is instead of being coerced
      // again (which fails for enums, whose coerced values are Dart values).
      if (value is VariableContext && variableValues.containsKey(value.name)) {
        final variableValue = variableValues[value.name];

        if (variableValue != null) {
          if (_hasForbiddenNull(argumentType, variableValue)) {
            throw GraphQLException.fromSourceSpan(
              'Argument "$argumentName" of field "$fieldName" cannot have a '
              'null item.',
              value.span,
            );
          }
          // The variable was only validated as the built-in type.
          if (_isRestricted(argumentType)) {
            final validation = GraphQLListType.holding(
              argumentType,
              variableValue,
            ).validate(argumentName, variableValue);
            if (!validation.successful) {
              throw _errorsAt(
                validation.errors,
                GraphExceptionErrorLocation.fromSourceLocation(
                  value.span.start,
                ),
              );
            }
          }
          coercedValues[argumentName] = _listOf(
            argumentType,
            argumentName,
            _variables[variableValues]?.inputs[value.name],
            variableValue,
          );
          continue;
        }

        // An omitted variable falls back to the argument's default; null does
        // not.
        if (_variables[variableValues]?.inputs.containsKey(value.name) ??
            false) {
          if (argumentType is GraphQLNonNullableType) {
            throw GraphQLException.fromSourceSpan(
              'Argument "$argumentName" of field "$fieldName" cannot be null.',
              value.span,
            );
          }
          coercedValues[argumentName] = null;
          continue;
        }
        argumentValue = null;
      }

      if (argumentValue == null) {
        if (defaultValue != null || argumentDefinition.defaultsToNull) {
          coercedValues[argumentName] = _defaultOf(argumentType, defaultValue);
        } else if (argumentType is GraphQLNonNullableType) {
          throw GraphQLException.fromMessage(
            'Missing value for argument "$argumentName" of field "$fieldName".',
          );
        } else {
          continue;
        }
      } else {
        // Variables within a list or input object are validated with it, so
        // they are taken as given, not as the Dart values they convert to.
        final inputValue = _inputOf(
          argumentValue.value,
          _variables[variableValues]?.inputs ??
              variableValues as Map<String, dynamic>,
        );

        coercedValues[argumentName] = _coerceInput(
          argumentName,
          argumentType,
          'field "$fieldName"',
          argumentValue.value,
          inputValue,
        );
      }
    }

    return coercedValues;
  }

  /// The [value] of a variable for the argument [name] of [type].
  ///
  /// A list is converted from the variable's [input] by [type], so that it has
  /// its Dart type, such as `List<String>`, or `List<String?>` if it has null
  /// items, as a literal does.
  Object? _listOf(GraphQLType type, String name, Object? input, Object? value) {
    if (type is GraphQLNonNullableType) type = type.ofType;
    if (type is! GraphQLListType || input == null) return value;
    type = GraphQLListType.holding(type, input);
    var validation = type.validate(name, input);
    return validation.successful ? type.deserialize(validation.value!) : value;
  }

  /// The value of a field of [objectValue].
  ///
  /// It is read by name from a [Map] that has it; otherwise the field's resolver
  /// is called, or [defaultFieldResolver] if it has none and [objectValue] is
  /// not a [Map].
  Future<T?> resolveFieldValue<T>(
    GraphQLObjectType objectType,
    T objectValue,
    String? fieldName,
    Map<String, dynamic> argumentValues,
  ) async {
    final field = objectType.fields.firstWhere((f) => f.name == fieldName);
    final fieldResolve = field.resolve;

    // The resolver of a subscription gives its events, not a field of them.
    if (objectValue is Map &&
        (fieldResolve == null ||
            objectValue.containsKey(fieldName) ||
            identical(objectType, _schema.subscriptionType))) {
      return objectValue[fieldName] as T;
    } else if (fieldResolve == null) {
      if (defaultFieldResolver != null) {
        return await defaultFieldResolver!(
          objectValue,
          fieldName,
          argumentValues,
        );
      }
      if (objectValue == null) return null;
      throw GraphQLException.fromMessage(
        'Cannot resolve field "$fieldName" of type "${objectType.name}" from '
        'a ${objectValue.runtimeType}: it is not a Map, and the field has no '
        'resolver. Return a Map, give the field a resolve callback, or pass a '
        'defaultFieldResolver to GraphQL.',
      );
    } else {
      return await fieldResolve(objectValue, argumentValues) as T?;
    }
  }

  /// Converts [result], the value of a field, to its output form of
  /// [fieldType].
  Future completeValue(
    DocumentContext document,
    String? fieldName,
    GraphQLType fieldType,
    List<SelectionContext> fields,
    dynamic result,
    Map<String, dynamic> variableValues,
    Map<String, dynamic> globalVariables, {
    List<List> lazy = const [],
    List<Object> path = const [],
    List<GraphQLExceptionError>? errors,
  }) async {
    if (fieldType is GraphQLNonNullableType) {
      var innerType = fieldType.ofType;
      var completedResult = await completeValue(
        document,
        fieldName,
        innerType,
        fields,
        result,
        variableValues,
        globalVariables,
        lazy: lazy,
        path: path,
        errors: errors,
      );

      if (completedResult == null) {
        throw GraphQLException.fromMessage(
          'Null value provided for non-nullable field "$fieldName".',
        );
      } else {
        return completedResult;
      }
    }

    if (result == null) {
      return null;
    }

    if (fieldType is GraphQLListType) {
      if (result is! Iterable) {
        var message = 'Value of field "$fieldName" must be a list or iterable';
        throw _invalidValue('$message.', '$message, got $result instead.');
      }

      var innerType = fieldType.ofType;

      // Future.wait also handles the errors after the first, which would
      // otherwise be uncaught, and could end the program.
      return await Future.wait([
        for (var (i, resultItem) in result.indexed)
          _nullOnError(
            innerType,
            fields.first,
            [...path, i],
            errors,
            () => completeValue(
              document,
              '(item in "$fieldName")',
              innerType,
              fields,
              resultItem,
              variableValues,
              globalVariables,
              path: [...path, i],
              errors: errors,
            ),
          ),
      ]);
    }

    if (fieldType is GraphQLScalarType) {
      try {
        final ret = fieldType.serialize(result);

        return ret;
      } on TypeError {
        // A value already in its serialized form, such as a Date's ISO 8601
        // string from a service that stores dates as text, is accepted if
        // valid, and written as the type writes its values, so that a Date
        // is in one format whatever form it came in.
        final converted = fieldType.convert(result);
        if (converted != null &&
            fieldType.validate(fieldName ?? '', converted).successful) {
          // An enum's name is already as it is written; two names of one
          // value keep theirs.
          if (fieldType is GraphQLEnumType) return converted;
          try {
            return fieldType.serialize(fieldType.deserialize(converted));
          } catch (_) {
            return converted;
          }
        }
        var message =
            'Value of field "$fieldName" must be ${fieldType.valueType}';
        throw _invalidValue(
          '$message.',
          '$message, got $result (${result.runtimeType}) instead.',
        );
      }
    }

    if (fieldType is GraphQLObjectType || fieldType is GraphQLUnionType) {
      GraphQLObjectType objectType;

      if (fieldType is GraphQLObjectType && !fieldType.isInterface) {
        objectType = fieldType;
      } else {
        objectType = resolveAbstractType(fieldName, fieldType, result);
      }

      //objectType = fieldType as GraphQLObjectType;
      var subSelectionSet = mergeSelectionSets(fields);
      return await executeSelectionSet(
        document,
        subSelectionSet,
        objectType,
        result,
        variableValues,
        globalVariables,
        lazy: lazy,
        parentType: fieldType is GraphQLObjectType ? fieldType : null,
        path: path,
        errors: errors,
      );
    }

    throw UnsupportedError('Unsupported type: $fieldType');
  }

  /// The object type of [result], among those of the interface or union [type].
  ///
  /// It is the one [GraphQLObjectType.typeOf] finds; failing that, the one that
  /// the `__typename` of a [Map] names, or that the [Map] is valid against.
  GraphQLObjectType resolveAbstractType(
    String? fieldName,
    GraphQLType type,
    dynamic result,
  ) {
    List<GraphQLObjectType> possibleTypes;

    if (type is GraphQLObjectType) {
      if (type.isInterface) {
        // Not the interfaces that extend this one: a value is of an object type.
        possibleTypes = [
          for (var t in type.possibleTypes)
            if (!t.isInterface) t,
        ];
        if (possibleTypes.isEmpty) possibleTypes = type.possibleTypes;
      } else {
        return type;
      }
    } else if (type is GraphQLUnionType) {
      possibleTypes = type.possibleTypes;
    } else {
      throw ArgumentError();
    }

    var found = GraphQLObjectType.typeOf(result, possibleTypes);
    if (found != null) return found;

    if (result is! Map) {
      if (possibleTypes.length == 1) return possibleTypes.single;
      throw GraphQLException.fromMessage(
        'Cannot tell which type of "${type.name}" a ${result.runtimeType} is, '
        'for field "$fieldName". Return a Map, or give the possible types an '
        'isTypeOf callback.',
      );
    }

    final fields = foldToStringDynamic(result);
    final typename = fields.remove('__typename');
    if (typename != null) {
      final named =
          possibleTypes.firstWhereOrNull(
            (t) => t.polymorphicName == typename,
          ) ??
          possibleTypes.firstWhereOrNull((t) => t.name == typename);
      if (named != null) return named;
    }

    final errors = <String>[];
    final types = <GraphQLObjectType>[];

    for (var t in possibleTypes) {
      try {
        var validation = t.validate(fieldName!, fields);

        if (validation.successful) {
          types.add(t);
        } else {
          errors.addAll(validation.errors);
        }
      } on GraphQLException catch (e) {
        errors.addAll(e.errors.map((e) => e.message));
      }
    }

    // It may hold what only its own fields can tell the type of, such as model
    // objects, which are resolved, and checked, after this.
    if (types.isEmpty) {
      types.addAll(possibleTypes.where((t) => _fits(t, fieldName!, fields)));
    }
    // It may also lack non-null fields that have a resolver, which is called.
    if (types.isEmpty) {
      types.addAll(
        possibleTypes.where(
          (t) => _fits(t, fieldName!, fields, withoutResolved: true),
        ),
      );
    }

    if (types.isNotEmpty) {
      if (types.length == 1) {
        return types.first;
      } else if (type is GraphQLObjectType) {
        return type;
      }
      throw GraphQLException.fromMessage(
        'Cannot tell which type of "${type.name}" the value of field '
        '"$fieldName" is, as it fits ${types.map((t) => '"${t.name}"').join(' and ')}. '
        'Give the Map a "__typename", or the types an isTypeOf callback.',
      );
    }

    throw _invalidValue(
      'The value of field "$fieldName" is not of type "$type".',
      ['Cannot convert value $result to type $type.', ...errors].join(' '),
    );
  }

  /// Whether [fields], the value of [fieldName], are those of [type], without
  /// looking into the objects among them.
  ///
  /// With [withoutResolved], they can lack those that have a resolver.
  bool _fits(
    GraphQLObjectType type,
    String fieldName,
    Map<String, dynamic> fields, {
    bool withoutResolved = false,
  }) {
    if (type.isInterface) return false;
    var plain = GraphQLObjectType(type.name, null);
    var plainFields = {...fields};
    for (var field in type.fields) {
      if (withoutResolved &&
          field.resolve != null &&
          !fields.containsKey(field.name)) {
        continue;
      }
      var inner = _innermost(field.type);
      if (inner is! GraphQLObjectType && inner is! GraphQLUnionType) {
        plain.fields.add(field);
        // An integer is an ID if no other type has a better match.
        if (inner == graphQLId && plainFields[field.name] != null) {
          plainFields.update(field.name, (v) => field.type.convert(v) ?? v);
        }
        continue;
      }
      var value = plainFields.remove(field.name);
      if (value == null
          ? field.type is GraphQLNonNullableType
          : !_hasShape(field.type, value)) {
        return false;
      }
    }
    return plain.validate(fieldName, plainFields).successful;
  }

  /// Whether [value] could be of [type], an object type or lists of one.
  bool _hasShape(GraphQLType type, Object? value) => switch (type) {
    GraphQLNonNullableType(:var ofType) => _hasShape(ofType, value),
    GraphQLListType(:var ofType) =>
      value is Iterable &&
          value.every((v) => v == null || _hasShape(ofType, v)),
    _ =>
      value is! Iterable && value is! String && value is! num && value is! bool,
  };

  /// Merges the selection sets of [fields], which share a response key.
  SelectionSetContext mergeSelectionSets(List<SelectionContext> fields) {
    var selections = <SelectionContext>[];

    for (var field in fields) {
      if (field.field?.selectionSet != null) {
        selections.addAll(field.field!.selectionSet!.selections);
      } else if (field.inlineFragment?.selectionSet != null) {
        selections.addAll(field.inlineFragment!.selectionSet.selections);
      }
    }

    return SelectionSetContext.merged(selections);
  }

  /// Groups the fields selected on [objectType] by response key, following
  /// fragments, `@skip` and `@include`.
  Map<String?, List<SelectionContext>> collectFields(
    DocumentContext document,
    GraphQLObjectType? objectType,
    SelectionSetContext selectionSet,
    Map<String?, dynamic> variableValues, {
    Set<String?>? visitedFragments,
    GraphQLObjectType? parentType,
  }) {
    var groupedFields = <String?, List<SelectionContext>>{};
    visitedFragments ??= {};

    for (var selection in selectionSet.selections) {
      // @skip and @include apply to fields, fragment spreads and inline
      // fragments.
      final Directives? holder =
          selection.field ??
          selection.fragmentSpread ??
          selection.inlineFragment;

      if (holder != null) {
        if (getDirectiveValue('skip', 'if', holder, variableValues) == true) {
          continue;
        }
        if (getDirectiveValue('include', 'if', holder, variableValues) ==
            false) {
          continue;
        }
      }

      if (selection.field != null) {
        var responseKey =
            selection.field!.fieldName.alias?.alias ??
            selection.field!.fieldName.name;
        var groupForResponseKey = groupedFields.putIfAbsent(
          responseKey,
          () => [],
        );
        groupForResponseKey.add(selection);
      } else if (selection.fragmentSpread != null) {
        var fragmentSpreadName = selection.fragmentSpread!.name;
        if (!visitedFragments.add(fragmentSpreadName)) continue;
        var fragment = _fragmentsOf(document)[fragmentSpreadName];

        if (fragment == null) continue;
        var fragmentType = fragment.typeCondition;
        if (!doesFragmentTypeApply(
          objectType,
          fragmentType,
          parentType: parentType,
        )) {
          continue;
        }
        var fragmentSelectionSet = fragment.selectionSet;
        var fragmentGroupFieldSet = collectFields(
          document,
          objectType,
          fragmentSelectionSet,
          variableValues,
          visitedFragments: visitedFragments,
          parentType: parentType,
        );

        for (var responseKey in fragmentGroupFieldSet.keys) {
          var fragmentGroup = fragmentGroupFieldSet[responseKey]!;
          var groupForResponseKey = groupedFields.putIfAbsent(
            responseKey,
            () => [],
          );
          groupForResponseKey.addAll(fragmentGroup);
        }
      } else if (selection.inlineFragment != null) {
        // An inline fragment without a type condition applies to any type.
        var fragmentType = selection.inlineFragment!.typeCondition;
        if (fragmentType != null &&
            !doesFragmentTypeApply(
              objectType,
              fragmentType,
              parentType: parentType,
            )) {
          continue;
        }
        var fragmentSelectionSet = selection.inlineFragment!.selectionSet;
        var fragmentGroupFieldSet = collectFields(
          document,
          objectType,
          fragmentSelectionSet,
          variableValues,
          visitedFragments: visitedFragments,
          parentType: parentType,
        );

        for (var responseKey in fragmentGroupFieldSet.keys) {
          var fragmentGroup = fragmentGroupFieldSet[responseKey]!;
          var groupForResponseKey = groupedFields.putIfAbsent(
            responseKey,
            () => [],
          );
          groupForResponseKey.addAll(fragmentGroup);
        }
      }
    }

    return groupedFields;
  }

  /// The value of argument [argumentName] of directive [name] on [holder], or
  /// `null` if either is missing.
  dynamic getDirectiveValue(
    String name,
    String argumentName,
    Directives holder,
    Map<String?, dynamic> variableValues,
  ) {
    var directive = holder.directives.firstWhereOrNull((d) {
      var vv = d.value;

      if (vv is VariableContext) {
        return vv.name == name;
      } else if (vv == null) {
        return d.nameToken?.text == name;
      } else {
        return vv.computeValue(variableValues as Map<String, dynamic>) == name;
      }
    });

    if (directive == null) return null;
    var argument = directive.arguments.firstWhereOrNull(
      (a) => a.name == argumentName,
    );
    if (argument == null) return null;

    var vv = argument.value;
    _checkRead(vv, variableValues);
    if (vv is VariableContext) {
      var vname = vv.name;
      if (!variableValues.containsKey(vname)) {
        throw GraphQLException.fromSourceSpan(
          'Unknown variable: "$vname"',
          vv.span,
        );
      }
      // Only a `@jsonpath` can leave such a variable without a value.
      var declared = _variables[variableValues]?.types[vname];
      if (variableValues[vname] == null && !(declared?.isNullable ?? true)) {
        throw GraphQLException.fromSourceSpan(
          'Variable "\$$vname" of directive "@$name" cannot be null.',
          vv.span,
        );
      }
      return variableValues[vname];
    }
    return vv.computeValue(variableValues as Map<String, dynamic>);
  }

  /// Whether a fragment on [fragmentType] applies to [objectType].
  bool doesFragmentTypeApply(
    GraphQLObjectType? objectType,
    TypeConditionContext fragmentType, {
    GraphQLObjectType? parentType,
  }) {
    if (identical(objectType, _schema.queryType)) objectType = _queryType;
    var name = fragmentType.typeName.name;
    if (objectType?.polymorphicName == name) return true;
    GraphQLType type;
    try {
      type = convertType(
        TypeContext(fragmentType.typeName, null),
        usePolymorphicName: true,
        parent: parentType ?? objectType,
      );
    } on ArgumentError {
      // The polymorphicName of another type, such as one of the same union.
      if (customTypes.any(
        (t) => t is GraphQLObjectType && t.polymorphicName == name,
      )) {
        return false;
      }
      rethrow;
    }
    if (type is GraphQLObjectType && !type.isInterface) {
      if (!objectType!.isInterface) {
        // Compared by name, as introspection extends a copy of the query type.
        return (type.name == objectType.name &&
                type.polymorphicName == objectType.polymorphicName) ||
            objectType.isImplementationOf(type);
      }
      // The object fits several types of the interface, so it is not known
      // which it is: the fragment applies if its fields can be read.
      for (var field in type.fields) {
        if (!objectType.fields.any((f) => f.name == field.name)) return false;
      }
      return true;
    } else if (type is GraphQLObjectType && type.isInterface) {
      return objectType!.isImplementationOf(type);
    } else if (type is GraphQLUnionType) {
      return type.possibleTypes.any((t) => objectType!.isImplementationOf(t));
    }

    return false;
  }
}

/// How many fields selections have, with those within them, how many of those
/// are of introspection, and whether they have one of [_MergeCheck._typeLists].
typedef _Counts = ({int fields, int introspected, bool hasTypeList});

/// Checks that the selections that share a response key are of one field, with
/// the same arguments, as they are resolved once.
///
/// Selections on different object types can differ, as only those of the type an
/// object has are resolved.
///
/// It also rejects a request that selects more fields than allowed, or nests
/// the lists of introspection.
class _MergeCheck {
  _MergeCheck(this._fragments, this._typeOf, this._innermost, this._maxFields);

  /// How many selections to look at before a request is rejected, so that one
  /// made to be slow to check is not. Far more than any real one has.
  static const _limit = 200000;

  /// The fields of `__Type` that are lists of what leads to other types.
  ///
  /// Each one within another multiplies the result by the size of the schema,
  /// so they cannot be nested, which tools do not need.
  static const _typeLists = {
    'fields',
    'interfaces',
    'possibleTypes',
    'inputFields',
  };

  /// How many fields of introspection a request can select. Each is resolved for
  /// every field of the schema, at worst. Tools select about 250.
  static const _maxIntrospected = 500;

  static const _Counts _nothing = (
    fields: 0,
    introspected: 0,
    hasTypeList: false,
  );

  /// Where counts of fields stop, so that they do not overflow.
  static const _countless = 1 << 40;

  final Map<String?, FragmentDefinitionContext> _fragments;
  final GraphQLType? Function(TypeConditionContext, GraphQLType) _typeOf;
  final GraphQLType Function(GraphQLType) _innermost;
  final int? _maxFields;

  final _ids = Map<SelectionSetContext, int>.identity();
  final _signatures = Map<FieldContext, String>.identity();
  final _checked = <String, _Counts>{};
  final _errors = <GraphQLExceptionError>[];
  var _count = 0;

  /// Throws if selections within [selectionSet], on [type], conflict, or are
  /// too many.
  void check(SelectionSetContext selectionSet, GraphQLType type) {
    var (:fields, :introspected, hasTypeList: _) = _check([
      (selectionSet, type),
    ]);
    if (_errors.isNotEmpty) throw GraphQLException(_errors);
    if (_maxFields case var most? when fields > most) {
      throw GraphQLException.fromMessage(
        'The request is too complex: it selects more than $most fields, '
        'counting those of a fragment each time it is used.',
      );
    }
    if (introspected > _maxIntrospected) {
      throw GraphQLException.fromMessage(
        'The request is too complex: it selects more than $_maxIntrospected '
        'fields of introspection.',
      );
    }
  }

  /// Checks [sets], which are merged, each on its type.
  ///
  /// Returns what they select, at most, for one object.
  _Counts _check(List<(SelectionSetContext, GraphQLType)> sets) {
    var ids = {
      for (var (set, type) in sets)
        '${_ids.putIfAbsent(set, () => _ids.length)} ${_nameOf(type)}',
    }.toList()..sort();
    var id = ids.join(',');
    if (_checked[id] case var checked?) return checked;

    var fields = <String, List<(FieldContext, GraphQLType)>>{};
    var spread = <String?>{};
    for (var (set, type) in sets) {
      _collect(set, type, fields, spread);
    }

    var count = 0, introspected = 0, hasTypeList = false;
    for (var MapEntry(:key, value: selections) in fields.entries) {
      count++;
      if (selections.length == 1 && selections.single.$1.selectionSet == null) {
        continue;
      }
      // Those on an interface or union can be merged with any of the others.
      var shared = <(FieldContext, GraphQLType)>[];
      var byType = <String, List<(FieldContext, GraphQLType)>>{};
      for (var selection in selections) {
        var (_, type) = selection;
        var isShared =
            type is! GraphQLObjectType ||
            type.isInterface ||
            type.possibleTypes.isNotEmpty;
        (isShared ? shared : byType[_nameOf(type)] ??= []).add(selection);
      }
      var most = 0, mostIntrospected = 0;
      for (var ofType in byType.isEmpty ? [shared] : byType.values) {
        var within = _checkMerged(
          key,
          byType.isEmpty ? shared : [...shared, ...ofType],
        );
        most = max(most, within.fields);
        mostIntrospected = max(mostIntrospected, within.introspected);
        hasTypeList |= within.hasTypeList;
      }
      count = min(count + most, _countless);
      introspected = min(introspected + mostIntrospected, _countless);
    }
    return _checked[id] = (
      fields: count,
      introspected: introspected,
      hasTypeList: hasTypeList,
    );
  }

  /// A name of [type] that differs from those of types that share its `name`.
  static String _nameOf(GraphQLType type) =>
      type is GraphQLObjectType && type.polymorphicName != null
      ? '${type.name}/${type.polymorphicName}'
      : '${type.name}';

  /// Checks [selections], which are resolved as one field for the response key
  /// [key], and then their own selections; returns the counts of [_check].
  _Counts _checkMerged(
    String key,
    List<(FieldContext, GraphQLType)> selections,
  ) {
    _add(selections.length);
    var (first, firstType) = selections.first;
    for (var (field, _) in selections.skip(1)) {
      if (_signature(field) == _signature(first)) continue;
      var name = _name(first), other = _name(field);
      _errors.add(
        GraphQLExceptionError(
          'Fields "$key" conflict, because '
          '${name == other ? 'their arguments differ' : '"$name" and "$other" are different fields'}. '
          'Give them different aliases.',
          locations: [
            for (var FieldContext(:fieldName) in [first, field])
              GraphExceptionErrorLocation.fromSourceLocation(
                fieldName.span!.start,
              ),
          ],
        ),
      );
      return _nothing;
    }

    var sets = [
      for (var (field, type) in selections)
        if (field.selectionSet case var set?)
          (
            set,
            _innermost(
              (type as GraphQLObjectType).fields
                  .firstWhere((f) => f.name == _name(field))
                  .type,
            ),
          ),
    ];
    if (sets.isEmpty) return _nothing;
    var (:fields, :introspected, :hasTypeList) = _check(sets);
    if (_name(first) case '__schema' || '__type') introspected = fields;
    if (firstType.name == '__Type' && _typeLists.contains(_name(first))) {
      if (hasTypeList) {
        throw GraphQLException.fromSourceSpan(
          'The request nests a list of introspection, such as "fields", within '
          'another.',
          first.fieldName.span!,
        );
      }
      hasTypeList = true;
    }
    return (
      fields: fields,
      introspected: introspected,
      hasTypeList: hasTypeList,
    );
  }

  /// Adds the fields of [set], on [type], to [fields] by response key, with
  /// those of its fragments, once each as [spread] tells.
  void _collect(
    SelectionSetContext set,
    GraphQLType type,
    Map<String, List<(FieldContext, GraphQLType)>> fields,
    Set<String?> spread,
  ) {
    _add(set.selections.length);
    for (var selection in set.selections) {
      if (selection.field case var field?) {
        var key = field.fieldName.alias?.alias ?? field.fieldName.name!;
        (fields[key] ??= []).add((field, type));
      } else if (selection.fragmentSpread case var fragmentSpread?) {
        if (!spread.add(fragmentSpread.name)) continue;
        var fragment = _fragments[fragmentSpread.name]!;
        var on = _typeOf(fragment.typeCondition, type);
        if (on != null) _collect(fragment.selectionSet, on, fields, spread);
      } else if (selection.inlineFragment case var fragment?) {
        var condition = fragment.typeCondition;
        var on = condition == null ? type : _typeOf(condition, type);
        if (on != null) _collect(fragment.selectionSet, on, fields, spread);
      }
    }
  }

  void _add(int count) {
    _count += count;
    if (_count > _limit) {
      throw GraphQLException.fromMessage(
        'The request is too complex: it selects too many fields.',
      );
    }
  }

  static String? _name(FieldContext field) =>
      field.fieldName.alias?.name ?? field.fieldName.name;

  /// The name and arguments of [field], the same for those that can be merged.
  String _signature(FieldContext field) => _signatures[field] ??= [
    _name(field)!,
    ...[for (var a in field.arguments) '${a.name}: ${_literal(a.value)}']
      ..sort(),
  ].join(', ');

  static String _literal(InputValueContext value) => switch (value) {
    VariableContext(:var name) => '\$$name',
    EnumValueContext(:var nameToken) => nameToken.text,
    ListValueContext(:var values) => '[${values.map(_literal).join(', ')}]',
    ObjectValueContext(:var fields) =>
      '{${([for (var f in fields) '${f.nameToken.text}: ${_literal(f.value)}']..sort()).join(', ')}}',
    // Not as JSON, which has no infinity, as of `1e999`.
    NumberValueContext(:var numberValue) => '$numberValue',
    _ => json.encode(value.computeValue(const {})),
  };
}

/// A subscription to the events of a GraphQL subscription, whose [cancel] also
/// waits for the event being resolved.
class _EventSubscription<T> implements StreamSubscription<T> {
  final StreamSubscription<T> _events;
  final Future<void>? Function() _running;

  _EventSubscription(this._events, this._running);

  @override
  Future<void> cancel() async {
    try {
      await _events.cancel();
    } finally {
      await _running();
    }
  }

  @override
  void onData(void Function(T data)? handleData) => _events.onData(handleData);

  @override
  void onError(Function? handleError) => _events.onError(handleError);

  @override
  void onDone(void Function()? handleDone) => _events.onDone(handleDone);

  @override
  void pause([Future<void>? resumeSignal]) => _events.pause(resumeSignal);

  @override
  void resume() => _events.resume();

  @override
  bool get isPaused => _events.isPaused;

  @override
  Future<E> asFuture<E>([E? futureValue]) => _events.asFuture(futureValue);
}
