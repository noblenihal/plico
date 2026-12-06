import 'dart:js_interop';

@JS('plicoLive')
external _PlicoLive? get _live;

extension type _PlicoLive._(JSObject _) implements JSObject {
  external JSPromise<JSString> prime();
  external JSPromise<JSString> retryMic();
  external void connect(String url, String hello, JSFunction onEvent);
  external void send(String json);
  external void mute(bool on);
  external void end();
  external void stop();
}

/// Thin bridge to `web/live_audio.js`. Audio never passes through Dart: the
/// script streams the mic to the server and plays the panel itself. Dart only
/// gets JSON events.
class LiveAudio {
  static bool get supported => _live != null;

  /// Call synchronously inside the tap that starts the interview, before any
  /// await: browsers only allow the mic prompt and audio from a user gesture.
  /// Resolves to "ok", "denied" or "missing".
  static Future<String> prime() {
    final live = _live;
    if (live == null) return Future.value('unsupported');
    return live.prime().toDart.then((s) => s.toDart);
  }

  static Future<String> retryMic() {
    final live = _live;
    if (live == null) return Future.value('unsupported');
    return live.retryMic().toDart.then((s) => s.toDart);
  }

  static void connect(String url, String hello, void Function(String) onEvent) =>
      _live?.connect(url, hello, ((JSString s) => onEvent(s.toDart)).toJS);

  static void send(String json) => _live?.send(json);
  static void mute(bool on) => _live?.mute(on);
  static void end() => _live?.end();
  static void stop() => _live?.stop();
}
