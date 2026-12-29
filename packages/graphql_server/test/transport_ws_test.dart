import 'dart:async';
import 'dart:convert';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:graphql_server2/graphql_transport_ws.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

/// A [TransportWSServer] of [graphQL], which may reject connections.
class _Server extends TransportWSServer {
  final GraphQL graphQL;
  final bool accept;

  _Server(
    super.channel,
    this.graphQL, {
    required super.close,
    super.connectionInitWaitTimeout,
    this.accept = true,
  });

  @override
  bool onConnect(Map<String, dynamic>? payload) => accept;

  @override
  Future<Object?> onSubscribe(
    String id,
    String query, {
    Map<String, dynamic>? variables,
    String? operationName,
    Map<String, dynamic>? extensions,
  }) => query == 'throw'
      ? throw StateError('secret')
      : graphQL.parseAndExecute(
          query,
          variableValues: variables ?? const {},
          operationName: operationName,
        );
}

/// A client of a [_Server], over an in-memory channel.
class _Client {
  final _channel = StreamChannelController<String>();
  final _messages = <Map>[];
  final _waiting = <Completer<Map>>[];
  int? closeCode;
  String? closeReason;
  late final _Server server;

  _Client(
    GraphQL graphQL, {
    bool accept = true,
    Duration timeout = const Duration(seconds: 3),
  }) {
    server = _Server(
      _channel.local,
      graphQL,
      accept: accept,
      connectionInitWaitTimeout: timeout,
      close: (code, reason) {
        closeCode = code;
        closeReason = reason;
        _channel.local.sink.close();
      },
    );
    _channel.foreign.stream.listen((text) {
      var message = json.decode(text) as Map;
      if (_waiting.isNotEmpty) {
        _waiting.removeAt(0).complete(message);
      } else {
        _messages.add(message);
      }
    });
  }

  void send(Map<String, dynamic> message) =>
      _channel.foreign.sink.add(json.encode(message));

  /// The next message from the server.
  Future<Map> next() {
    if (_messages.isNotEmpty) return Future.value(_messages.removeAt(0));
    var completer = Completer<Map>();
    _waiting.add(completer);
    return completer.future.timeout(const Duration(seconds: 3));
  }

  Future<void> connect() async {
    send({'type': 'connection_init'});
    expect(await next(), {'type': 'connection_ack'});
  }

  /// Waits for the server to end the connection.
  Future<void> closed() => server.done.timeout(const Duration(seconds: 3));

  void disconnect() => _channel.foreign.sink.close();
}

/// A scalar whose values cannot be written as JSON.
class _Odd extends GraphQLScalarType<Object, Object> {
  @override
  String get name => 'Odd';

  @override
  String get description => 'Anything.';

  @override
  Object serialize(Object value) => value;

  @override
  Object deserialize(Object serialized) => serialized;

  @override
  ValidationResult<Object> validate(String key, input) =>
      ValidationResult.ok(input as Object);

  @override
  GraphQLType<Object, Object> coerceToInputObject() => this;
}

/// Waits until [condition] holds.
Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'Timed out waiting');
}

void main() {
  late StreamController<int> ticks;
  var cancelled = false;
  // Opened to let the `slow` subscription's resolver return its stream.
  var gate = Completer<void>();
  var slowCancelled = false;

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
          field('partial', graphQLString, resolve: (_, _) => throw 'Oops'),
          field('odd', _Odd(), resolve: (_, _) => Object()),
        ],
      ),
      subscriptionType: objectType(
        'Subscription',
        fields: [
          field(
            'odd',
            _Odd(),
            resolve: (_, _) => Stream.value({'odd': Object()}),
          ),
          field(
            'tick',
            graphQLInt,
            resolve: (_, _) => ticks.stream.map((n) => {'tick': n}),
          ),
          field(
            'slow',
            graphQLInt,
            resolve: (_, _) async {
              await gate.future;
              return StreamController<Map<String, dynamic>>(
                onCancel: () => slowCancelled = true,
              ).stream;
            },
          ),
        ],
      ),
    ),
  );

  setUp(() {
    gate = Completer<void>();
    slowCancelled = false;
    cancelled = false;
    ticks = StreamController<int>(onCancel: () => cancelled = true);
  });

  group('operations', () {
    test('a query gives one result, then completes', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': '1',
        'type': 'subscribe',
        'payload': {
          'query': r'query($n: String) { hello(name: $n) }',
          'variables': {'n': 'Dart'},
        },
      });
      expect(await client.next(), {
        'id': '1',
        'type': 'next',
        'payload': {
          'data': {'hello': 'Hello, Dart!'},
        },
      });
      expect(await client.next(), {'id': '1', 'type': 'complete'});
    });

    test('a subscription gives its events, then completes', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { tick }'},
      });
      await until(() => ticks.hasListener);
      ticks
        ..add(1)
        ..add(2);
      expect((await client.next())['payload'], {
        'data': {'tick': 1},
      });
      expect((await client.next())['payload'], {
        'data': {'tick': 2},
      });
      await ticks.close();
      expect(await client.next(), {'id': 's', 'type': 'complete'});
    });

    test('a complete from the client stops a subscription', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { tick }'},
      });
      await until(() => ticks.hasListener);
      client.send({'id': 's', 'type': 'complete'});
      await until(() => cancelled);

      // The id can be used again.
      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': '{ hello }'},
      });
      expect((await client.next())['type'], 'next');
    });

    test('an invalid operation is an error, without a complete', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': '1',
        'type': 'subscribe',
        'payload': {'query': '{ hello }}'},
      });
      var error = await client.next();
      expect(error['type'], 'error');
      expect(error['id'], '1');
      expect(
        error['payload'],
        isA<List>().having((l) => l, 'errors', isNotEmpty),
      );

      client.send({'type': 'ping'});
      expect(await client.next(), {'type': 'pong'});
    });

    test('an operation with failed fields is sent with its data', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': '1',
        'type': 'subscribe',
        'payload': {'query': '{ hello partial }'},
      });
      var message = await client.next();
      expect(message['type'], 'next');
      expect(message['payload'], {
        'errors': [
          containsPair('path', ['partial']),
        ],
        'data': {'hello': isA<String>(), 'partial': null},
      });
      expect(await client.next(), {'type': 'complete', 'id': '1'});
    });

    test('the end of the connection stops its subscriptions', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { tick }'},
      });
      await until(() => ticks.hasListener);
      client.disconnect();
      await client.closed();
      await until(() => cancelled);
    });

    test('a stream given after a complete is cleaned up', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { slow }'},
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      client.send({'id': 's', 'type': 'complete'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete();
      await until(() => slowCancelled);
    });

    test('a complete of an unknown id is ignored', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({'id': 'x', 'type': 'complete'});
      client.send({'type': 'ping'});
      expect(await client.next(), {'type': 'pong'});
      expect(client.closeCode, isNull);
    });
  });

  group('closes the connection', () {
    Future<void> expectClose(_Client client, int code) async {
      await client.closed();
      expect(client.closeCode, code);
    }

    test('for an operation before the connection is acknowledged', () async {
      var client = _Client(graphQL);
      client.send({
        'id': '1',
        'type': 'subscribe',
        'payload': {'query': '{ hello }'},
      });
      await expectClose(client, TransportWSCloseCode.unauthorized);
    });

    test('for a second connection_init', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({'type': 'connection_init'});
      await expectClose(
        client,
        TransportWSCloseCode.tooManyInitialisationRequests,
      );
    });

    test('for a subscribe of an id in use', () async {
      var client = _Client(graphQL);
      await client.connect();
      Map<String, dynamic> subscribe() => {
        'id': 's',
        'type': 'subscribe',
        'payload': {'query': 'subscription { tick }'},
      };
      client.send(subscribe());
      await until(() => ticks.hasListener);
      client.send(subscribe());
      await expectClose(client, TransportWSCloseCode.subscriberAlreadyExists);
      await until(() => cancelled);
    });

    test('for an unknown type, or a message that is not JSON', () async {
      var client = _Client(graphQL);
      client.send({'type': 'start'});
      await expectClose(client, TransportWSCloseCode.badRequest);

      var other = _Client(graphQL);
      other._channel.foreign.sink.add('not json');
      await expectClose(other, TransportWSCloseCode.badRequest);
    });

    test('for an error of the connection, such as a binary message', () async {
      var client = _Client(graphQL);
      client._channel.foreign.sink.addError(TypeError());
      await expectClose(client, TransportWSCloseCode.badRequest);
    });

    test('for a subscribe without a query', () async {
      var client = _Client(graphQL);
      await client.connect();
      client.send({'id': '1', 'type': 'subscribe', 'payload': {}});
      await expectClose(client, TransportWSCloseCode.badRequest);
    });

    test('without a connection_init in time', () async {
      var client = _Client(graphQL, timeout: const Duration(milliseconds: 20));
      await expectClose(
        client,
        TransportWSCloseCode.connectionInitialisationTimeout,
      );
    });

    test('when onConnect rejects the connection', () async {
      var client = _Client(graphQL, accept: false);
      client.send({'type': 'connection_init'});
      await expectClose(client, TransportWSCloseCode.forbidden);
    });
  });

  test('a result that is not JSON is the error of its operation', () async {
    var client = _Client(graphQL);
    await client.connect();
    for (var query in ['{ odd }', 'subscription { odd }']) {
      client.send({
        'id': '1',
        'type': 'subscribe',
        'payload': {'query': query},
      });
      var error = await client.next();
      expect(error['type'], 'error', reason: query);
      expect(error['id'], '1');
      expect(
        error['payload'][0]['message'],
        contains('cannot be written as JSON'),
      );
    }
    // The connection, and the id, can still be used.
    client.send({
      'id': '1',
      'type': 'subscribe',
      'payload': {'query': '{ hello }'},
    });
    expect((await client.next())['type'], 'next');
    client.disconnect();
  });

  test('textChannel can be closed after messages were sent', () async {
    // The sink of a WebSocket fails if it is closed during addStream.
    var socket = StreamChannelController<dynamic>();
    var text = textChannel(socket.local);
    text.sink.add('a');
    await Future<void>.delayed(Duration.zero);
    var received = socket.foreign.stream.toList();
    await socket.local.sink.close();
    expect(await received, ['a']);
    // Dropped, or an error for the sender, but not an uncaught one.
    await text.sink.close();
  });

  test('only errors meant for the client are told to it', () async {
    var client = _Client(graphQL);
    await client.connect();
    for (var (query, message) in [
      ('throw', 'Internal server error'),
      ('{ hello(name: 1) }', startsWith('Type coercion error')),
      ('{ § }', isNot('Internal server error')),
    ]) {
      client.send({
        'id': '1',
        'type': 'subscribe',
        'payload': {'query': query},
      });
      var error = await client.next();
      expect(error['type'], 'error', reason: query);
      expect(error['payload'][0]['message'], message, reason: query);
    }
    client.disconnect();
  });

  test('textChannel drops messages after a close with a close code', () async {
    var channel = StreamChannelController<String>();
    int? closeCode;
    var server = _Server(
      textChannel(channel.local),
      graphQL,
      // Closes the channel itself, as that of a WebSocket.
      close: (code, reason) {
        closeCode = code;
        channel.local.sink.close();
      },
    );
    channel.foreign.stream.listen(null);
    // The acknowledgement is on its way when the invalid message closes it: an
    // uncaught error would fail this test.
    channel.foreign.sink
      ..add('{"type":"connection_init"}')
      ..add('xx');
    await server.done.timeout(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(closeCode, 4400);
  });
}
