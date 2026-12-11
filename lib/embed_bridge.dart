import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'config.dart';

/// Talks to `web/embed.js` on the page that holds the chat in an iframe.
/// Does nothing when the app is opened on its own.
class EmbedBridge {
  StreamSubscription<web.MessageEvent>? _subscription;

  bool get isEmbedded => SalesbotConfig.embedOrigin.isNotEmpty;

  /// Calls [onSend] for each message the page asks the visitor to send.
  void listen(void Function(String text) onSend) {
    if (!isEmbedded) return;
    _subscription = web.EventStreamProviders.messageEvent
        .forTarget(web.window)
        .listen((event) {
          if (event.origin != SalesbotConfig.embedOrigin) return;
          final data = event.data.dartify();
          if (data is! Map || data['type'] != 'eme-chat:send') return;
          final text = data['text'];
          if (text is String) onSend(text);
        });
  }

  /// The chat is connected; the page can pass messages on.
  void ready() => _post('eme-chat:ready');

  void close() => _post('eme-chat:close');

  void _post(String type) {
    if (!isEmbedded) return;
    web.window.parent?.postMessage(
      {'type': type}.jsify(),
      SalesbotConfig.embedOrigin.toJS,
    );
  }

  void dispose() => _subscription?.cancel();
}
