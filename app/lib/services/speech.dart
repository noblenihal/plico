import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// The teacher's microphone, using the device's own speech recogniser.
///
/// Recognisers stop on their own after a pause. A teacher explaining a topic
/// pauses all the time, so while [listening] is wanted we restart the
/// recogniser and stitch each session's words onto the last.
class Speech extends ChangeNotifier {
  final SpeechToText _stt = SpeechToText();

  bool _initTried = false;
  bool available = false;

  /// True while the teacher wants the mic on.
  bool listening = false;

  /// 0..1, for level meters.
  double level = 0;
  String? error;

  String _committed = '';
  String _current = '';

  /// Called with each stretch of speech that ended in a pause.
  void Function(String segment)? onSegment;
  int _session = 0;
  String _locale = 'en_IN';

  /// False for one-off dictation (a topic): stop at the first pause instead of restarting.
  bool _continuous = true;

  /// Android ends a session after every short pause, sometimes with a "no speech"
  /// error on top. One queued restart at a time, a few retries when a restart is
  /// refused, and a watchdog that revives the recogniser if it ever goes quiet
  /// while the teacher still wants the mic on.
  bool _restartQueued = false;
  int _failures = 0;
  Timer? _watchdog;

  /// Everything heard since the last [reset].
  String get text => [_committed, _current].where((s) => s.isNotEmpty).join(' ').trim();

  Future<bool> init() async {
    if (_initTried) return available;
    _initTried = true;
    try {
      available = await _stt.initialize(onError: _onError, onStatus: _onStatus);
    } catch (_) {
      available = false;
    }
    if (!available) {
      error = "Your microphone isn't available here. Switch \"You\" to Text to type instead.";
    }
    notifyListeners();
    return available;
  }

  Future<void> start(String locale, {bool continuous = true}) async {
    if (listening) return;
    _continuous = continuous;
    if (!await init()) return;
    _locale = await _resolve(locale);
    listening = true;
    error = null;
    _failures = 0;
    notifyListeners();
    _watchdog?.cancel();
    if (_continuous) {
      _watchdog = Timer.periodic(const Duration(milliseconds: 1500), (_) {
        if (listening && !_stt.isListening) _queueRestart();
      });
    }
    await _listen();
  }

  void _queueRestart([Duration delay = const Duration(milliseconds: 250)]) {
    if (_restartQueued || !listening) return;
    _restartQueued = true;
    Timer(delay, () {
      _restartQueued = false;
      _listen();
    });
  }

  Future<void> _listen() async {
    if (!listening || _stt.isListening) return;
    final finished = _current.trim();
    _commitCurrent();
    if (finished.isNotEmpty) onSegment?.call(finished);
    final id = ++_session;
    try {
      await _stt.listen(
        onResult: (r) => _onResult(id, r),
        onSoundLevelChange: _onLevel,
        listenOptions: SpeechListenOptions(
          localeId: _locale,
          listenFor: const Duration(minutes: 5),
          // Short, so a pause ends a phrase: that's how "am I audible?" gets noticed.
          pauseFor: Duration(seconds: _continuous ? 4 : 2),
          autoPunctuation: true,
          partialResults: true,
          cancelOnError: false,
          listenMode: ListenMode.dictation,
        ),
      );
      _failures = 0;
    } catch (e) {
      // A restart that comes too soon can be refused: try again, and only give up
      // if it keeps failing.
      if (++_failures <= 5) {
        _queueRestart(const Duration(milliseconds: 700));
        return;
      }
      error = 'The microphone stopped: $e';
      listening = false;
      _watchdog?.cancel();
      notifyListeners();
    }
  }

  /// Stops listening and returns everything heard.
  Future<String> stop() async {
    if (!listening) return text;
    listening = false;
    _watchdog?.cancel();
    level = 0;
    try {
      await _stt.stop();
    } catch (_) {}
    // A final result can land just after stop().
    await Future<void>.delayed(const Duration(milliseconds: 350));
    _commitCurrent();
    notifyListeners();
    return text;
  }

  void reset() {
    _committed = '';
    _current = '';
    notifyListeners();
  }

  void _commitCurrent() {
    if (_current.isEmpty) return;
    _committed = [_committed, _current].where((s) => s.isNotEmpty).join(' ');
    _current = '';
  }

  void _onResult(int id, SpeechRecognitionResult r) {
    if (id != _session) return; // a late result from an earlier session
    _current = r.recognizedWords;
    notifyListeners();
  }

  void _onStatus(String status) {
    if ((status == 'done' || status == 'notListening') && listening) {
      if (!_continuous) {
        // One-off dictation: a pause means they're done.
        listening = false;
        level = 0;
        _commitCurrent();
        notifyListeners();
        return;
      }
      // The recogniser gave up after a pause; keep going.
      _queueRestart();
    }
  }

  void _onError(SpeechRecognitionError e) {
    final msg = e.errorMsg.toLowerCase();
    if (msg.contains('permission') || msg.contains('not-allowed') || msg.contains('not_allowed')) {
      listening = false;
      error = 'Microphone permission was denied. Allow it in settings, or switch "You" to Text.';
      notifyListeners();
    }
    // Timeouts and "no speech" are normal during pauses. Restart in case no status
    // change follows the error.
    if (listening && _continuous) _queueRestart(const Duration(milliseconds: 500));
  }

  void _onLevel(double raw) {
    // Platforms report different ranges (dB on Android, 0..1-ish elsewhere).
    level = raw > 1.5 || raw < 0 ? ((raw + 2) / 12).clamp(0.0, 1.0) : raw.clamp(0.0, 1.0);
    notifyListeners();
  }

  Future<String> _resolve(String wanted) async {
    try {
      final locales = await _stt.locales();
      String norm(String s) => s.replaceAll('-', '_').toLowerCase();
      final exact = locales.where((l) => norm(l.localeId) == norm(wanted));
      if (exact.isNotEmpty) return exact.first.localeId;
      final lang = norm(wanted).split('_').first;
      final same = locales.where((l) => norm(l.localeId).startsWith('${lang}_'));
      if (same.isNotEmpty) return same.first.localeId;
    } catch (_) {}
    return wanted;
  }

  @override
  void dispose() {
    listening = false;
    _watchdog?.cancel();
    unawaited(_stt.cancel().catchError((_) {}));
    super.dispose();
  }
}
