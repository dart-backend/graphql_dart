import 'dart:async';

import 'package:stream_channel/stream_channel.dart';

/// The text messages of [channel], such as a `WebSocketChannel`, for a
/// `TransportWSServer` or a `RemoteClient`.
///
/// Unlike `channel.cast<String>()`, it writes messages one by one rather than
/// with `addStream`, which would keep the channel's sink from being closed.
/// Closing its sink closes that of [channel].
StreamChannel<String> textChannel(StreamChannel<dynamic> channel) {
  var outgoing = StreamController<String>();
  outgoing.stream.listen((message) {
    try {
      channel.sink.add(message);
    } on StateError {
      // Closed directly, as a server does with a close code, while the message
      // was on its way: it is dropped.
    }
  }, onDone: channel.sink.close);
  channel.sink.done.whenComplete(outgoing.close).ignore();
  return StreamChannel(channel.stream.cast<String>(), outgoing.sink);
}
