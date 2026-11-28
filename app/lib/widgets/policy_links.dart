import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';

/// Terms · Privacy · Refunds · Contact, and who runs Plico. (The shipping
/// page exists for the payment provider, linked from the policy pages.)
/// The pages are plain HTML on the website, opened in the browser.
class PolicyLinks extends StatelessWidget {
  const PolicyLinks({super.key, required this.site});

  /// e.g. https://plico.live
  final String site;

  static const _pages = [
    ('Terms', 'terms.html'),
    ('Privacy', 'privacy.html'),
    ('Refunds', 'refunds.html'),
    ('Contact', 'contact.html'),
  ];

  @override
  Widget build(BuildContext context) {
    final base = (site.isEmpty ? 'https://plico.live' : site).replaceAll(RegExp(r'/+$'), '');
    final style = sans(size: 12.5, color: C.subtle);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (i, (label, page)) in _pages.indexed) ...[
              if (i > 0) Text(' · ', style: sans(size: 12.5, color: C.muted)),
              Semantics(
                link: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () => launchUrl(Uri.parse('$base/$page'), webOnlyWindowName: '_blank'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                    child: Text(label, style: style),
                  ),
                ),
              ),
            ],
          ],
        ),
        Text('Plico by Noble LLM Studio', style: sans(size: 11.5, color: C.muted)),
      ],
    );
  }
}
