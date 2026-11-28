import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/app_state.dart';
import '../state/class_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/sheets.dart';
import 'green_room.dart';

class ReportScreen extends StatelessWidget {
  const ReportScreen({super.key, required this.result, required this.setup});
  final ClassResult result;
  final ClassSetup setup;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final total = r.doubts.length;
    final open = r.doubts.where((d) => d.status.isOpen).length;
    final mastery = total == 0 ? 0 : (r.cleared * 100 / total).round();
    final headline = total == 0
        ? 'The session ended before anyone asked anything.'
        : r.passed
            ? 'Every hand went down.'
            : open > 0
                ? 'You left $open doubt${open == 1 ? '' : 's'} open.'
                : "Some answers didn't land.";

    return Scaffold(
      backgroundColor: C.canvas,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, isWide(context) ? 24 : 4, 16, 24),
          children: [
           MaxWidth(
            width: 880,
            child: Column(
             crossAxisAlignment: CrossAxisAlignment.stretch,
             children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Home',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                ),
                const SizedBox(width: 4),
                Expanded(child: Text('Session summary', style: sans(size: 20, weight: FontWeight.w600))),
                CreditPill(text: '${fmtCredits(r.credits)} cr used', color: C.amberLight),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Icon(r.passed ? Icons.check_circle_outline : Icons.timelapse,
                    size: 20, color: r.passed ? C.emeraldLight : C.amberLight),
                const SizedBox(width: 8),
                Text(r.passed ? 'Session passed' : 'Not yet — practise it again',
                    style: sans(size: 15, weight: FontWeight.w500, color: r.passed ? C.emeraldLight : C.amberLight)),
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              header: true,
              child: Text(headline, style: sans(size: 32, weight: FontWeight.w700, height: 1.15)),
            ),
            if (total > 0)
              Text(
                '${r.cleared} of $total doubts cleared',
                style: sans(size: 32, weight: FontWeight.w700, height: 1.15, color: r.passed ? C.emeraldLight : C.amberLight),
              ),
            if (r.note.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(r.note, style: sans(size: 16, color: C.subtle, height: 1.45)),
            ],
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: C.surface1,
                borderRadius: BorderRadius.circular(R.xl),
                border: Border.all(color: C.border),
              ),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    _Stat(label: 'MASTERY', child: Text('$mastery%', style: mono(size: 24, weight: FontWeight.w600, color: C.emeraldLight))),
                    const VerticalDivider(color: C.border, width: 1),
                    _Stat(label: 'DURATION', child: Text(clock(r.seconds), style: mono(size: 24, weight: FontWeight.w600))),
                    const VerticalDivider(color: C.border, width: 1),
                    _Stat(label: 'SPENT', child: Text('${fmtCredits(r.credits)} cr', style: mono(size: 22, weight: FontWeight.w600, color: C.amberLight))),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 28),
            Row(
              children: [
                Expanded(child: Text('DOUBT BREAKDOWN', style: label(size: 14, color: C.text))),
                Text('${r.cleared} of $total cleared', style: mono(size: 13, color: C.subtle)),
              ],
            ),
            const Divider(color: C.border, height: 24),
            for (final d in r.doubts) _DoubtRow(doubt: d, result: r),
            if (r.focus.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: C.surface1,
                  borderRadius: BorderRadius.circular(R.xl),
                  border: Border.all(color: C.border),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lightbulb_outline, color: C.amber),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Next time focus on', style: sans(size: 16, weight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(r.focus, style: sans(size: 15, color: C.subtle, height: 1.45)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                const Icon(Icons.receipt_long_outlined, size: 20, color: C.subtle),
                const SizedBox(width: 10),
                Expanded(child: Text('Credits remaining', style: sans(size: 15, color: C.subtle))),
                Text('${fmtCredits(r.creditsLeft)} cr', style: mono(size: 15)),
              ],
            ),
            const SizedBox(height: 24),
            PillButton(
              label: 'Practise again',
              icon: Icons.replay,
              color: Colors.white,
              foreground: C.canvas,
              onPressed: () {
                final app = context.read<AppState>();
                Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
                  builder: (_) => GreenRoom(
                    setup: ClassSetup(
                      topic: setup.topic,
                      concepts: setup.concepts,
                      level: setup.level,
                      language: setup.language,
                      cohort: setup.cohort,
                      students: setup.cohort.pick(app.roster),
                    ),
                  ),
                ));
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: PillButton(
                    label: 'Transcript',
                    icon: Icons.subject,
                    filled: false,
                    onPressed: () => showTranscriptSheet(
                      context,
                      lines: r.transcript,
                      students: r.students,
                      startedAt: r.transcript.isEmpty ? DateTime.now() : r.transcript.first.at,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: PillButton(
                    label: 'Done',
                    icon: Icons.home_outlined,
                    filled: false,
                    onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                  ),
                ),
              ],
            ),
             ],
            ),
           ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          children: [
            Text(label, style: sans(size: 12, weight: FontWeight.w500, color: C.subtle, spacing: 1)),
            const SizedBox(height: 6),
            child,
          ],
        ),
      );
}

class _DoubtRow extends StatelessWidget {
  const _DoubtRow({required this.doubt, required this.result});
  final Doubt doubt;
  final ClassResult result;

  @override
  Widget build(BuildContext context) {
    final s = result.student(doubt.studentId);
    final (text, color, icon) = switch (doubt.status) {
      DoubtStatus.cleared => ('Cleared', C.emeraldLight, Icons.check),
      DoubtStatus.clearedByOther => ('Cleared indirectly', C.emeraldLight, Icons.auto_awesome),
      DoubtStatus.skipped => ('Skipped', C.rose, Icons.schedule),
      DoubtStatus.didntLand => ("Didn't land", C.coral, Icons.close),
      DoubtStatus.toLearn => ('To learn', C.sky, Icons.menu_book_outlined),
      DoubtStatus.open || DoubtStatus.active => ('Never reached', C.subtle, Icons.more_horiz),
    };
    final detail = switch (doubt.status) {
      DoubtStatus.clearedByOther =>
        'Cleared by your answer to ${result.student(doubt.clearedByStudent).name}\'s question.',
      DoubtStatus.cleared when doubt.depth > 0 => 'Cleared on try ${doubt.depth + 1}.',
      _ => doubt.gap,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Portrait(student: s, size: 44),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(s.name, style: sans(size: 16, weight: FontWeight.w600))),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 14, color: color),
                          const SizedBox(width: 4),
                          Text(text, style: sans(size: 13, weight: FontWeight.w500, color: color)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('“${doubt.original}”', style: sans(size: 15, height: 1.4)),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(detail, style: sans(size: 14, color: C.subtle, height: 1.4)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
