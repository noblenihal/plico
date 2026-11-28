import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import 'api.dart';

/// Student voices. Lines are fetched ahead of time where possible, so a
/// student starts speaking the moment they are called on.
class Voice {
  Voice(this.api, this.onCharged);

  final Api api;

  /// Called with what a freshly generated line cost.
  final void Function(Charge charge) onCharged;

  final AudioPlayer _player = AudioPlayer();
  final Map<String, Future<String?>> _ready = {};
  Completer<void>? _playing;

  String _key(String text, Student s) => '${s.voice}|$text';

  /// Starts generating a line in the background. Safe to call repeatedly.
  Future<String?> prefetch(String text, Student s) {
    if (text.trim().isEmpty) return Future.value(null);
    final key = _key(text, s);
    return _ready.putIfAbsent(key, () => _load(key, text, s));
  }

  Future<String?> _load(String key, String text, Student s) async {
    try {
      final r = await api.tts(text, s);
      final bytes = r.bytes;
      onCharged(r.charge);
      if (kIsWeb) return 'data:audio/wav;base64,${base64Encode(bytes)}';
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/cc_${key.hashCode.toUnsigned(32)}.wav');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      _ready.remove(key); // allow a retry later
      return null;
    }
  }

  /// Speaks a line and completes when it finishes, or when [stop] is called.
  /// [onStart] runs as the sound starts, so a caption never shows before the voice.
  /// Returns false if the audio couldn't be produced.
  Future<bool> speak(String text, Student s, {VoidCallback? onStart}) async {
    final source = await prefetch(text, s);
    if (source == null) return false;
    await stop();
    final done = Completer<void>();
    _playing = done;
    StreamSubscription<PlayerState>? sub;
    try {
      if (source.startsWith('data:')) {
        await _player.setUrl(source);
      } else {
        await _player.setFilePath(source);
      }
      sub = _player.playerStateStream.listen((st) {
        if (st.processingState == ProcessingState.completed && !done.isCompleted) done.complete();
      });
      onStart?.call();
      unawaited(_player.play());
      await done.future.timeout(const Duration(seconds: 90), onTimeout: () {});
      return true;
    } catch (_) {
      return false;
    } finally {
      await sub?.cancel();
      if (!done.isCompleted) done.complete();
      try {
        await _player.stop();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    final p = _playing;
    if (p != null && !p.isCompleted) p.complete();
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await stop();
    try {
      await _player.dispose();
    } catch (_) {}
  }
}
