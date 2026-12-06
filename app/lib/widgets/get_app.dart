import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';

/// On the website only: the Android app download, or, on an iPhone, how to keep
/// the site on the home screen (iPhones can't install apps from a link).
/// Turn on once a Plico APK is served at /android.
const _androidApp = false;

class GetTheApp extends StatelessWidget {
  const GetTheApp({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(R.md)),
        child: Row(
          children: [
            const Icon(Icons.ios_share, size: 18, color: C.subtle),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'On iPhone, use Plico right here. Tap Share, then “Add to Home Screen” for an app icon.',
                style: sans(size: 13, color: C.subtle, height: 1.35),
              ),
            ),
          ],
        ),
      );
    }
    // Plico has no Android app yet: the website is the app.
    if (!_androidApp) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () => launchUrl(Uri.base.resolve('/android'), webOnlyWindowName: '_self'),
      style: OutlinedButton.styleFrom(
        foregroundColor: C.text,
        side: const BorderSide(color: C.borderStrong),
        minimumSize: const Size.fromHeight(46),
        shape: const StadiumBorder(),
      ),
      icon: const Icon(Icons.android, color: C.emeraldLight),
      label: Text('Download the Android app', style: sans(size: 14.5, weight: FontWeight.w600)),
    );
  }
}
