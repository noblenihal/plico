import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../cast.dart';
import '../models.dart';
import '../screens/live_call_screen.dart';
import '../state/app_state.dart';
import '../state/session.dart';
import '../theme.dart';
import 'common.dart';

/// "Scheduled for you": checks a manager, placement officer or fleet owner set.
/// Free practice stays below; this is what someone else is waiting on.
class ScheduledSection extends StatefulWidget {
  const ScheduledSection({super.key});

  @override
  State<ScheduledSection> createState() => _ScheduledSectionState();
}

class _ScheduledSectionState extends State<ScheduledSection> {
  List<Map<String, Object?>> _items = const [];
  String _centre = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<AppState>().api.assignments();
      if (mounted) {
        setState(() {
          _items = r.items;
          _centre = r.centre;
        });
      }
    } catch (_) {
      // No assignments, or not part of a centre: the section stays hidden.
    }
  }

  static Lang _lang(Object? code) => Lang.values.firstWhere((l) => l.api == code, orElse: () => Lang.hinglish);

  void _start(Map<String, Object?> a) {
    final app = context.read<AppState>();
    final complaint = (a['customerComplaint'] as String?)?.trim();
    final topic = a['role'] as String? ?? '';
    final language = _lang(a['language']);
    final id = a['id'] as String;
    final title = a['title'] as String?;
    startLiveInterview(
      context,
      app,
      complaint != null && complaint.isNotEmpty ? ClassSetup.customerCall(
        topic: topic, customerComplaint: complaint, level: app.level, language: language,
        assignmentId: id, assignmentTitle: title,
      ) : ClassSetup(
        topic: topic,
        concepts: const [],
        level: app.level,
        language: language,
        cohort: app.cohort,
        students: app.classroom.isEmpty ? defaultCast : app.classroom,
        prep: app.prep,
        round: Round.general,
        assignmentId: id,
        assignmentTitle: title,
      ),
    ).then((_) async {
      // The server saves the result after it stores the recording, which can finish after the
      // learner is back here: look again a little later so the outcome shows without a reload.
      for (final wait in const [Duration.zero, Duration(seconds: 4), Duration(seconds: 10)]) {
        await Future<void>.delayed(wait);
        if (!mounted) return;
        await _load();
      }
    });
  }

  String _due(Object? iso) {
    if (iso is! String) return '';
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return 'Due ${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Assigned practice', style: sans(size: 18, weight: FontWeight.w700)),
          if (_centre.isNotEmpty) Text(_centre, style: sans(size: 13, color: C.subtle)),
        ]),
        const SizedBox(height: 8),
        for (final a in _items) _Card(a: a, due: _due(a['dueAt']), onStart: () => _start(a)),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.a, required this.due, required this.onStart});
  final Map<String, Object?> a;
  final String due;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final done = a['status'] == 'done';
    final score = (a['score'] as num?)?.toInt();
    final bar = (a['passScore'] as num?)?.toInt();
    final passed = a['passed'] as bool? ?? (score != null && bar != null && score >= bar);
    final customer = (a['customerComplaint'] as String?)?.trim().isNotEmpty == true;
    final purpose = (a['purpose'] as String? ?? '').trim();
    final questions = (a['questions'] as List?)?.length ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: done ? C.border : C.amber.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(a['title'] as String? ?? '', style: sans(size: 16, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text([
            'Assigned by ${a['setBy'] ?? 'your manager'}',
            customer ? 'Customer call · You are the support agent' : 'Interview · ${a['role'] ?? ''}',
            if (due.isNotEmpty && !done) due,
            if (!customer && questions > 0) '$questions set question${questions == 1 ? '' : 's'}',
            if (customer) 'Pass: the customer confirms the next step'
            else if (bar != null) 'Pass score $bar/100',
          ].join('  ·  '), style: sans(size: 13, color: C.subtle)),
          if (purpose.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(purpose, style: sans(size: 13.5, height: 1.35)),
          ],
          if (done) ...[
            const SizedBox(height: 8),
            Text(
                customer
                    ? passed
                        ? score == 100 ? 'Passed · the customer accepted your next step' : 'Passed'
                        // The score alone can't tell a hang-up from an older early end: say what's true of both.
                        : 'Not passed yet · the customer didn\'t accept a next step'
                    : '${passed ? 'Passed' : 'Not passed yet'}${score == null ? '' : ' · $score/100'}',
                style: sans(size: 14, weight: FontWeight.w600, color: passed ? C.emeraldLight : C.amberLight)),
          ],
          if (!done || !passed) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: 170,
              child: PillButton(
                label: done ? customer ? 'Retry call' : 'Retry interview' : customer ? 'Start call' : 'Start interview',
                icon: Icons.mic_none,
                height: 44,
                onPressed: onStart,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
