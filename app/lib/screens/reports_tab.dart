import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/interview_list.dart';
import 'teach_tab.dart';

/// Every live interview and its report. Reports are written in the background,
/// so the candidate can leave the report screen and find it here when it's ready.
class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key, required this.onTeachAgain});
  final ValueChanged<String> onTeachAgain;

  @override
  State<ReportsTab> createState() => ReportsTabState();
}

class ReportsTabState extends State<ReportsTab> {
  // Reports being written are watched by AppState, which refreshes this list when each is done.

  /// Called when the tab is opened.
  void refresh() => unawaited(context.read<AppState>().loadInterviews());

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final items = app.interviews;
    final ids = items.map((item) => item['id']).toSet();
    final earlier = app.history.where((record) => !ids.contains(record.id)).toList();
    final ready = items.where((x) => x['report'] == 'ready').toList();
    final scores = ready.map((x) => x['score']).whereType<num>().toList();
    final avg = scores.isEmpty ? null : (scores.reduce((a, b) => a + b) / scores.length).round();
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: C.amber,
        onRefresh: app.loadInterviews,
        child: ListView(
          padding: EdgeInsets.symmetric(
            horizontal: isWide(context) ? (MediaQuery.sizeOf(context).width - 900).clamp(80, 4000) / 2 : 16,
            vertical: isWide(context) ? 28 : 16,
          ),
          children: [
            Text('Reports', style: sans(size: isWide(context) ? 30 : 24, weight: FontWeight.w600)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: C.surface1,
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: C.border),
              ),
              child: Row(
                children: [
                  _Stat('Sessions', '${items.length}'),
                  _Stat('Reports', '${ready.length}'),
                  _Stat('Average score', avg == null ? '–' : '$avg'),
                ],
              ),
            ),
            const SizedBox(height: 20),
            if (items.isEmpty && earlier.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Text(
                  'Your feedback will appear here after your first practice session.',
                  textAlign: TextAlign.center,
                  style: sans(color: C.subtle),
                ),
              )
            else if (items.isNotEmpty)
              InterviewList(items: items),
            if (earlier.isNotEmpty) ...[
              const SizedBox(height: 28),
              Text('On this device', style: sans(size: 16, weight: FontWeight.w600)),
              const SizedBox(height: 10),
              SessionList(records: earlier, onTeachAgain: widget.onTeachAgain),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          children: [
            Text(label, style: sans(size: 12.5, color: C.subtle)),
            const SizedBox(height: 6),
            Text(value, style: mono(size: 22, weight: FontWeight.w600)),
          ],
        ),
      );
}
