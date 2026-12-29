import 'package:angel3_framework/angel3_framework.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';

/// Logs [error], thrown while processing [req].
void logError(RequestContext req, Object error, StackTrace? stackTrace) =>
    req.app?.logger.severe(
      'An error occurred while processing GraphQL query at ${req.uri}.',
      error,
      stackTrace,
    );

/// Logs what the resolvers of [errors] threw, except an [AngelHttpException],
/// which is meant for the client: its message and errors are given instead.
List<GraphQLExceptionError> _errorsForClient(
  RequestContext req,
  List<GraphQLExceptionError> errors,
) {
  var out = <GraphQLExceptionError>[];
  for (var error in errors) {
    var original = error.originalError;
    if (original is AngelHttpException) {
      for (var message in [original.message, ...original.errors]) {
        out.add(
          GraphQLExceptionError(
            message,
            locations: error.locations,
            path: error.path,
          ),
        );
      }
      continue;
    }
    if (original != null) logError(req, original, error.stackTrace);
    out.add(error);
  }
  return out;
}

/// The exception to answer [req] with for [e], once its errors are logged.
GraphQLException exceptionForClient(RequestContext req, GraphQLException e) {
  var errors = _errorsForClient(req, e.errors);
  return e.hasData
      ? GraphQLException.withData(errors, e.data)
      : GraphQLException(errors);
}

/// The [events] of a subscription to send to the client of [req], logging their
/// errors.
Stream<Map<String, dynamic>> eventsForClient(
  RequestContext req,
  Stream<Map<String, dynamic>> events,
) => events
    .map((event) {
      var errors = GraphQL.errorsOf(event);
      if (errors.isEmpty) return event;
      return {
        ...event,
        'errors': [for (var e in _errorsForClient(req, errors)) e.toJson()],
      };
    })
    .handleError(
      (Object e) => throw exceptionForClient(req, e as GraphQLException),
      test: (e) => e is GraphQLException,
    );
