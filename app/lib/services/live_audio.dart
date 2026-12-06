// The browser's live-call audio (`web/live_audio.js`): mic, playback and the
// WebSocket. Live interviews run on the web; other platforms get a stub.
export 'live_audio_stub.dart' if (dart.library.js_interop) 'live_audio_web.dart';
