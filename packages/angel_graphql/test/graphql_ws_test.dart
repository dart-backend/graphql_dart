import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angel3_framework/angel3_framework.dart';
import 'package:angel3_framework/http.dart';
import 'package:angel3_graphql/angel3_graphql.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

/// A WebSocket client of the test server, of JSON messages.
class _Client {
  final WebSocket socket;
  late final StreamIterator<Map> _iterator;

  _Client(this.socket) {
    _iterator = StreamIterator(
      socket.map((text) => json.decode(text as String) as Map),
    );
  }

  void send(Map<String, dynamic> message) => socket.add(json.encode(message));

  Future<Map> next() async {
    expect(
      await _iterator.moveNext().timeout(const Duration(seconds: 3)),
      isTrue,
    );
    return _iterator.current;
  }

  /// Waits for the server to close the connection, and gives its close code.
  Future<int?> closed() async {
    while (await _iterator.moveNext().timeout(const Duration(seconds: 3))) {}
    return socket.closeCode;
  }

  Future<void> close() async {
    await socket.close();
    await _iterator.cancel();
  }
}

void main() {
  late AngelHttp http;
  late Uri uri;
  late StreamController<int> ticks;
  late List<Object?> logged;
  late int opened;
  late Completer<void> released;
  late Completer<void> started, finish;

  setUp(() async {
    opened = 0;
    released = Completer();
    started = Completer();
    finish = Completer();
    ticks = StreamController<int>.broadcast();
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'hello',
              graphQLString,
              inputs: [GraphQLFieldInput('name', graphQLString)],
              resolve: (_, args) => 'Hello, ${args['name'] ?? 'world'}!',
            ),
            field(
              'slow',
              graphQLString,
              resolve: (_, _) async {
                started.complete();
                await finish.future;
                return 'done';
              },
            ),
          ],
        ),
        subscriptionType: objectType(
          'Subscription',
          fields: [
            field(
              'tick',
              graphQLInt,
              resolve: (_, _) => ticks.stream.map((n) => {'tick': n}),
            ),
            field(
              'slow',
              objectType(
                'Slow',
                fields: [
                  field(
                    'event',
                    graphQLString,
                    resolve: (_, _) async {
                      started.complete();
                      await finish.future;
                      return 'done';
                    },
                  ),
                ],
              ),
              resolve: (_, _) => ticks.stream.map((_) => {'slow': Object()}),
            ),
            field(
              'cleans',
              graphQLInt,
              resolve: (_, _) => StreamController<Object?>(
                onListen: started.complete,
                onCancel: () => finish.future,
              ).stream,
            ),
            field('fails', graphQLString, resolve: (_, _) => throw 'secret'),
            field(
              'forbidden',
              graphQLString,
              resolve: (_, _) =>
                  throw AngelHttpException.forbidden(message: 'Not yours'),
            ),
            field(
              'event',
              objectType(
                'Event',
                fields: [
                  field('a', graphQLString, resolve: (_, _) => throw 'secret'),
                  field(
                    'b',
                    graphQLString,
                    resolve: (_, _) => throw AngelHttpException.forbidden(
                      message: 'Not yours',
                    ),
                  ),
                ],
              ),
              resolve: (_, _) => Stream.value({'event': Object()}),
            ),
            field(
              'path',
              graphQLString,
              resolve: (_, args) => Stream.value({
                'path': (args['__requestctx'] as RequestContext).path,
              }),
            ),
          ],
        ),
      ),
    );

    logged = [];
    var logger = Logger.detached('test')
      ..onRecord.listen((record) => logged.add(record.error));
    var app = Angel(logger: logger);
    app.fallback((req, res) {
      opened++;
      req.shutdownHooks.add(released.complete);
      return true;
    });
    app.get(
      '/ws',
      graphQLWS(
        graphQL,
        onConnect: (req, payload) async {
          if (payload?['token'] == 'slow') {
            started.complete();
            await finish.future;
          }
          return payload?['token'] != 'bad';
        },
      ),
    );
    app.get(
      '/allowed',
      graphQLWS(graphQL, allowedOrigins: ['https://app.example.com']),
    );
    http = AngelHttp(app);
    var server = await http.startServer('127.0.0.1', 0);
    uri = Uri.parse('ws://127.0.0.1:${server.port}/ws');
  });

  tearDown(() async {
    await ticks.close();
    await http.close();
  });

  Future<_Client> connect(List<String> protocols) async =>
      _Client(await WebSocket.connect('$uri', protocols: protocols));

  /// Adds tick [n] once the subscription listens to the ticks.
  Future<void> tick(int n) async {
    for (var i = 0; i < 100 && !ticks.hasListener; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    ticks.add(n);
  }

  group('the origin of a connection', () {
    Future<void> open(String path, String? origin) async {
      var socket = await WebSocket.connect(
        '${uri.replace(path: path)}',
        protocols: ['graphql-transport-ws'],
        headers: {'origin': ?origin},
      );
      await socket.close();
    }

    final rejected = throwsA(isA<WebSocketException>());

    test('can be the host itself, or none', () async {
      await open('/ws', null);
      await open('/ws', 'http://${uri.authority}');
    });

    test('cannot be another site', () async {
      for (var origin in [
        'https://evil.example',
        'http://${uri.host}:1',
        'null',
      ]) {
        await expectLater(open('/ws', origin), rejected, reason: origin);
      }
    });

    test('can be one that is allowed', () async {
      await open('/allowed', 'https://app.example.com');
      await expectLater(open('/allowed', 'https://evil.example'), rejected);
    });

    test('that is rejected is answered with 403', () async {
      var client = HttpClient();
      var request = await client.getUrl(uri.replace(scheme: 'http'));
      request.headers
        ..set('origin', 'https://evil.example')
        ..set('connection', 'Upgrade')
        ..set('upgrade', 'websocket')
        ..set('sec-websocket-version', '13')
        ..set('sec-websocket-key', 'dGhlIHNhbXBsZSBub25jZQ==');
      expect((await request.close()).statusCode, 403);
      client.close();
    });
  });

  group('graphql-transport-ws', () {
    test('is chosen, also when the client offers both', () async {
      var client = await connect(['graphql-ws', 'graphql-transport-ws']);
      expect(client.socket.protocol, 'graphql-transport-ws');
      await client.close();
    });

    test('serves subscriptions and queries', () async {
      var client = await connect(['graphql-transport-ws']);
      client.send({'type': 'connection_init'});
      expect(await client.next(), {'type': 'connection_ack'});

      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { tick }'},
      });
      await tick(1);
      expect(await client.next(), {
        'type': 'next',
        'id': 's',
        'payload': {
          'data': {'tick': 1},
        },
      });

      // A query, without variables, while the subscription runs.
      client.send({
        'id': 'q',
        'type': 'subscribe',
        'payload': {'query': '{ hello }'},
      });
      expect((await client.next())['payload'], {
        'data': {'hello': 'Hello, world!'},
      });
      expect(await client.next(), {'type': 'complete', 'id': 'q'});

      client.send({'id': 's', 'type': 'complete'});
      await client.close();
    });

    test('gives the request to the resolver of a subscription', () async {
      var client = await connect(['graphql-transport-ws']);
      client.send({'type': 'connection_init'});
      expect(await client.next(), {'type': 'connection_ack'});
      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { path }'},
      });
      expect((await client.next())['payload'], {
        'data': {'path': 'ws'},
      });
      await client.close();
    });

    test('closes for a long message of the client', () async {
      for (var type in ['a' * 200, 'é' * 100]) {
        var client = await connect(['graphql-transport-ws']);
        client.send({'type': type});
        expect(await client.closed(), 4400);
        expect(
          client.socket.closeReason,
          allOf(startsWith('Invalid message type'), endsWith('...')),
        );
      }
    });

    test('closes with 4403 when onConnect rejects', () async {
      var client = await connect(['graphql-transport-ws']);
      client.send({
        'type': 'connection_init',
        'payload': {'token': 'bad'},
      });
      expect(await client.closed(), 4403);
    });
  });

  group('subscriptions-transport-ws', () {
    test('serves subscriptions, and stops them', () async {
      var client = await connect(['graphql-ws']);
      expect(client.socket.protocol, 'graphql-ws');
      client.send({'type': 'connection_init'});
      expect((await client.next())['type'], 'connection_ack');

      client.send({
        'id': 's',
        'type': 'start',
        'payload': {'query': 'subscription { tick }'},
      });
      await tick(1);
      expect(await client.next(), {
        'type': 'data',
        'id': 's',
        'payload': {
          'data': {'tick': 1},
        },
      });

      client.send({'id': 's', 'type': 'stop'});
      expect(await client.next(), {'type': 'complete', 'id': 's'});
      await client.close();
    });

    test('rejects a connection that onConnect rejects', () async {
      var client = await connect(['graphql-ws']);
      client.send({
        'type': 'connection_init',
        'payload': {'token': 'bad'},
      });
      expect((await client.next())['type'], 'connection_error');
      expect(await client.closed(), isNotNull);
    });
  });

  for (var protocol in ['graphql-transport-ws', 'graphql-ws']) {
    test('$protocol: runs the shutdown hooks once it is closed', () async {
      var client = await connect([protocol]);
      client.send({'type': 'connection_init'});
      expect((await client.next())['type'], 'connection_ack');
      expect(opened, 1);
      expect(released.isCompleted, isFalse);
      await client.close();
      // Completing it twice would throw.
      await released.future.timeout(const Duration(seconds: 3));
    });
  }

  for (var (protocol, start) in [
    ('graphql-transport-ws', 'subscribe'),
    ('graphql-ws', 'start'),
  ]) {
    for (var query in [
      '{ slow }',
      'subscription { slow { event } }',
      'subscription { cleans }',
      null,
    ]) {
      test('$protocol: the shutdown hooks wait for '
          '${query ?? 'onConnect'}', () async {
        var client = await connect([protocol]);
        if (query == null) {
          client.send({
            'type': 'connection_init',
            'payload': {'token': 'slow'},
          });
        } else {
          client.send({'type': 'connection_init'});
          expect((await client.next())['type'], 'connection_ack');
          client.send({
            'id': '1',
            'type': start,
            'payload': {'query': query},
          });
          if (query.contains('event')) await tick(1);
        }
        await started.future.timeout(const Duration(seconds: 3));
        await client.close();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(released.isCompleted, isFalse);
        finish.complete();
        await released.future.timeout(const Duration(seconds: 3));
      });
    }

    test('$protocol: the shutdown hooks do not wait for a subscription '
        'without events', () async {
      var client = await connect([protocol]);
      client.send({'type': 'connection_init'});
      expect((await client.next())['type'], 'connection_ack');
      client.send({
        'id': '1',
        'type': start,
        'payload': {'query': 'subscription { tick }'},
      });
      await tick(1);
      await client.next();
      await client.close();
      await released.future.timeout(const Duration(seconds: 3));
      expect(ticks.hasListener, isFalse);
    });
  }

  test('graphql-ws: connection_terminate closes the WebSocket', () async {
    var client = await connect(['graphql-ws']);
    client.send({'type': 'connection_init'});
    expect((await client.next())['type'], 'connection_ack');
    client
      ..send({'type': 'connection_terminate'})
      ..send({'type': 'connection_terminate'});
    expect(await client.closed(), isNotNull);
  });

  test('what resolvers throw is logged, and not told to the client', () async {
    for (var (protocol, start) in [
      ('graphql-transport-ws', 'subscribe'),
      ('graphql-ws', 'start'),
    ]) {
      logged.clear();
      var client = await connect([protocol]);
      client.send({'type': 'connection_init'});
      expect((await client.next())['type'], 'connection_ack');

      Future<String> response(String field) async {
        client.send({
          'id': field,
          'type': start,
          'payload': {'query': 'subscription { $field }'},
        });
        var message = await client.next();
        // Until its end; an `error` is the end itself.
        if (message['type'] != 'error') await client.next();
        return json.encode(message['payload']);
      }

      for (var field in ['fails', 'event { a }']) {
        expect(
          await response(field),
          allOf(contains('Internal server error'), isNot(contains('secret'))),
        );
      }
      expect(logged, ['secret', 'secret']);
      for (var field in ['forbidden', 'event { b }']) {
        expect(await response(field), contains('"Not yours"'));
      }
      expect(logged, hasLength(2));
      await client.close();
    }
  });
}
