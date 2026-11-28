import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// One recording, ready to be turned into text.
typedef Take = ({Uint8List bytes, String mime, Duration length});

/// The teacher's mic in class. It records audio like a voice note, the way ChatGPT
/// does: plain recording has no time limit and never stops on a pause. Nothing is
/// recognised on the device; a recording is transcribed when it's sent.
class Recorder extends ChangeNotifier {
  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _amp;
  String _mime = 'audio/mp4';

  bool recording = false;

  /// 0..1, for the waveform and voice ring.
  double level = 0;
  String? error;
  DateTime? startedAt;

  /// When the voice was last loud enough to count as speech.
  DateTime? lastVoice;

  /// Something was said since this recording started.
  bool get heardVoice => lastVoice != null;

  Duration get elapsed => startedAt == null ? Duration.zero : DateTime.now().difference(startedAt!);

  Future<bool> start() async {
    if (recording) return true;
    final rec = _rec ??= AudioRecorder();
    try {
      if (!await rec.hasPermission()) {
        error = 'Microphone permission was denied. Allow it in settings, or type instead.';
        notifyListeners();
        return false;
      }
      var path = '';
      var encoder = AudioEncoder.aacLc;
      _mime = 'audio/mp4';
      if (kIsWeb) {
        // Chrome and Firefox record Opus in WebM; Safari only AAC in MP4.
        if (await rec.isEncoderSupported(AudioEncoder.opus)) {
          encoder = AudioEncoder.opus;
          _mime = 'audio/webm';
        }
      } else {
        final dir = await getTemporaryDirectory();
        path = '${dir.path}/cc_take_${DateTime.now().millisecondsSinceEpoch}.m4a';
      }
      await rec.start(
        RecordConfig(
          encoder: encoder,
          bitRate: 48000,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
        ),
        path: path,
      );
      recording = true;
      error = null;
      level = 0;
      lastVoice = null;
      startedAt = DateTime.now();
      _amp = rec.onAmplitudeChanged(const Duration(milliseconds: 80)).listen((a) {
        // dBFS: a quiet room sits around -50, a clear voice around -25 to -10.
        level = ((a.current + 50) / 42).clamp(0.0, 1.0);
        if (level > 0.3) lastVoice = DateTime.now();
        notifyListeners();
      });
      notifyListeners();
      return true;
    } catch (e) {
      recording = false;
      error = "The microphone didn't start. Try again, or type instead.";
      notifyListeners();
      return false;
    }
  }

  /// Stops and hands back the recording, or null when there was nothing to keep.
  Future<Take?> stop() async {
    if (!recording) return null;
    final length = elapsed;
    _reset();
    try {
      final out = await _rec?.stop();
      if (out == null || out.isEmpty) return null;
      final Uint8List bytes;
      if (kIsWeb) {
        bytes = (await http.get(Uri.parse(out))).bodyBytes; // a blob: URL
      } else {
        final file = File(out);
        bytes = await file.readAsBytes();
        unawaited(file.delete().then((_) {}, onError: (_) {}));
      }
      if (bytes.isEmpty || length < const Duration(milliseconds: 600)) return null;
      return (bytes: bytes, mime: _mime, length: length);
    } catch (_) {
      error = "Couldn't save the recording. Try again.";
      notifyListeners();
      return null;
    }
  }

  /// Throws the recording away.
  Future<void> cancel() async {
    if (!recording) return;
    _reset();
    try {
      await _rec?.cancel();
    } catch (_) {}
  }

  void _reset() {
    recording = false;
    level = 0;
    startedAt = null;
    unawaited(_amp?.cancel());
    _amp = null;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_amp?.cancel());
    unawaited(_rec?.dispose());
    super.dispose();
  }
}
