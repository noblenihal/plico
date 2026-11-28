import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models.dart';

/// google_sign_in 7: initialise once, then either [authenticate] (Android,
/// iOS) or listen to [webSignIns] (the web, where Google renders the button).
///
/// Client IDs come from the server's /api/config, so they can be filled in
/// without rebuilding the app. iOS also needs its reversed client ID as a URL
/// scheme in ios/Runner/Info.plist.
abstract final class GoogleAuth {
  static bool _ready = false;

  static Future<bool> init(AuthConfig cfg) async {
    if (!cfg.google) return false;
    if (_ready) return true;
    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final clientId = kIsWeb ? cfg.webClientId : (isIos ? cfg.iosClientId : '');
    if (kIsWeb && clientId.isEmpty) return false;
    await GoogleSignIn.instance.initialize(
      clientId: clientId.isEmpty ? null : clientId,
      // Android needs the web client ID to issue an ID token for our server.
      serverClientId: kIsWeb || cfg.webClientId.isEmpty ? null : cfg.webClientId,
    );
    _ready = true;
    return true;
  }

  static bool get canAuthenticate => _ready && GoogleSignIn.instance.supportsAuthenticate();

  /// The native account picker. Returns a Google ID token for the server.
  static Future<String> authenticate() async {
    final account = await GoogleSignIn.instance.authenticate();
    final token = account.authentication.idToken;
    if (token == null || token.isEmpty) throw StateError('Google did not return an ID token.');
    return token;
  }

  /// ID tokens from the web sign-in button.
  static Stream<String> get webSignIns => GoogleSignIn.instance.authenticationEvents
      .where((e) => e is GoogleSignInAuthenticationEventSignIn)
      .map((e) => (e as GoogleSignInAuthenticationEventSignIn).user.authentication.idToken ?? '')
      .where((t) => t.isNotEmpty);

  static Future<void> signOut() async {
    if (_ready) await GoogleSignIn.instance.signOut();
  }
}
