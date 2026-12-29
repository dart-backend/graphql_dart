import 'dart:async';
import 'dart:io';

import 'package:angel3_framework/angel3_framework.dart';
import 'package:angel3_framework/http.dart';
import 'package:graphql_parser2/graphql_parser2.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:graphql_server2/graphql_transport_ws.dart';
import 'package:graphql_server2/subscriptions_transport_ws.dart' as stw;
import 'package:web_socket_channel/io.dart';

import 'errors.dart';

/// The WebSocket subprotocol of the `graphql-transport-ws` protocol, of the
/// `graphql-ws` library, which current clients use.
const graphQLTransportWSProtocol = 'graphql-transport-ws';

/// The WebSocket subprotocol of Apollo's older `subscriptions-transport-ws`
/// protocol.
const subscriptionsTransportWSProtocol = 'graphql-ws';

/// Decides whether to accept the WebSocket connection of [req], given the
/// payload of its `connection_init`, such as credentials.
typedef GraphQLWSConnectHandler = FutureOr<bool> Function(
  RequestContext req,
  Map? payload,
);

/// A [RequestHandler] that serves a spec-compliant GraphQL backend, over
/// WebSockets. This endpoint only supports WebSockets, and can be used to
/// deliver subscription events.
///
/// It speaks the protocol of the WebSocket subprotocol the client asks for:
///
/// * `graphql-transport-ws`, of the `graphql-ws` library, which current
///   clients use, such as Apollo Client 3, urql and GraphiQL 2;
/// * `graphql-ws`, of Apollo's older `subscriptions-transport-ws`, also when
///   the client asks for none.
///
/// [onConnect] decides whether to accept a connection; all are accepted by
/// default. A client that is not accepted, or sends no `connection_init`
/// within [connectionInitWaitTimeout], is disconnected.
/// [keepAliveInterval] sets how often to send a keep-alive message.
///
/// A web page of another site can open a WebSocket with its visitor's cookies,
/// so a connection whose `Origin` is not the host of the request is answered
/// with status 403, unless it is one of [allowedOrigins], such as
/// `https://app.example.com`; `*` allows all. A client that sends no `Origin`,
/// as those that are not browsers, is accepted. Behind a proxy that changes the
/// `Host` header, list the origin of the site itself too.
///
/// See:
/// * https://github.com/enisdenjo/graphql-ws/blob/master/PROTOCOL.md
/// * https://github.com/apollographql/subscriptions-transport-ws
RequestHandler graphQLWS(
  GraphQL graphQL, {
  Duration? keepAliveInterval,
  Duration connectionInitWaitTimeout = const Duration(seconds: 3),
  GraphQLWSConnectHandler? onConnect,
  Iterable<String> allowedOrigins = const [],
}) {
  var allowed = {for (var origin in allowedOrigins) origin.toLowerCase()};

  return (req, res) async {
    if (req is! HttpRequestContext) {
      throw AngelHttpException.badRequest(
        message: 'The `graphQLWS` endpoint only accepts HTTP/1.1 requests.',
      );
    }
    if (!WebSocketTransformer.isUpgradeRequest(req.rawRequest!)) {
      throw AngelHttpException.badRequest(
        message: 'The `graphQLWS` endpoint only accepts WebSockets.',
      );
    }

    var headers = req.rawRequest!.headers;
    var origin = headers.value('origin')?.toLowerCase();
    if (origin != null &&
        !allowed.contains('*') &&
        !allowed.contains(origin) &&
        Uri.tryParse(origin)?.authority !=
            headers.value('host')?.toLowerCase()) {
      throw AngelHttpException.forbidden(
        message: 'WebSockets of the origin "$origin" are not allowed.',
      );
    }

    await res.detach();
    var socket = await WebSocketTransformer.upgrade(
      req.rawRequest!,
      protocolSelector: (protocols) {
        // The modern protocol, if the client offers both.
        for (var protocol in [
          graphQLTransportWSProtocol,
          subscriptionsTransportWSProtocol,
        ]) {
          if (protocols.contains(protocol)) return protocol;
        }
        throw AngelHttpException.badRequest(
          message:
              'Only the "$graphQLTransportWSProtocol" and '
              '"$subscriptionsTransportWSProtocol" protocols are allowed.',
        );
      },
    );
    var run = _Runner(graphQL, req, res);
    try {
      var channel = IOWebSocketChannel(socket);
      var text = textChannel(channel);

      if (socket.protocol == graphQLTransportWSProtocol) {
        var server = _TransportWSServer(
          text,
          run,
          onConnect,
          close: (code, reason) => channel.sink.close(code, reason),
          connectionInitWaitTimeout: connectionInitWaitTimeout,
          keepAliveInterval: keepAliveInterval,
        );
        await server.done;
      } else {
        var server = _LegacyServer(
          stw.RemoteClient(text),
          run,
          onConnect,
          keepAliveInterval: keepAliveInterval,
          connectionInitWaitTimeout: connectionInitWaitTimeout,
        );
        await server.done;
      }
    } finally {
      // Resolvers may still use what the shutdown hooks of the request release,
      // which run when it is closed; that is left to those that detach a
      // response.
      await run.done();
      await req.close();
    }
  };
}

/// Runs the operations of the WebSocket of [req].
class _Runner {
  final GraphQL graphQL;
  final RequestContext req;
  final ResponseContext res;

  _Runner(this.graphQL, this.req, this.res);

  /// What is running: operations, until their subscriptions are cancelled or
  /// done, and `onConnect`.
  final _running = <Future<void>>{};

  /// Completes when nothing is running.
  Future<void> done() async {
    while (_running.isNotEmpty) {
      await Future.wait([..._running]);
    }
  }

  Future<T> _track<T>(Future<T> future) {
    late Future<void> running;
    running = future
        .then<void>((_) {}, onError: (_) {})
        .whenComplete(() => _running.remove(running));
    _running.add(running);
    return future;
  }

  /// [events], tracked until they are done, or their cancellation is.
  Stream<T> _trackEvents<T>(Stream<T> events) {
    var ended = Completer<void>();
    _track(ended.future);
    late StreamSubscription<T> subscription;
    var controller = StreamController<T>(sync: true);
    controller
      ..onListen = () {
        subscription = events.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
      }
      ..onPause = (() => subscription.pause())
      ..onResume = (() => subscription.resume())
      // Also called once the events are done.
      ..onCancel = () => subscription.cancel().whenComplete(ended.complete);
    return controller.stream;
  }

  Future<Object?> call(
    String query,
    Map<String, dynamic>? variables,
    String? operationName,
  ) => _track(_run(query, variables, operationName));

  Future<Object?> _run(
    String query,
    Map<String, dynamic>? variables,
    String? operationName,
  ) async {
    try {
      var result = await graphQL.parseAndExecute(
        query,
        operationName: operationName,
        sourceUrl: 'input',
        globalVariables: {'__requestctx': req, '__responsectx': res},
        variableValues: variables ?? const {},
      );
      return result is Stream<Map<String, dynamic>>
          ? _trackEvents(eventsForClient(req, result))
          : result;
    } on GraphQLException catch (e) {
      throw exceptionForClient(req, e);
    } on SyntaxError {
      rethrow;
    } catch (e, st) {
      logError(req, e, st);
      rethrow;
    }
  }

  /// Whether [onConnect] accepts the connection; what it throws is logged, but
  /// an [AngelHttpException] is given to the client.
  Future<bool> connect(GraphQLWSConnectHandler? onConnect, Map? payload) =>
      _track(_connect(onConnect, payload));

  Future<bool> _connect(
    GraphQLWSConnectHandler? onConnect,
    Map? payload,
  ) async {
    if (onConnect == null) return true;
    try {
      return await onConnect(req, payload);
    } on AngelHttpException catch (e) {
      throw GraphQLException.fromMessage(e.message);
    } on GraphQLException {
      rethrow;
    } catch (e, st) {
      logError(req, e, st);
      rethrow;
    }
  }
}

class _TransportWSServer extends TransportWSServer {
  final _Runner run;
  final GraphQLWSConnectHandler? connect;

  _TransportWSServer(
    super.channel,
    this.run,
    this.connect, {
    required super.close,
    super.connectionInitWaitTimeout,
    super.keepAliveInterval,
  });

  @override
  FutureOr<bool> onConnect(Map<String, dynamic>? payload) =>
      run.connect(connect, payload);

  @override
  Future<Object?> onSubscribe(
    String id,
    String query, {
    Map<String, dynamic>? variables,
    String? operationName,
    Map<String, dynamic>? extensions,
  }) => run(query, variables, operationName);
}

class _LegacyServer extends stw.Server {
  final _Runner run;
  final GraphQLWSConnectHandler? connect;

  _LegacyServer(
    super.client,
    this.run,
    this.connect, {
    super.keepAliveInterval,
    super.connectionInitWaitTimeout,
  });

  @override
  FutureOr<bool> onConnect(stw.RemoteClient client, [Map? connectionParams]) =>
      run.connect(connect, connectionParams);

  @override
  Future<stw.GraphQLResult> onOperation(
    String? id,
    String query, [
    Map<String, dynamic>? variables,
    String? operationName,
  ]) async {
    try {
      return stw.GraphQLResult(await run(query, variables, operationName));
    } on GraphQLException catch (e) {
      return stw.GraphQLResult(e.data, errors: e.errors);
    }
  }
}
