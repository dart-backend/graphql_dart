import 'dart:async';

import 'package:graphql_schema2/graphql_schema2.dart';

import '../client_exception.dart';
import 'remote_client.dart';
import 'transport.dart';

/// The server side of one connection of Apollo's older
/// `subscriptions-transport-ws` protocol.
///
/// Extend it, and implement [onConnect] and [onOperation].
abstract class Server {
  /// The client of the connection.
  final RemoteClient client;

  /// How often to send a keep-alive message once connected, if at all.
  final Duration? keepAliveInterval;

  /// How long to wait for a `connection_init` before closing the connection;
  /// forever, if `null`.
  final Duration? connectionInitWaitTimeout;
  final Completer _done = Completer();
  StreamSubscription<OperationMessage>? _sub;
  bool _init = false, _ended = false;

  /// Completes when the running [onConnect] is done.
  Completer<void>? _connecting;
  Timer? _timer, _initTimer;

  /// The running operations, by id, so that `stop` and the end of the
  /// connection can cancel them.
  final _operations = <String, _Operation>{};

  /// Completes when the connection has ended, also when it failed.
  Future get done => _done.future;

  /// Starts serving [client].
  Server(
    this.client, {
    this.keepAliveInterval,
    this.connectionInitWaitTimeout,
  }) {
    if (connectionInitWaitTimeout case var timeout?) {
      _initTimer = Timer(
        timeout,
        () => _reject('The connection was not initialised in time.'),
      );
    }
    _sub = client.stream.listen(
      (msg) async {
        if (msg.type == OperationMessage.gqlConnectionInit) {
          if (_init || _connecting != null) return;
          _initTimer?.cancel();
          var connecting = _connecting = Completer<void>();
          try {
            Map? connectionParams;
            if (msg.payload is Map) {
              connectionParams = msg.payload as Map?;
            } else if (msg.payload != null) {
              throw GraphQLException.fromMessage(
                '${msg.type} payload must be a map (object).',
              );
            }

            var connect = await onConnect(client, connectionParams);
            // The connection may have ended while onConnect ran.
            if (_ended) return;
            if (!connect) throw false;
            _init = true;
            client.sink.add(
              OperationMessage(OperationMessage.gqlConnectionAck),
            );

            if (keepAliveInterval != null) {
              client.sink.add(
                OperationMessage(OperationMessage.gqlConnectionKeepAlive),
              );
              _timer ??= Timer.periodic(keepAliveInterval!, (timer) {
                client.sink.add(
                  OperationMessage(OperationMessage.gqlConnectionKeepAlive),
                );
              });
            }
          } catch (e) {
            await _reject(
              e == false
                  ? 'The connection was rejected.'
                  : clientExceptionOf(e).errors.map((e) => e.message).join(' '),
            );
          } finally {
            _connecting = null;
            connecting.complete();
          }
          return;
        }

        // Clients send operations without waiting for the connection to be
        // acknowledged, which takes as long as onConnect does.
        await _connecting?.future;
        if (_init && !_ended) {
          if (msg.type == OperationMessage.gqlStart) {
            await _start(msg);
          } else if (msg.type == OperationMessage.gqlStop) {
            if (msg.id case var id?) _stop(id);
          } else if (msg.type == OperationMessage.gqlConnectionTerminate) {
            await _end();
            client.close();
          }
        }
      },
      // A connection that failed is closed, rather than kept open unanswered.
      onError: (_) async {
        await _end();
        client.close();
      },
      onDone: _end,
    );
  }

  Future<void> _start(OperationMessage msg) async {
    var id = msg.id;
    if (id == null) {
      return _reportError('${msg.type} id is required.');
    }

    // An invalid `start` is reported to the client, and the connection kept.
    String? invalid;
    var payload = msg.payload;
    if (payload == null) {
      invalid = '${msg.type} payload is required.';
    } else if (payload is! Map) {
      invalid = '${msg.type} payload must be a map (object).';
    } else if (payload['query'] is! String) {
      invalid = '${msg.type} payload must contain a string named "query".';
    } else if (payload['variables'] != null && payload['variables'] is! Map) {
      invalid =
          '${msg.type} payload\'s "variables" field must be a map (object).';
    } else if (payload['operationName'] != null &&
        payload['operationName'] is! String) {
      invalid =
          '${msg.type} payload\'s "operationName" field must be a string.';
    }
    if (invalid != null) {
      return client.sink.add(
        OperationMessage(
          OperationMessage.gqlError,
          id: id,
          payload: {'message': invalid},
        ),
      );
    }

    payload as Map;
    // A `start` of an id in use replaces its operation, which is stopped.
    // Registered before running, so a `stop` that comes while it runs is
    // seen.
    _operations.remove(id)?.cancel();
    var operation = _operations[id] = _Operation();

    GraphQLResult result;
    try {
      result = await onOperation(
        id,
        payload['query'] as String,
        (payload['variables'] as Map?)?.cast<String, dynamic>(),
        payload['operationName'] as String?,
      );
    } catch (e) {
      if (!_isActive(id, operation)) return;
      _send(id, operation, _responseOf(e));
      return _finish(id, operation);
    }
    if (!_isActive(id, operation)) {
      // Stopped while it ran: a stream it gave is listened to and cancelled
      // at once, so that its source cleans up.
      var data = result.data;
      if (data is Map && data['data'] is Stream) data = data['data'];
      if (data is Stream) data.listen(null).cancel();
      return;
    }

    var data = result.data;
    if (result.errors.isNotEmpty) {
      _send(id, operation, {
        'errors': result.errors.map((e) => e.toJson()).toList(),
        'data': ?data,
      });
      return _finish(id, operation);
    }

    if (data is Map && data['data'] is Stream) data = data['data'];

    if (data is Stream) {
      operation.subscription = data.listen(
        (event) {
          // Events are execution results, of `data` and maybe `errors`.
          _send(
            id,
            operation,
            event is Map && event.containsKey('data') ? event : {'data': event},
          );
        },
        onError: (Object e) {
          _send(id, operation, _responseOf(e));
          _finish(id, operation);
        },
        onDone: () => _finish(id, operation),
        cancelOnError: true,
      );
    } else {
      _send(id, operation, {'data': data});
      _finish(id, operation);
    }
  }

  /// Whether [operation] is still the operation of [id], neither stopped nor
  /// replaced.
  bool _isActive(String id, _Operation operation) =>
      !_ended && identical(_operations[id], operation);

  /// The response of [e], without the message of an internal error.
  Map<String, dynamic> _responseOf(Object e) => clientExceptionOf(e).toJson();

  void _send(String id, _Operation operation, Object? payload) {
    if (_isActive(id, operation)) {
      client.sink.add(
        OperationMessage(OperationMessage.gqlData, id: id, payload: payload),
      );
    }
  }

  /// Ends operation [id], with a `complete` message.
  void _finish(String id, _Operation operation) {
    if (!_isActive(id, operation)) return;
    _operations.remove(id);
    client.sink.add(OperationMessage(OperationMessage.gqlComplete, id: id));
  }

  /// Stops operation [id], at the client's request.
  void _stop(String id) {
    var operation = _operations.remove(id);
    if (operation == null) return;
    operation.cancel();
    client.sink.add(OperationMessage(OperationMessage.gqlComplete, id: id));
  }

  /// Stops all operations and the keep-alive timer, once the connection has
  /// ended, and completes [done].
  Future<void> _end() async {
    if (_ended) return;
    _ended = true;
    _timer?.cancel();
    _initTimer?.cancel();
    for (var operation in _operations.values) {
      operation.cancel();
    }
    _operations.clear();
    await _sub?.cancel();
    if (!_done.isCompleted) _done.complete();
  }

  /// Tells the client why it is not accepted, and closes the connection.
  Future<void> _reject(String message) async {
    if (_ended) return;
    _reportError(message);
    await _end();
    client.close();
  }

  void _reportError(String message) {
    client.sink.add(
      OperationMessage(
        OperationMessage.gqlConnectionError,
        payload: {'message': message},
      ),
    );
  }

  /// Decides whether to accept the connection, given the payload of its
  /// `connection_init`, such as credentials.
  ///
  /// If it returns `false` or throws, the client is told, and the connection is
  /// closed.
  FutureOr<bool> onConnect(RemoteClient client, [Map? connectionParams]);

  /// Runs an operation. The data of the result may be a [Stream], for a
  /// subscription.
  ///
  /// If it throws anything but a [GraphQLException], the client is only told
  /// that there was an internal error: catch and log it here.
  FutureOr<GraphQLResult> onOperation(
    String? id,
    String query, [
    Map<String, dynamic>? variables,
    String? operationName,
  ]);
}

/// A running operation, and its subscription once it is a subscription.
class _Operation {
  StreamSubscription? subscription;

  void cancel() => subscription?.cancel();
}
