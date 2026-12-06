/// Live interviews need the browser's audio engine; elsewhere they're unavailable.
class LiveAudio {
  static bool get supported => false;
  static Future<String> prime() async => 'unsupported';
  static Future<String> retryMic() async => 'unsupported';
  static void connect(String url, String hello, void Function(String) onEvent) {}
  static void send(String json) {}
  static void mute(bool on) {}
  static void end() {}
  static void stop() {}
}
