import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:angel3_framework/angel3_framework.dart';
import 'package:angel3_validate/server.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:graphql_parser2/graphql_parser2.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';

import 'errors.dart';

/// The content type of a request whose body is the query itself.
final ContentType graphQlContentType = ContentType('application', 'graphql');

/// Validates the body, or the query parameters, of a request of [graphQLHttp].
final Validator graphQlPostBody = Validator({
  'query*': isNonEmptyString,
  'operationName': _isNullOrString,
  // The name it was read by before 10.0.0, still accepted.
  'operation_name': _isNullOrString,
  'variables': predicate((dynamic v) => v == null || v is String || v is Map),
});

final Matcher _isNullOrString = predicate(
  (dynamic v) => v == null || v is String,
  'a string',
);

final RegExp _num = RegExp(r'^[0-9]+$');

/// The headers that show that a browser asked the server, by a CORS preflight,
/// before it sent a request of another site.
const _preflightHeaders = [
  'GraphQL-Require-Preflight',
  // As Apollo Server names it, so clients set up for that work.
  'Apollo-Require-Preflight',
];

/// The body of [req], which is read here as Angel parses none of this type;
/// like Angel, it refuses one larger than [RequestContext.maxBodySize].
Future<String> _readText(RequestContext req, ResponseContext res) async {
  var limit = req.maxBodySize;
  var bytes = BytesBuilder(copy: false);
  await for (var chunk in req.body ?? const Stream<List<int>>.empty()) {
    if (limit != null && bytes.length + chunk.length > limit) {
      res.statusCode = HttpStatus.requestEntityTooLarge;
      throw AngelHttpException(
        statusCode: HttpStatus.requestEntityTooLarge,
        message: 'Request body exceeds the limit of $limit bytes.',
      );
    }
    bytes.add(chunk);
  }
  try {
    return utf8.decode(bytes.takeBytes());
  } on FormatException {
    res.statusCode = HttpStatus.badRequest;
    throw AngelHttpException.badRequest(
      message: 'The request body is not valid UTF-8.',
    );
  }
}

/// Puts [file] at [path], such as `variables.files.0`, of the multipart
/// request's [variables], replacing the `null` there.
void _setFile(Map<String, dynamic> variables, Object? path, UploadedFile file) {
  if (path is! String || !path.startsWith('variables.')) {
    throw AngelHttpException.badRequest(
      message:
          'All array values in the "map" field must begin with "variables.".',
    );
  }
  var names = path.split('.').skip(1).toList();
  Object? current = variables;
  for (var (i, name) in names.indexed) {
    var parent = ['variables', ...names.take(i)].join('.');
    var last = i == names.length - 1;
    if (current is List && _num.hasMatch(name)) {
      var index = int.parse(name);
      if (index >= current.length) {
        throw AngelHttpException.badRequest(
          message: 'The array "$parent" has no index $index.',
        );
      }
      if (last) {
        current[index] = file;
      } else {
        current = current[index];
      }
    } else if (current is Map) {
      if (last) {
        current[name] = file;
      } else {
        current = current[name];
      }
    } else {
      throw AngelHttpException.badRequest(
        message:
            'The "map" field contained a mapping to $parent.$name, but '
            '"$parent" is not a JSON object or array.',
      );
    }
  }
}

/// The JSON value of [text], the field [name] of the request.
Object? _decode(String text, String name) {
  try {
    return json.decode(text);
  } on FormatException catch (e) {
    throw AngelHttpException.badRequest(
      message: '"$name" is not valid JSON: ${e.message}.',
    );
  }
}

/// A [RequestHandler] that serves a spec-compliant GraphQL backend.
///
/// Follows the guidelines listed here:
/// https://graphql.org/learn/serving-over-http/
///
/// A GET request cannot run a mutation, and is answered with status 405:
/// other sites can make a browser send one.
///
/// Without [onSubscription], a subscription is answered with status 400, and
/// does not run.
///
/// Other sites can also make a browser send a `multipart/form-data` request, by
/// a form, so one must have a `GraphQL-Require-Preflight` or
/// `Apollo-Require-Preflight` header, of any value but an empty one, which a
/// form cannot send; otherwise it is answered with status 400. Set [requirePreflight] to `false` to accept requests
/// without it, if clients are not authenticated by cookies or anything else
/// that browsers send by themselves.
///
/// The client gets the message of a [GraphQLException] or [AngelHttpException]
/// that a resolver throws. Anything else is logged, and is an "Internal server
/// error" for the client, unless [GraphQL.showInternalErrors] is set.
RequestHandler graphQLHttp(
  GraphQL graphQL, {
  Function(RequestContext, ResponseContext, Stream<Map<String, dynamic>>)?
  onSubscription,
  bool requirePreflight = true,
}) {
  return (req, res) async {
    var globalVariables = <String, dynamic>{
      '__requestctx': req,
      '__responsectx': res,
    };

    Future sendGraphQLResponse(result) async {
      if (result is Stream<Map<String, dynamic>>) {
        if (onSubscription == null) {
          throw StateError(
            'The GraphQL backend returned a Stream, but no `onSubscription` callback was provided.',
          );
        } else {
          return await onSubscription(req, res, eventsForClient(req, result));
        }
      }

      return {'data': result};
    }

    /// Rejects the request [text] if it is a subscription that nobody would
    /// listen to, before its resolver starts anything.
    void checkSubscription(String text, String? operationName) {
      if (onSubscription != null || !text.contains('subscription')) return;
      var parser = Parser(scan(text, sourceUrl: 'input'));
      var document = parser.parseDocument();
      // Syntax errors are reported by parseAndExecute.
      if (parser.errors.isEmpty &&
          graphQL.getOperation(document, operationName).isSubscription) {
        res.statusCode = HttpStatus.badRequest;
        throw AngelHttpException.badRequest(
          message: 'This endpoint does not serve subscriptions.',
        );
      }
    }

    /// Runs the request of [map], a request body or the query parameters of
    /// a GET: its `query`, `operationName` and `variables`, which may be a
    /// JSON string.
    Future executeMap(Map map, {Map<String, dynamic>? variables}) async {
      var text = map['query'];
      if (text is! String) {
        throw AngelHttpException.badRequest(
          message: 'Missing a string "query".',
        );
      }
      var operationName = map['operationName'] ?? map['operation_name'];
      if (operationName == '') operationName = null;
      if (operationName != null && operationName is! String) {
        throw AngelHttpException.badRequest(
          message: '"operationName" must be a string.',
        );
      }
      if (variables == null) {
        var given = map['variables'];
        if (given is String) {
          given = given.isEmpty ? null : _decode(given, 'variables');
        }
        if (given != null && given is! Map) {
          throw AngelHttpException.badRequest(
            message: '"variables" must be a JSON object.',
          );
        }
        variables = foldToStringDynamic(given as Map?);
      }

      if (req.method == 'GET') {
        var parser = Parser(scan(text, sourceUrl: 'input'));
        var document = parser.parseDocument();
        // Syntax errors are reported by parseAndExecute.
        if (parser.errors.isEmpty &&
            graphQL
                .getOperation(document, operationName as String?)
                .isMutation) {
          res.statusCode = HttpStatus.methodNotAllowed;
          res.headers['allow'] = 'POST';
          throw AngelHttpException(
            statusCode: HttpStatus.methodNotAllowed,
            message: 'A mutation must be sent as a POST request.',
          );
        }
      }

      checkSubscription(text, operationName as String?);
      return await sendGraphQLResponse(
        await graphQL.parseAndExecute(
          text,
          sourceUrl: 'input',
          operationName: operationName,
          variableValues: variables,
          globalVariables: globalVariables,
        ),
      );
    }

    /// Runs a request of the GraphQL multipart request specification: its
    /// `operations` are a JSON object of `query`, `operationName` and
    /// `variables`, and its `map` gives, for each uploaded file, the paths in
    /// `variables` to put it at.
    ///
    /// See: https://github.com/jaydenseric/graphql-multipart-request-spec
    Future executeMultipart() async {
      var fields = await req.parseBody().then((_) => req.bodyAsMap);
      var operations = fields['operations'];
      if (operations is! String) {
        throw AngelHttpException.badRequest(
          message: 'Missing "operations" field.',
        );
      }
      var operation = _decode(operations, 'operations');
      if (operation is! Map) {
        throw AngelHttpException.badRequest(
          message: '"operations" field must decode to a JSON object.',
        );
      }
      var given = operation['variables'];
      if (given != null && given is! Map) {
        throw AngelHttpException.badRequest(
          message: 'The "variables" of "operations" must be a JSON object.',
        );
      }
      var variables = foldToStringDynamic(given as Map?);

      var mapText = fields['map'];
      if (mapText != null && mapText is! String) {
        throw AngelHttpException.badRequest(
          message: '"map" field must be a string.',
        );
      }
      var map = mapText is String ? _decode(mapText, 'map') : const {};
      if (map is! Map) {
        throw AngelHttpException.badRequest(
          message: '"map" field must decode to a JSON object.',
        );
      }
      for (var MapEntry(:key, :value) in map.entries) {
        var file = req.uploadedFiles?.firstWhereOrNull((f) => f.name == key);
        if (file == null) {
          throw AngelHttpException.badRequest(
            message:
                '"map" contained key "$key", but no uploaded file has that '
                'name.',
          );
        }
        if (value is! List) {
          throw AngelHttpException.badRequest(
            message:
                'The value for "$key" in the "map" field was not a JSON array.',
          );
        }
        for (var path in value) {
          _setFile(variables, path, file);
        }
      }

      return await executeMap(operation, variables: variables);
    }

    bool hasHeader(String name) =>
        req.headers!.value(name)?.trim().isNotEmpty ?? false;

    try {
      if (req.method == 'GET') {
        if (await validateQuery(graphQlPostBody)(req, res) as bool) {
          return await executeMap(req.queryParameters);
        }
      } else if (req.method == 'POST') {
        if (req.headers!.contentType?.mimeType == graphQlContentType.mimeType) {
          var text = await _readText(req, res);
          checkSubscription(text, null);
          return await sendGraphQLResponse(
            await graphQL.parseAndExecute(
              text,
              sourceUrl: 'input',
              globalVariables: globalVariables,
            ),
          );
        } else if (req.headers!.contentType?.mimeType == 'application/json') {
          if (await validate(graphQlPostBody)(req, res) as bool) {
            return await executeMap(req.bodyAsMap);
          }
        } else if (req.headers!.contentType?.mimeType ==
            'multipart/form-data') {
          if (requirePreflight && !_preflightHeaders.any(hasHeader)) {
            res.statusCode = HttpStatus.badRequest;
            throw AngelHttpException.badRequest(
              message:
                  'A multipart/form-data request must have a non-empty '
                  '"GraphQL-Require-Preflight" header.',
            );
          }
          return await executeMultipart();
        } else {
          throw AngelHttpException.badRequest();
        }
      } else {
        throw AngelHttpException.badRequest();
      }
    } on ValidationException catch (e) {
      var errors = <GraphQLExceptionError>[GraphQLExceptionError(e.message)];

      errors.addAll(e.errors.map((ee) => GraphQLExceptionError(ee)).toList());
      return GraphQLException(errors).toJson();
    } on AngelHttpException catch (e) {
      var errors = <GraphQLExceptionError>[GraphQLExceptionError(e.message)];

      errors.addAll(e.errors.map((ee) => GraphQLExceptionError(ee)).toList());
      return GraphQLException(errors).toJson();
    } on SyntaxError catch (e) {
      return GraphQLException.fromSourceSpan(e.message, e.span!).toJson();
    } on GraphQLException catch (e) {
      return exceptionForClient(req, e).toJson();
    } catch (e, st) {
      logError(req, e, st);
      return GraphQLException.fromMessage(
        graphQL.showInternalErrors ? e.toString() : 'Internal server error',
      ).toJson();
    }
  };
}
