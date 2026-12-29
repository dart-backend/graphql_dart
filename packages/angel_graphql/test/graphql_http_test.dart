import 'dart:convert';
import 'dart:io';

import 'package:angel3_framework/angel3_framework.dart';
import 'package:angel3_framework/http.dart';
import 'package:angel3_graphql/angel3_graphql.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

/// The requests of `graphQLHttp`: https://github.com/dart-backend/graphql_dart/issues/17
void main() {
  late Angel app;
  late AngelHttp http;
  late Uri uri;
  late HttpClient client;
  late int added;
  late int started;
  late Logger logger;
  late int status;

  setUp(() async {
    added = 0;
    started = 0;
    var schema = graphQLSchema(
      queryType: objectType(
        'Query',
        fields: [
          field(
            'hello',
            graphQLString,
            inputs: [GraphQLFieldInput('name', graphQLString)],
            resolve: (_, args) => 'Hello, ${args['name'] ?? 'world'}!',
          ),
          field('broken', graphQLString, resolve: (_, _) => throw 'Oops'),
          field(
            'forbidden',
            graphQLString,
            resolve: (_, _) =>
                throw AngelHttpException.forbidden(message: 'Not yours'),
          ),
        ],
      ),
      mutationType: objectType(
        'Mutation',
        fields: [
          field(
            'add',
            graphQLString,
            resolve: (_, _) {
              added++;
              return 'added';
            },
          ),
          field(
            'upload',
            graphQLString,
            inputs: [
              GraphQLFieldInput('file', graphQLUpload),
              GraphQLFieldInput('files', listOf(graphQLUpload)),
            ],
            resolve: (_, args) => [
              (args['file'] as UploadedFile?)?.filename,
              for (var f in (args['files'] as List?) ?? [])
                (f as UploadedFile).filename,
            ].nonNulls.join(','),
          ),
        ],
      ),
    );
    var graphQL = GraphQL(schema);
    var ticks = GraphQL(
      graphQLSchema(
        queryType: schema.queryType!,
        subscriptionType: objectType(
          'Subscription',
          fields: [
            field(
              'tick',
              graphQLInt,
              resolve: (_, _) {
                started++;
                return Stream.value({'tick': 1});
              },
            ),
          ],
        ),
      ),
    );
    logger = Logger.detached('test');
    app = Angel(logger: logger);
    app.all('/graphql', graphQLHttp(graphQL));
    app.all('/debug', graphQLHttp(GraphQL(schema, showInternalErrors: true)));
    app.all('/ticks', graphQLHttp(ticks));
    app.all(
      '/served',
      graphQLHttp(ticks, onSubscription: (_, _, stream) => stream.first),
    );
    app.all('/open', graphQLHttp(graphQL, requirePreflight: false));
    http = AngelHttp(app);
    var server = await http.startServer('127.0.0.1', 0);
    uri = Uri.parse('http://127.0.0.1:${server.port}/graphql');
    client = HttpClient();
  });

  tearDown(() async {
    client.close();
    await http.close();
  });

  Future<Object?> send(HttpClientRequest request, [String? body]) async {
    if (body != null) request.write(body);
    var response = await request.close();
    status = response.statusCode;
    return json.decode(await response.transform(utf8.decoder).join());
  }

  Future<Object?> postJson(Map<String, dynamic> body) async {
    var request = await client.postUrl(uri);
    request.headers.contentType = ContentType.json;
    return send(request, json.encode(body));
  }

  const document = 'query todos { hello } mutation add { add }';

  group('JSON', () {
    test('runs the operation of operationName', () async {
      expect(await postJson({'query': document, 'operationName': 'add'}), {
        'data': {'add': 'added'},
      });
      expect(await postJson({'query': document, 'operationName': 'todos'}), {
        'data': {'hello': 'Hello, world!'},
      });
    });

    test('accepts a null or empty operationName', () async {
      for (var key in ['operationName', 'operation_name']) {
        for (var name in [null, '']) {
          expect(await postJson({'query': '{ hello }', key: name}), {
            'data': {'hello': 'Hello, world!'},
          });
        }
      }
    });

    test('accepts operation_name, as before', () async {
      expect(await postJson({'query': document, 'operation_name': 'add'}), {
        'data': {'add': 'added'},
      });
    });

    test('takes variables', () async {
      expect(
        await postJson({
          'query': r'query($n: String) { hello(name: $n) }',
          'variables': {'n': 'Dart'},
        }),
        {
          'data': {'hello': 'Hello, Dart!'},
        },
      );
    });
  });

  test('fields that fail leave the others, and are logged', () async {
    var logged = <Object?>[];
    logger.onRecord.listen((record) => logged.add(record.error));
    expect(await postJson({'query': '{ hello broken forbidden }'}), {
      'errors': [
        {
          'message': 'Internal server error',
          'locations': [
            {'line': 1, 'column': 9},
          ],
          'path': ['broken'],
        },
        {
          'message': 'Not yours',
          'locations': [
            {'line': 1, 'column': 16},
          ],
          'path': ['forbidden'],
        },
      ],
      'data': {'hello': 'Hello, world!', 'broken': null, 'forbidden': null},
    });
    expect(logged, ['Oops']);
  });

  test('showInternalErrors gives the message of what was thrown', () async {
    uri = uri.replace(path: '/debug');
    expect(
      ((await postJson({'query': '{ broken }'}) as Map)['errors'] as List)
          .single['message'],
      'Oops',
    );
  });

  test('variables that are not JSON are told to the client', () async {
    var result = await postJson({'query': '{ hello }', 'variables': '{'});
    expect(
      ((result as Map)['errors'] as List).single['message'],
      startsWith('"variables" is not valid JSON'),
    );
    expect(status, 400);
  });

  test('a body that is not JSON is told to the client', () async {
    var request = await client.postUrl(uri);
    request.headers.contentType = ContentType.json;
    var result = await send(request, '{');
    expect('$result', isNot(contains('Internal server error')));
    expect(status, 400);
  });

  test('a malformed request has the status of its error', () async {
    for (var (method, type, body) in [
      ('POST', 'text/plain', '{ hello }'),
      ('POST', 'application/json', '{}'),
      ('POST', 'application/json', '{"query": "{ hello }", "variables": "1"}'),
      ('PUT', 'application/json', '{"query": "{ hello }"}'),
    ]) {
      var request = await client.openUrl(method, uri);
      request.headers.contentType = ContentType.parse(type);
      var result = await send(request, body);
      expect((result as Map)['errors'], isNotEmpty, reason: '$method $body');
      expect(status, 400, reason: '$method $body');
    }
  });

  test('an invalid query has status 200, and its errors', () async {
    for (var query in ['{', '{ nope }']) {
      var result = await postJson({'query': query});
      expect((result as Map)['errors'], isNotEmpty, reason: query);
      expect(status, 200, reason: query);
    }
  });

  test('GET reads its query parameters', () async {
    var request = await client.getUrl(
      uri.replace(
        queryParameters: {
          'query': r'query a { hello } query b($n: String) { hello(name: $n) }',
          'operationName': 'b',
          'variables': json.encode({'n': 'GET'}),
        },
      ),
    );
    expect(await send(request), {
      'data': {'hello': 'Hello, GET!'},
    });
  });

  test('GET does not run a mutation', () async {
    Future<HttpClientResponse> get(Map<String, String> parameters) async {
      var request = await client.getUrl(
        uri.replace(queryParameters: parameters),
      );
      return request.close();
    }

    for (var parameters in [
      {'query': 'mutation { add }'},
      {'query': document, 'operationName': 'add'},
    ]) {
      var response = await get(parameters);
      var body = await response.transform(utf8.decoder).join();
      expect(response.statusCode, 405);
      expect(response.headers.value('allow'), 'POST');
      expect(json.decode(body), {
        'errors': [
          containsPair('message', 'A mutation must be sent as a POST request.'),
        ],
      });
    }
    expect(added, 0);

    // The query of a document that also has a mutation still runs.
    var response = await get({'query': document, 'operationName': 'todos'});
    expect(response.statusCode, 200);
    expect(json.decode(await response.transform(utf8.decoder).join()), {
      'data': {'hello': 'Hello, world!'},
    });
  });

  test('application/graphql takes the query as the body', () async {
    var request = await client.postUrl(uri);
    request.headers.contentType = ContentType('application', 'graphql');
    expect(await send(request, '{ hello }'), {
      'data': {'hello': 'Hello, world!'},
    });
  });

  group('multipart', () {
    Future<Object?> postMultipart(
      Map<String, dynamic> operations,
      Map<String, List<String>> map,
      Map<String, String> files, {
      String path = '/graphql',
      Map<String, String> headers = const {'GraphQL-Require-Preflight': '1'},
    }) async {
      const boundary = 'graphql-boundary';
      var body = StringBuffer();
      void part(String name, String content, {String? filename}) {
        body
          ..write('--$boundary\r\n')
          ..write('Content-Disposition: form-data; name="$name"')
          ..write(filename == null ? '' : '; filename="$filename"')
          ..write('\r\n')
          ..write(filename == null ? '' : 'Content-Type: text/plain\r\n')
          ..write('\r\n$content\r\n');
      }

      part('operations', json.encode(operations));
      part('map', json.encode(map));
      for (var MapEntry(:key, :value) in files.entries) {
        part(key, 'contents of $value', filename: value);
      }
      body.write('--$boundary--\r\n');

      var request = await client.postUrl(uri.replace(path: path));
      headers.forEach(request.headers.set);
      request.headers.contentType = ContentType(
        'multipart',
        'form-data',
        parameters: {'boundary': boundary},
      );
      return send(request, body.toString());
    }

    test('needs a header that a form of another site cannot send', () async {
      const mutation = {'query': 'mutation { add }'};
      for (var headers in [
        <String, String>{},
        {'GraphQL-Require-Preflight': ''},
      ]) {
        expect(await postMultipart(mutation, {}, {}, headers: headers), {
          'errors': [
            containsPair('message', contains('GraphQL-Require-Preflight')),
          ],
        });
        expect(status, 400);
      }
      expect(added, 0);

      const done = {
        'data': {'add': 'added'},
      };
      expect(
        await postMultipart(
          mutation,
          {},
          {},
          headers: {'Apollo-Require-Preflight': 'true'},
        ),
        done,
      );
      expect(
        await postMultipart(mutation, {}, {}, path: '/open', headers: {}),
        done,
      );
      expect(added, 2);
    });

    test('puts a file in its variables', () async {
      expect(
        await postMultipart(
          {
            'query': r'mutation($file: Upload) { upload(file: $file) }',
            'variables': {'file': null},
          },
          {
            '0': ['variables.file'],
          },
          {'0': 'a.txt'},
        ),
        {
          'data': {'upload': 'a.txt'},
        },
      );
    });

    test('puts files in a list of its variables', () async {
      expect(
        await postMultipart(
          {
            'query':
                r'query q { hello } '
                r'mutation m($files: [Upload]) { upload(files: $files) }',
            'operationName': 'm',
            'variables': {
              'files': [null, null],
            },
          },
          {
            '0': ['variables.files.0'],
            '1': ['variables.files.1'],
          },
          {'0': 'a.txt', '1': 'b.txt'},
        ),
        {
          'data': {'upload': 'a.txt,b.txt'},
        },
      );
    });

    test('an Upload that is not a file is a validation error', () async {
      var result = await postJson({
        'query': r'mutation($file: Upload) { upload(file: $file) }',
        'variables': {'file': 'not a file'},
      });
      expect(
        ((result as Map)['errors'] as List).map((e) => e['message']),
        contains('Expected "file" to be an uploaded file.'),
      );
    });

    test('rejects a path that is not of its variables', () async {
      var result = await postMultipart(
        {'query': r'mutation($file: Upload) { upload(file: $file) }'},
        {
          '0': ['operations.query'],
        },
        {'0': 'a.txt'},
      );
      expect((result as Map)['errors'], isNotEmpty);
      expect(status, 400);
    });
  });

  test('a subscription does not run without onSubscription', () async {
    const query = 'subscription { tick }';
    var requests = [
      () async => send(
        await client.getUrl(
          uri.replace(path: '/ticks', queryParameters: {'query': query}),
        ),
      ),
      for (var (type, body) in [
        (ContentType.json, json.encode({'query': query})),
        (ContentType('application', 'graphql'), query),
      ])
        () async {
          var request = await client.postUrl(uri.replace(path: '/ticks'));
          request.headers.contentType = type;
          return send(request, body);
        },
    ];
    for (var request in requests) {
      expect(await request(), {
        'errors': [
          {'message': 'This endpoint does not serve subscriptions.'},
        ],
      });
      expect(status, 400);
    }
    expect(started, 0);

    var request = await client.postUrl(uri.replace(path: '/served'));
    request.headers.contentType = ContentType.json;
    expect(await send(request, json.encode({'query': query})), {
      'data': {'tick': 1},
    });
    expect(started, 1);
  });

  test('an application/graphql body has the limit of maxBodySize', () async {
    app.maxBodySize = 1000;
    Future<Object?> post(List<int> body) async {
      var request = await client.postUrl(uri);
      request.headers.contentType = ContentType('application', 'graphql');
      request.add(body);
      return send(request);
    }

    expect(await post(utf8.encode('{ hello }')), {
      'data': {'hello': 'Hello, world!'},
    });
    expect(await post(utf8.encode('{ hello }${' ' * 5000}')), {
      'errors': [
        {'message': 'Request body exceeds the limit of 1000 bytes.'},
      ],
    });
    expect(status, 413);

    expect(await post([0xff, 0xfe]), {
      'errors': [
        {'message': 'The request body is not valid UTF-8.'},
      ],
    });
    expect(status, 400);
  });
}
