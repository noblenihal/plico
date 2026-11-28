import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android's own Google voice input (the "Speak now" popup), for short dictation such as
/// a topic. It stops by itself when the person finishes speaking.
class GoogleVoice {
  static const _channel = MethodChannel('classclass/voice');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// What was said, '' if they cancelled, or null if Google voice input isn't available.
  static Future<String?> recognize({required String locale, String? prompt}) async {
    if (!supported) return null;
    try {
      final text = await _channel.invokeMethod<String>('recognize', {
        'locale': locale.replaceAll('_', '-'),
        'prompt': ?prompt,
      });
      return text ?? '';
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
