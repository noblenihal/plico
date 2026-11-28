import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/sheets.dart';
import 'history_tab.dart';
import 'sign_in_screen.dart';
import 'students_tab.dart';
import 'teach_tab.dart';

/// Signed out: the sign-in screen. Signed in: Teach, Students, History —
/// a bottom bar on phones, a side rail on wide screens.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  final _teach = GlobalKey<TeachTabState>();

  void _teachAgain(String topic) {
    setState(() => _tab = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _teach.currentState?.prefill(topic));
  }

  /// The "we save your classes" note was closed this session.
  bool _noteClosed = false;

  void _closeNote(AppState app) {
    app.markClassLogNoticeSeen();
    setState(() => _noteClosed = true);
  }

  static const _destinations = [
    (Icons.record_voice_over_outlined, Icons.record_voice_over, 'Practise'),
    (Icons.groups_outlined, Icons.groups, 'Audience'),
    (Icons.history, Icons.history, 'History'),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (!app.loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: C.amber)));
    }
    if (!app.signedIn) return const SignInScreen();
    final page = _page(context, app);
    if (_noteClosed || app.classLogNoticeSeen) return page;

    // A small note in the corner, once per device: it never blocks the screen.
    final wide = isWide(context);
    final privacy = '${app.publicUrl.isEmpty ? 'https://plico.live' : app.publicUrl}/privacy.html';
    return Stack(
      children: [
        page,
        Positioned(
          right: wide ? 24 : 12,
          left: wide ? null : 12,
          bottom: wide ? 24 : 92 + MediaQuery.paddingOf(context).bottom,
          child: SizedBox(
            width: wide ? 340 : null,
            child: _SavedClassesNote(
              onPrivacy: () => launchUrl(Uri.parse(privacy)),
              onClose: () => _closeNote(app),
            ),
          ),
        ),
      ],
    );
  }

  Widget _page(BuildContext context, AppState app) {

    final body = IndexedStack(
      index: _tab,
      children: [
        TeachTab(key: _teach, onViewAll: () => setState(() => _tab = 2)),
        const StudentsTab(),
        HistoryTab(onTeachAgain: _teachAgain),
      ],
    );

    if (isWide(context)) {
      return Scaffold(
        backgroundColor: C.background,
        body: Row(
          children: [
            NavigationRail(
              backgroundColor: C.canvas,
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              labelType: NavigationRailLabelType.all,
              indicatorColor: C.surface2,
              selectedIconTheme: const IconThemeData(color: C.amber),
              unselectedIconTheme: const IconThemeData(color: C.subtle),
              selectedLabelTextStyle: sans(size: 13, weight: FontWeight.w600, color: C.amber),
              unselectedLabelTextStyle: sans(size: 13, color: C.subtle),
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: const BrandMark(size: 40),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CreditPill(
                          text: fmtCredits(app.credits),
                          color: app.lowBalance ? C.coral : C.emeraldLight,
                          onTap: () => showAccountSheet(context),
                        ),
                        const SizedBox(height: 12),
                        Tooltip(
                          message: 'Account',
                          child: GestureDetector(
                            onTap: () => showAccountSheet(context),
                            child: YouAvatar(size: 40, picture: app.user?.picture ?? ''),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
              ],
            ),
            const VerticalDivider(width: 1, color: C.border),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: C.canvas,
          indicatorColor: C.surface2,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (s) => sans(size: 13, weight: FontWeight.w500, color: s.contains(WidgetState.selected) ? C.amber : C.subtle),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (s) => IconThemeData(color: s.contains(WidgetState.selected) ? C.amber : C.subtle),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [
            for (final d in _destinations)
              NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
          ],
        ),
      ),
    );
  }
}

/// "Your classes are saved": a quiet corner note, not a dialog.
class _SavedClassesNote extends StatelessWidget {
  const _SavedClassesNote({required this.onPrivacy, required this.onClose});
  final VoidCallback onPrivacy;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Material(
        color: C.surface2,
        elevation: 6,
        shadowColor: Colors.black54,
        borderRadius: BorderRadius.circular(R.md),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: C.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.shield_outlined, size: 16, color: C.subtle),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'We save your sessions as text to improve Plico. Voice recordings aren\'t kept.',
                      style: sans(size: 12.5, color: C.subtle, height: 1.4),
                    ),
                    const SizedBox(height: 2),
                    GestureDetector(
                      onTap: onPrivacy,
                      child: Text('Privacy policy', style: sans(size: 12.5, weight: FontWeight.w600, color: C.amberLight)),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onClose,
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 16, color: C.subtle),
              ),
            ],
          ),
        ),
      );
}
