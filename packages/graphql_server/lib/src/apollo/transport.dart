import 'package:graphql_schema2/graphql_schema2.dart';

/// A basic message in the Apollo WebSocket protocol.
class OperationMessage {
  /// The message types of the protocol.
  static const String gqlConnectionInit = 'connection_init',
      gqlConnectionAck = 'connection_ack',
      gqlConnectionKeepAlive = 'ka',
      gqlConnectionError = 'connection_error',
      gqlStart = 'start',
      gqlStop = 'stop',
      gqlConnectionTerminate = 'connection_terminate',
      gqlData = 'data',
      gqlError = 'error',
      gqlComplete = 'complete';

  /// The same message types, by their former names.
  static const String legacyGqlConnectionInit = 'connection_init',
      legacyGqlConnectionAck = 'connection_ack',
      legacyGqlConnectionKeepAlive = 'ka',
      legacyGqlConnectionError = 'connection_error',
      legacyGqlStart = 'start',
      legacyGqlStop = 'stop',
      legacyGqlConnectionTerminate = 'connection_terminate',
      legacyGqlData = 'data',
      legacyGqlError = 'error',
      legacyGqlComplete = 'complete';

  // static const String gqlConnectionInit = 'GQL_CONNECTION_INIT',
  //     gqlConnectionAck = 'GQL_CONNECTION_ACK',
  //     gqlConnectionKeepAlive = 'GQL_CONNECTION_KEEP_ALIVE',
  //     gqlConnectionError = 'GQL_CONNECTION_ERROR',
  //     gqlStart = 'GQL_START',
  //     gqlStop = 'GQL_STOP',
  //     gqlConnectionTerminate = 'GQL_CONNECTION_TERMINATE',
  //     gqlData = 'GQL_DATA',
  //     gqlError = 'GQL_ERROR',
  //     gqlComplete = 'GQL_COMPLETE';
  /// The payload of this message, if any.
  final dynamic payload;

  /// The operation this message is of, if any.
  final String? id;

  /// The type of this message.
  final String type;

  /// Creates a message.
  OperationMessage(this.type, {this.payload, this.id});

  /// Reads a message from its JSON object; throws an [ArgumentError] if it has
  /// no string `type`, or an `id` that is not a string or number.
  factory OperationMessage.fromJson(Map map) {
    var type = map['type'];
    var payload = map['payload'];
    var id = map['id'];

    if (type == null) {
      throw ArgumentError.notNull('type');
    } else if (type is! String) {
      throw ArgumentError.value(type, 'type', 'must be a string');
    } else if (id is num) {
      id = id.toString();
    } else if (id != null && id is! String) {
      throw ArgumentError.value(id, 'id', 'must be a string or number');
    }

    // TODO: This is technically a violation of the spec.
    // https://github.com/apollographql/subscriptions-transport-ws/issues/551
    if (map.containsKey('query') ||
        map.containsKey('operationName') ||
        map.containsKey('variables')) {
      payload = Map.from(map);
    }
    return OperationMessage(type, id: id as String?, payload: payload);
  }

  /// This message as JSON.
  Map<String, dynamic> toJson() {
    var out = <String, dynamic>{'type': type};
    if (id != null) out['id'] = id;
    if (payload != null) out['payload'] = payload;
    return out;
  }
}

/// The result of an operation.
class GraphQLResult {
  /// The data, or a [Stream] of results for a subscription.
  final dynamic data;

  /// The errors of the operation, if any. [data] may still hold the fields that
  /// did not fail, as that of a [GraphQLException] does.
  final Iterable<GraphQLExceptionError> errors;

  /// Creates a result.
  GraphQLResult(this.data, {this.errors = const []});
}
