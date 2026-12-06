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
    startLiveInterview(
      context,
      app,
      ClassSetup(
        topic: a['role'] as String? ?? '',
        concepts: const [],
        level: app.level,
        language: _lang(a['language']),
        cohort: app.cohort,
        students: app.classroom.isEmpty ? defaultCast : app.classroom,
        prep: app.prep,
        round: Round.general,
        assignmentId: a['id'] as String?,
        assignmentTitle: a['title'] as String?,
      ),
    ).then((_) => _load());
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
        Row(children: [
          Text('Scheduled for you', style: sans(size: 18, weight: FontWeight.w700)),
          const SizedBox(width: 8),
          if (_centre.isNotEmpty) Flexible(child: Text(_centre, overflow: TextOverflow.ellipsis, style: sans(size: 13, color: C.subtle))),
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
    final passed = a['passed'] == true;
    final score = (a['score'] as num?)?.toInt();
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
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a['title'] as String? ?? '', style: sans(size: 16, weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  [
                    'Set by ${a['setBy'] ?? 'your manager'}',
                    a['role'] as String? ?? '',
                    if (due.isNotEmpty && !done) due,
                    if (questions > 0) '$questions set question${questions == 1 ? '' : 's'}',
                  ].where((x) => x.isNotEmpty).join('  ·  '),
                  style: sans(size: 13, color: C.subtle),
                ),
                if (purpose.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(purpose, maxLines: 2, overflow: TextOverflow.ellipsis, style: sans(size: 13.5, height: 1.35)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (done)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (passed ? C.emerald : C.coral).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${passed ? 'Passed' : 'Not yet'}${score != null ? ' · $score' : ''}',
                style: sans(size: 13, weight: FontWeight.w600, color: passed ? C.emerald : C.coral),
              ),
            )
          else
            SizedBox(width: 110, child: PillButton(label: 'Start', icon: Icons.mic_none, height: 44, onPressed: onStart)),
        ],
      ),
    );
  }
}
