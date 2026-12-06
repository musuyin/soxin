import 'package:flutter/services.dart';

class ChatBackground {
  static const _channel = MethodChannel('app.soxin.soxin/chat_background');
  int _active = 0;

  Future<void> start() async {
    if (_active++ == 0) await _invoke('start');
  }

  Future<void> stop() async {
    if (--_active == 0) await _invoke('stop');
  }

  Future<void> replyReady(String id) => _invoke('replyReady', id);

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // The request can still finish while the process is available.
    } on MissingPluginException {
      // Hosts without a mobile background execution API use the HTTP client.
    }
  }
}
