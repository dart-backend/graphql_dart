library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:quiver/core.dart';
import 'package:source_span/source_span.dart';

part 'argument.dart';

part 'enum.dart';

part 'field.dart';

part 'gen.dart';

part 'object_type.dart';

part 'scalar.dart';

part 'type.dart';

part 'union.dart';

part 'validation_result.dart';

/// The schema against which queries, mutations, and subscriptions are executed.
class GraphQLSchema {
  /// The shape which all queries against the backend must take.
  final GraphQLObjectType? queryType;

  /// The shape required for any query that changes the state of the backend.
  final GraphQLObjectType? mutationType;

  /// A [GraphQLObjectType] describing the form of data sent to real-time subscribers.
  ///
  /// Note that as of August 4th, 2018 (when this text was written), subscriptions are not formalized
  /// in the GraphQL specification. Therefore, any GraphQL implementation can potentially implement
  /// subscriptions in its own way.
  final GraphQLObjectType? subscriptionType;

  /// The directives introspection lists.
  final Iterable<GraphQLDirectiveType>? directiveTypes;

  /// Creates a schema; executing queries needs a [queryType].
  GraphQLSchema({
    this.queryType,
    this.mutationType,
    this.subscriptionType,
    this.directiveTypes,
  });
}

/// A shorthand for creating a [GraphQLSchema].
GraphQLSchema graphQLSchema({
  required GraphQLObjectType queryType,
  GraphQLObjectType? mutationType,
  GraphQLObjectType? subscriptionType,
  Iterable<GraphQLDirectiveType>? directiveTypes,
}) => GraphQLSchema(
  queryType: queryType,
  mutationType: mutationType,
  subscriptionType: subscriptionType,
  directiveTypes: directiveTypes,
);

/// A default resolver that always returns `null`.
Object? resolveToNull(_, _) => null;

/// An exception that occurs during execution of a GraphQL query.
class GraphQLException implements Exception {
  /// A list of all specific errors, with text representation, that caused this exception.
  final List<GraphQLExceptionError> errors;

  /// The data of the fields that did not fail, if [hasData].
  final Object? data;

  /// Whether the operation was executed, so that its response has [data], which
  /// may be `null`; `false` if the request was rejected before that.
  final bool hasData;

  /// Creates an exception of [errors].
  GraphQLException(this.errors) : data = null, hasData = false;

  /// Creates an exception of the [errors] of an operation that was executed,
  /// with the [data] of the fields that did not fail.
  GraphQLException.withData(this.errors, this.data) : hasData = true;

  /// An exception of one error, without a location.
  factory GraphQLException.fromMessage(String message) {
    return GraphQLException([GraphQLExceptionError(message)]);
  }

  /// An exception of one error, located at the start of [span].
  factory GraphQLException.fromSourceSpan(String message, FileSpan span) {
    return GraphQLException([
      GraphQLExceptionError(
        message,
        locations: [GraphExceptionErrorLocation.fromSourceLocation(span.start)],
      ),
    ]);
  }

  /// The GraphQL response, as JSON: its `errors`, and its `data` if [hasData].
  Map<String, dynamic> toJson() {
    return {
      'errors': errors.map((e) => e.toJson()).toList(),
      if (hasData) 'data': data,
    };
  }

  @override
  String toString() => toJson().toString();
}

/// One of an arbitrary number of errors that may occur during the execution of a GraphQL query.
///
/// This will almost always be passed to a [GraphQLException], as it is useless alone.
class GraphQLExceptionError {
  /// The reason execution was halted, whether it is a syntax error, or a runtime error, or some other exception.
  final String message;

  /// An optional list of locations within the source text where this error occurred.
  ///
  /// Smart tools can use this information to show end users exactly which part of the errant query
  /// triggered an error.
  final List<GraphExceptionErrorLocation> locations;

  /// The path in the response of the field that failed, of response keys and
  /// list indices, such as `['users', 0, 'name']`; `null` if no field did.
  final List<Object>? path;

  /// What a resolver threw, if it was not a [GraphQLException], or what is wrong
  /// with its value, for logging. It is not part of [toJson].
  final Object? originalError;

  /// Where [originalError] was thrown.
  final StackTrace? stackTrace;

  /// Creates an error, at [locations] if known.
  GraphQLExceptionError(
    this.message, {
    this.locations = const [],
    this.path,
    this.originalError,
    this.stackTrace,
  });

  /// This error as JSON, as in the `errors` of a GraphQL response.
  Map<String, dynamic> toJson() {
    var out = <String, dynamic>{'message': message};
    if (locations.isNotEmpty == true) {
      out['locations'] = locations.map((l) => l.toJson()).toList();
    }
    if (path != null) out['path'] = path;
    return out;
  }
}

/// Information about a location in source text that caused an error during the execution of a GraphQL query.
///
/// This is analogous to a [SourceLocation] from `package:source_span`.
class GraphExceptionErrorLocation {
  /// The line, counted from 1.
  final int line;

  /// The column, counted from 1.
  final int column;

  /// Creates a location from its [line] and [column].
  GraphExceptionErrorLocation(this.line, this.column);

  /// The line and column of [location], which counts them from 0.
  factory GraphExceptionErrorLocation.fromSourceLocation(
    SourceLocation location,
  ) {
    return GraphExceptionErrorLocation(location.line + 1, location.column + 1);
  }

  /// This location as JSON.
  Map<String, int> toJson() {
    return {'line': line, 'column': column};
  }
}

/// A function that returns the type of a [GraphQLDocumentation].
typedef GraphDocumentationTypeProvider = GraphQLType Function();

/// A metadata annotation used to provide documentation to `package:graphql_server`.
class GraphQLDocumentation {
  /// The description of the annotated class, field, or enum value, to be displayed in tools like GraphiQL.
  final String? description;

  /// The reason the annotated field or enum value was deprecated, if any.
  final String? deprecationReason;

  /// A constant callback that returns an explicit type for the annotated field, rather than having it be inferred.
  final GraphDocumentationTypeProvider? type;

  /// The name of an explicit type for the annotated field, rather than having it be assumed.
  final Symbol? typeName;

  /// Documents the annotated element.
  const GraphQLDocumentation({
    this.description,
    this.deprecationReason,
    this.type,
    this.typeName,
  });
}

/// The canonical instance.
const GraphQLClass graphQLClass = GraphQLClass._();

/// Signifies that a class should statically generate a [GraphQLSchema].
class GraphQLClass {
  const GraphQLClass._();
}
