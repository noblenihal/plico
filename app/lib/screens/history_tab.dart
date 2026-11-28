import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'teach_tab.dart';

class HistoryTab extends StatelessWidget {
  const HistoryTab({super.key, required this.onTeachAgain});
  final ValueChanged<String> onTeachAgain;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final h = app.history;
    final passed = h.where((r) => r.passed).length;
    final credits = h.fold<double>(0, (n, r) => n + r.credits);
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: isWide(context) ? (MediaQuery.sizeOf(context).width - 900).clamp(80, 4000) / 2 : 16,
          vertical: isWide(context) ? 28 : 16,
        ),
        children: [
          Text('History', style: sans(size: isWide(context) ? 30 : 24, weight: FontWeight.w600)),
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
                _Stat('CLASSES', '${h.length}'),
                _Stat('ALL HANDS DOWN', '$passed'),
                _Stat('CREDITS USED', fmtCredits(credits)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (h.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Text(
                'No classes yet.',
                textAlign: TextAlign.center,
                style: sans(color: C.subtle),
              ),
            )
          else
            SessionList(records: h, onTeachAgain: onTeachAgain),
        ],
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
            Text(label, style: sans(size: 11, weight: FontWeight.w600, color: C.subtle, spacing: 1)),
            const SizedBox(height: 6),
            Text(value, style: mono(size: 22, weight: FontWeight.w600)),
          ],
        ),
      );
}
