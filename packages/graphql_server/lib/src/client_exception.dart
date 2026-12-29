import 'package:graphql_parser2/graphql_parser2.dart';
import 'package:graphql_schema2/graphql_schema2.dart';

/// What to tell a client of [e]: a [GraphQLException] or [SyntaxError] is meant
/// for it, but the message of anything else may hold secrets of the server.
GraphQLException clientExceptionOf(Object e) => switch (e) {
  GraphQLException() => e,
  SyntaxError(:var message, :var span?) => GraphQLException.fromSourceSpan(
    message,
    span,
  ),
  SyntaxError(:var message) => GraphQLException.fromMessage(message),
  _ => GraphQLException.fromMessage('Internal server error'),
};
