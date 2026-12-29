import 'dart:async';

import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:angel3_model/angel3_model.dart';
import 'package:angel3_serialize_generator/angel3_serialize_generator.dart';
import 'package:build/build.dart';
import 'package:code_builder/code_builder.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:graphql_generator2/src/graphql_literal.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:recase/recase.dart';
import 'package:source_gen/source_gen.dart';

/// Generates GraphQL schemas, statically.
Builder graphQLBuilder(BuilderOptions _) {
  return SharedPartBuilder([_GraphQLGenerator()], 'graphql_generator2');
}

var _docComment = RegExp(r'^/// ?', multiLine: true);

/// [name], a Dart or GraphQL name, which goes into a generated string, with its
/// `$`s escaped, as a Dart name may hold one. A name holds no backslash or
/// quote to escape.
String _noInterpolation(String name) => name.replaceAll(r'$', r'\$');
var _graphQLDoc = TypeChecker.typeNamed(GraphQLDocumentation);

/// `SerializableField`, and `Exclude`, which extends it, of `angel3_serialize`.
const _serializableField = TypeChecker.fromUrl(
  'package:angel3_serialize/angel3_serialize.dart#SerializableField',
);

/// Whether [field] is left out of serialization by an annotation on it, or on
/// its getter: `@SerializableField(exclude: true)` or `@exclude`, unless it
/// may still be serialized. Read here, as the serializer's context records
/// exclusions only of the fields it serializes, which a `final` field is not.
bool _isExcluded(FieldElement field) {
  for (var element in <Element>[field, ?field.getter]) {
    for (var annotation in _serializableField.annotationsOf(element)) {
      var reader = ConstantReader(annotation);
      if (reader.peek('exclude')?.boolValue == true &&
          reader.peek('canSerialize')?.boolValue != true) {
        return true;
      }
    }
  }
  return false;
}

var _graphQLClassTypeChecker = TypeChecker.typeNamed(GraphQLClass);

class _GraphQLGenerator extends GeneratorForAnnotation<GraphQLClass> {
  @override
  Future<String> generateForAnnotatedElement(
    Element element,
    ConstantReader annotation,
    BuildStep buildStep,
  ) async {
    if (element is ClassElement) {
      var ctx = await buildContext(
        element,
        annotation,
        buildStep,
        buildStep.resolver,
        serializableTypeChecker.hasAnnotationOf(element),
      );

      var lib = _buildClassSchemaLibrary(element, ctx, annotation);

      return lib.accept(DartEmitter()).toString();
    }

    if (element is EnumElement) {
      var lib = _buildEnumSchemaLibrary(element, annotation);

      return lib.accept(DartEmitter()).toString();
    }

    throw UnsupportedError(
      '@GraphQLClass() is only supported on classes or enums.',
    );
  }

  bool isInterface(ClassElement clazz) {
    return clazz.isAbstract && !serializableTypeChecker.hasAnnotationOf(clazz);
  }

  /// [clazz], or the nearest superclass of it, that has a generated GraphQL
  /// type; `null` if none has.
  InterfaceType? _graphQLClassOf(InterfaceType clazz) {
    for (InterfaceType? type = clazz; type != null; type = type.superclass) {
      if (_graphQLClassTypeChecker.hasAnnotationOf(type.element)) return type;
    }
    return null;
  }

  /// The name of [element] in the code of [library], with the prefix of the
  /// import it comes from, if it has one; `null` if it is not imported.
  String? _nameIn(LibraryElement library, Element element) {
    var name = element.displayName;
    if (element.library == library) return name;
    String? prefixed;
    for (var import in library.firstFragment.libraryImports) {
      var prefix = import.prefix?.element.displayName;
      var key = prefix == null ? name : '$prefix.$name';
      if (import.namespace.get2(key) != element) continue;
      if (prefix == null) return name;
      prefixed ??= key;
    }
    return prefixed;
  }

  /// The classes whose GraphQL types that of [clazz] implements: those it
  /// implements itself, or through its superclasses, and the nearest superclass
  /// that is an interface in GraphQL, whose type has those above it.
  Set<InterfaceType> _interfacesOf(ClassElement clazz) {
    var out = {...clazz.interfaces.map(_graphQLClassOf).nonNulls};
    for (var type = clazz.supertype; type != null; type = type.superclass) {
      var element = type.element;
      if (element is ClassElement &&
          isInterface(element) &&
          _graphQLClassTypeChecker.hasAnnotationOf(element)) {
        out.add(type);
        break;
      }
      out.addAll(type.interfaces.map(_graphQLClassOf).nonNulls);
    }
    return out;
  }

  /// A reference to the generated GraphQL type of [type]. A `@serializable`
  /// model's type is named after its generated class, as `todoGraphQLType` of
  /// `TodoEntity` or `_Todo`. The element's name is used, as the type's display
  /// string has a `?` when it is nullable. The type has the prefix, if any, that
  /// [library] imports the class with.
  Expression _graphQLTypeOf(LibraryElement library, InterfaceType type) {
    var name = type.element.displayName;
    if (serializableTypeChecker.hasAnnotationOf(type.element)) {
      name = generatedClassNameOf(name);
    }

    var parts = _nameIn(library, type.element)?.split('.') ?? const [];
    var prefix = parts.length > 1 ? '${parts.first}.' : '';
    return refer('$prefix${ReCase(name).camelCase}GraphQLType');
  }

  Expression _inferType(
    LibraryElement library,
    String className,
    String name,
    DartType type,
  ) {
    // Firstly, check if it's a GraphQL class.
    if (type is InterfaceType) {
      var graphQLClass = _graphQLClassOf(type);
      if (graphQLClass != null) return _graphQLTypeOf(library, graphQLClass);
    }

    var primitive = {
      String: 'graphQLString',
      int: 'graphQLInt',
      double: 'graphQLFloat',
      bool: 'graphQLBoolean',
      DateTime: 'graphQLDate',
    };

    // Check to see if it's a primitive type.
    for (var entry in primitive.entries) {
      if (TypeChecker.typeNamed(entry.key).isAssignableFromType(type)) {
        return refer(entry.value);
      }
    }

    // Next, check to see if it's a List.
    if (type is InterfaceType &&
        type.typeArguments.isNotEmpty &&
        TypeChecker.typeNamed(Iterable).isAssignableFromType(type)) {
      var arg = type.typeArguments[0];
      var inner = _inferType(library, className, name, arg);

      return refer('listOf').call([inner]);
    }

    // Nothing else is allowed.
    throw 'Cannot infer the GraphQL type for field $className.$name (type=$type).';
  }

  void _applyDescription(
    Map<String, Expression> named,
    Element element,
    String? docComment,
  ) {
    var docString = docComment;

    if (docString == null && _graphQLDoc.hasAnnotationOf(element)) {
      var ann = _graphQLDoc.firstAnnotationOf(element);
      var cr = ConstantReader(ann);

      docString = cr.peek('description')?.stringValue;
    }

    if (docString != null) {
      named['description'] = literalString2(
        docString.replaceAll(_docComment, ''),
      );
    }
  }

  /// Adds the reason of the `@Deprecated` of [element], if it has one.
  void _applyDeprecation(Map<String, Expression> named, Element element) {
    var annotation = TypeChecker.typeNamed(Deprecated)
        .firstAnnotationOf(element);
    if (annotation == null) return;
    var dep = ConstantReader(annotation);
    named['deprecationReason'] = literalString2(
      dep.peek('message')?.stringValue ??
          dep.peek('expires')?.stringValue ??
          'Expires: ${deprecated.message}.',
    );
  }

  Library _buildEnumSchemaLibrary(EnumElement clazz, ConstantReader ann) {
    return Library((b) {
      // Generate a top-level xGraphQLType object
      b.body.add(
        Field((b) {
          var values = [
            for (var constant in clazz.fields)
              if (constant.isEnumConstant)
                (name: constant.displayName, named: _enumValueArgs(constant)),
          ];
          // A list of names will do if there is nothing else to tell of them.
          var plain = values.every((v) => v.named.isEmpty);
          var named = <String, Expression>{};

          _applyDescription(named, clazz, clazz.documentationComment);
          // So that toJson() of a model, which holds an index, can be returned.
          named['inDeclarationOrder'] = literalTrue;

          var args = [
            literalString2(clazz.displayName),
            if (plain)
              literalConstList([for (var v in values) literalString2(v.name)])
            else
              literalList([
                for (var v in values)
                  refer('GraphQLEnumValue').call([
                    literalString2(v.name),
                    literalString2(v.name),
                  ], v.named),
              ]),
          ];

          b
            ..name = '${ReCase(clazz.displayName).camelCase}GraphQLType'
            ..docs.add('/// Auto-generated from [${clazz.displayName}].')
            ..type = TypeReference(
              (b) => b
                ..symbol = 'GraphQLEnumType'
                ..types.add(refer('String')),
            )
            ..modifier = FieldModifier.final$
            ..assignment = refer(
              plain ? 'enumTypeFromStrings' : 'GraphQLEnumType<String>',
            ).call(args, named).code;
        }),
      );
    });
  }

  /// The description and deprecation of an enum's [constant].
  Map<String, Expression> _enumValueArgs(FieldElement constant) {
    var named = <String, Expression>{};
    _applyDescription(named, constant, constant.documentationComment);
    _applyDeprecation(named, constant);
    return named;
  }

  Library _buildClassSchemaLibrary(
    ClassElement clazz,
    BuildContext? ctx,
    ConstantReader ann,
  ) {
    return Library((b) {
      // Generate a top-level xGraphQLType object

      b.body.add(
        Field((b) {
          var args = <Expression>[literalString2(ctx!.modelClassName!)];
          var named = <String, Expression>{
            'isInterface': literalBool(isInterface(clazz)),
          };

          // Add documentation
          _applyDescription(named, clazz, clazz.documentationComment);

          // Tell a model object's type in a union or interface.
          if (!isInterface(clazz)) {
            named['isTypeOf'] = CodeExpression(
              Code('instanceOf<${clazz.displayName}>()'),
            );
          }

          // Add interfaces
          var interfaces = _interfacesOf(clazz)
              .map((type) => _graphQLTypeOf(clazz.library, type));

          named['interfaces'] = literalList(interfaces);

          // Add fields
          var ctxFields = ctx.fields.toList();

          // Also incorporate parent fields.
          //TODO: To be reviewed later
          InterfaceType? search = clazz.thisType; //.type;

          while (search != null &&
              !TypeChecker.typeNamed(Object).isExactlyType(search)) {
            for (var field in search.element.fields) {
              // Skip computed getters (such as `Model.idAsInt`), which have
              // no stored value to resolve.
              if (!field.isOriginGetterSetter &&
                  !ctxFields.any((f) => f.name == field.name)) {
                ctxFields.add(field);
              }
            }

            search = search.superclass;
          }

          var fields = <Expression>[];

          for (var field in ctxFields) {
            // Static and private fields are not the model's data (and a
            // private one of another library cannot be read), and a field the
            // serializer leaves out, such as a password hash, must not be
            // given out either.
            if (field.isStatic ||
                field.isPrivate ||
                ctx.excluded[field.name]?.canSerialize == false ||
                _isExcluded(field)) {
              continue;
            }

            var named = <String, Expression>{};
            var originalField = clazz.fields.firstWhereOrNull(
              (f) => f.name == field.name,
            );

            // Annotations are on the field when it is declared as a field, and
            // on the getter when it is declared as a getter (as in a
            // `@serializable` model), so look for them on both.
            var candidates = <Element>[
              ?originalField,
              ?originalField?.getter,
              field,
            ];
            Element annotatedWith(TypeChecker checker) => candidates.firstWhere(
              checker.hasAnnotationOf,
              orElse: () => candidates.first,
            );

            // Check if it is deprecated.
            _applyDeprecation(
              named,
              annotatedWith(TypeChecker.typeNamed(Deprecated)),
            );

            // Description finder...
            var docEl = annotatedWith(_graphQLDoc);
            _applyDescription(
              named,
              docEl,
              originalField?.getter?.documentationComment ??
                  originalField?.documentationComment,
            );

            // Pick the type.
            var doc = _graphQLDoc.firstAnnotationOf(docEl);

            Expression? type;

            if (doc != null) {
              var cr = ConstantReader(doc);
              var typeName = cr.peek('typeName')?.objectValue.toSymbolValue();

              // A callback that returns the type: a top-level function or a
              // static method.
              var typeOf = cr.peek('type')?.objectValue.toFunctionValue();

              if (typeName != null) {
                type = refer(typeName);
              } else if (typeOf != null) {
                var owner = typeOf.enclosingElement;
                var isStatic = owner is InstanceElement;
                var function = _nameIn(
                  clazz.library,
                  isStatic ? owner : typeOf,
                );
                if (function == null) {
                  throw InvalidGenerationSourceError(
                    'The library of "${clazz.displayName}" must import '
                    '"${typeOf.displayName}", which gives the type of its '
                    'field "${field.displayName}".',
                    element: field,
                  );
                }
                type = refer(
                  isStatic ? '$function.${typeOf.displayName}' : function,
                ).call([]);
              }
            }

            // The "id" field of a `Model` is an ID.
            if (field.displayName == 'id' &&
                TypeChecker.typeNamed(Model)
                    .isAssignableFromType(clazz.thisType)) {
              type ??= refer('graphQLId');
            }

            // Resolve the field from a model object; a Map is read by the
            // server, which calls the resolver only if the field is not in
            // it, and is then null. An enum value is given as
            // it is, for the field's GraphQL enum type to name. Another value
            // is a GraphQL error, not a TypeError, which would fail the
            // request.
            // A null parent is null, as the server resolves it without a
            // resolver. The message names the generated class, which users
            // return, rather than a private entity class it extends.
            var graphQLName = ctx.resolveFieldName(field.displayName)!;
            var modelName = _noInterpolation(ctx.modelClassName!);
            var message =
                'Cannot resolve field "${_noInterpolation(graphQLName)}" of '
                '"$modelName" from a value of type \${obj.runtimeType}: '
                'expected a Map or an instance of $modelName.';
            named['resolve'] = CodeExpression(
              Code(
                '(obj, _) => obj is ${clazz.displayName} '
                '? obj.${field.displayName} '
                ': obj == null || obj is Map '
                '? null '
                ": throw GraphQLException.fromMessage('$message')",
              ),
            );

            // The resolver returns the getter's value, which may be null or a
            // model object, rather than the field type's Dart value.
            fields.add(
              refer('field').call(
                [
                  literalString2(graphQLName),
                  type ??
                      _inferType(
                        clazz.library,
                        clazz.displayName,
                        field.displayName,
                        field.type,
                      ),
                ],
                named,
                [refer('dynamic'), refer('dynamic')],
              ),
            );
          }

          // Lazily, as models can refer to themselves, and to each other.
          named['lazyFields'] = Method(
            (b) => b
              ..lambda = true
              ..body = literalList(fields).code,
          ).closure;

          b
            ..name = '${ctx.modelClassNameRecase.camelCase}GraphQLType'
            ..docs.add('/// Auto-generated from [${ctx.modelClassName}].')
            //..style = refer('GraphQLObjectType')
            ..type = refer('GraphQLObjectType')
            ..modifier = FieldModifier.final$
            ..assignment = refer('objectType').call(args, named).code;
        }),
      );
    });
  }
}
