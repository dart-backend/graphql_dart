import 'dart:async';
import 'dart:convert';

import 'package:stream_channel/stream_channel.dart';

import 'transport.dart';

/// A client connected to a `Server`, as a channel of [OperationMessage]s.
class RemoteClient extends StreamChannelMixin<OperationMessage> {
  /// The JSON objects of the connection.
  final StreamChannel<Map> channel;

  /// Synchronous, so that messages sent before [close] are not lost.
  final StreamChannelController<OperationMessage> _ctrl =
      StreamChannelController(sync: true);

  /// Creates a client of a [channel] of decoded JSON objects.
  RemoteClient.withoutJson(this.channel) {
    // A message sent after the connection has closed is dropped.
    _ctrl.local.stream.listen((m) => _addTo(channel.sink, m.toJson()));
    // The end of [channel], and its errors, are passed on, so that a server
    // knows when the connection has ended. A message that is not one, such
    // as one without a string `type`, is left out.
    channel.stream.listen(
      (m) {
        OperationMessage message;
        try {
          message = OperationMessage.fromJson(m);
        } on ArgumentError {
          return;
        }
        _addTo(_ctrl.local.sink, message);
      },
      onError: _ctrl.local.sink.addError,
      onDone: _ctrl.local.sink.close,
    );
  }

  /// Creates a client of a [channel] of JSON text, such as a WebSocket's.
  RemoteClient(StreamChannel<String> channel)
    : this.withoutJson(_jsonChannel(channel));

  /// The JSON objects of the text messages of [channel]; a message that is
  /// not a JSON object is left out.
  ///
  /// Not `jsonDocument.bind(channel).cast<Map>()`, whose sink fails with a
  /// `TypeError` as soon as anything is added to it.
  static StreamChannel<Map> _jsonChannel(StreamChannel<String> channel) {
    var outgoing = StreamController<Map>();
    outgoing.stream
        .map(_encode)
        .listen((m) => _addTo(channel.sink, m), onDone: channel.sink.close);
    return StreamChannel(
      channel.stream.expand((text) {
        try {
          var message = json.decode(text);
          return message is Map ? [message] : const <Map>[];
        } on FormatException {
          return const <Map>[];
        }
      }),
      outgoing.sink,
    );
  }

  /// The JSON of [message], with an error for a payload that has none.
  static String _encode(Map message) {
    try {
      return json.encode(message);
    } on JsonUnsupportedObjectError {
      return json.encode({
        ...message,
        'payload': {
          'errors': [
            {'message': 'The result cannot be written as JSON.'},
          ],
        },
      });
    }
  }

  /// Adds [message] to [sink], unless the sink is closed.
  static void _addTo<T>(StreamSink<T> sink, T message) {
    try {
      sink.add(message);
    } on StateError {
      // Closed: the connection has ended.
    }
  }

  @override
  StreamSink<OperationMessage> get sink => _ctrl.foreign.sink;

  @override
  Stream<OperationMessage> get stream => _ctrl.foreign.stream;

  /// Closes the connection, after the messages already sent.
  void close() {
    channel.sink.close();
    _ctrl.local.sink.close();
  }
}
