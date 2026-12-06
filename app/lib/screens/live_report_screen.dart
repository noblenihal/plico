import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api.dart';
import '../state/app_state.dart';
import '../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'live_call_screen.dart';

/// The interview report, judged from the recording: how it went overall, each
/// question (what happened, what was missing, a stronger answer, how to tackle it),
/// the situations that came up, how the candidate came across, and what to practise.
class LiveReportScreen extends StatefulWidget {
  const LiveReportScreen({super.key, required this.interviewId, required this.setup});
  final String interviewId;
  final ClassSetup setup;

  @override
  State<LiveReportScreen> createState() => _LiveReportScreenState();
}

class _LiveReportScreenState extends State<LiveReportScreen> {
  Map<String, Object?>? _r;
  String? _error;
  bool _opening = false;
  bool _full = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Starts the report in the background, then checks every few seconds until it's ready.
  Future<void> _load() async {
    setState(() => _error = null);
    final app = context.read<AppState>();
    try {
      final r = await app.api.startLiveReport(widget.interviewId);
      if (!mounted) return;
      if (r.report != null) {
        setState(() => _r = r.report);
        return;
      }
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 4), (_) => _check());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _check() async {
    final app = context.read<AppState>();
    try {
      final r = await app.api.liveReportStatus(widget.interviewId);
      if (!mounted) return;
      if (r.status == 'ready' && r.report != null) {
        _poll?.cancel();
        app.setBalance(app.api.lastBalance);
        setState(() => _r = r.report);
      } else if (r.status == 'failed') {
        _poll?.cancel();
        setState(() => _error = "Couldn't write the report this time.");
      }
    } on ApiException {
      // A blip: the next check tries again.
    }
  }

  Future<void> _listen() async {
    setState(() => _opening = true);
    try {
      final links = await context.read<AppState>().api.recordingLinks(widget.interviewId);
      if (links.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(widget.setup.isCustomerCall ? 'No recording was saved for this call.' : 'No recording was saved for this interview.')));
        }
        return;
      }
      for (final l in links) {
        await launchUrl(Uri.parse(l), webOnlyWindowName: '_blank');
      }
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Map<String, Object?> _map(Object? o) => o is Map ? o.cast<String, Object?>() : const {};
  List<Map<String, Object?>> _maps(Object? o) => o is List ? [for (final x in o) _map(x)] : const [];
  List<String> _strings(Object? o) => o is List ? [for (final x in o) '$x'] : const [];
  String _s(Object? o) => o == null ? '' : '$o';

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      backgroundColor: C.canvas,
      appBar: AppBar(
        backgroundColor: C.canvas,
        title: Text(widget.setup.isCustomerCall ? 'Customer call report' : 'Interview report', style: sans(size: 18, weight: FontWeight.w600)),
      ),
      body: r == null
          ? Center(
              child: MaxWidth(
                width: 420,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_error == null) ...[
                        const CircularProgressIndicator(color: C.amber),
                        const SizedBox(height: 16),
                        Text('Writing your report. About a minute.',
                            textAlign: TextAlign.center, style: sans(size: 15, color: C.subtle, height: 1.4)),
                      ] else ...[
                        Text(_error!, textAlign: TextAlign.center, style: sans(size: 15, height: 1.4)),
                        const SizedBox(height: 14),
                        PillButton(label: 'Try again', color: C.amberLight, onPressed: _load),
                      ],
                    ],
                  ),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [MaxWidth(width: 820, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: _sections(r)))],
            ),
    );
  }

  List<Widget> _sections(Map<String, Object?> r) {
    final customer = widget.setup.isCustomerCall;
    final o = _map(r['overall']);
    final score = (o['score'] as num?)?.toInt() ?? 0;
    // Headings come in the report's own language (the language the candidate spoke).
    final hd = _map(r['headings']);
    String h(String key, String fallback) {
      final v = _s(hd[key]).trim();
      return v.isEmpty ? fallback : v;
    }

    final plan = _maps(r['practice_plan']);
    final d = _map(r['delivery']);
    final onePage = <Widget>[
      Text(widget.setup.title, style: sans(size: 18, weight: FontWeight.w600)),
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          Text('$score', style: sans(size: 44, weight: FontWeight.w700)),
          Padding(padding: const EdgeInsets.only(bottom: 8, left: 4), child: Text('/ 100', style: sans(size: 16, color: C.subtle))),
          const SizedBox(width: 14),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: _Chip(_s(o['verdict']), color: score >= 70 ? C.emerald : C.amber)),
        ],
      ),
      if (!customer) _TheoryPractical(theory: (o['theory_score'] as num?)?.toInt(), practical: (o['practical_score'] as num?)?.toInt()),
      const SizedBox(height: 8),
      Text(_s(o['summary']), style: sans(size: 16, height: 1.45)),
      const SizedBox(height: 10),
      Text(_s(o['likely_outcome']), style: sans(size: 14.5, color: C.subtle, height: 1.45)),
      const SizedBox(height: 14),
      Wrap(spacing: 10, runSpacing: 10, children: [
        SizedBox(
          width: 280,
          child: PillButton(
            label: _opening ? 'Opening…' : customer ? 'Listen to your practice call' : 'Listen to your interview',
            icon: Icons.headphones,
            color: C.amberLight,
            onPressed: _opening ? null : _listen,
          ),
        ),
        if (widget.setup.canReplay && widget.setup.assignmentId == null) SizedBox(
          width: 220,
          child: PillButton(
            label: 'Practise again',
            icon: Icons.replay,
            filled: false,
            onPressed: () => startLiveInterview(context, context.read<AppState>(), widget.setup, replace: true),
          ),
        ),
      ]),
      _Callout(title: h('biggest_pattern', 'The biggest pattern'), text: _s(o['biggest_observation'])),
      _Heading(h('strengths', 'Strengths')),
      for (final t in _strings(o['strengths'])) _Bullet(t, color: C.emerald),
      _Heading(h('weaknesses', 'Weaknesses')),
      for (final t in _strings(o['weaknesses'])) _Bullet(t, color: C.coral),
      _Heading(h('how_you_came_across', 'How you came across')),
      for (final key in const ['confidence', 'nervousness'])
        if (_s(d[key]).isNotEmpty) _Bullet(_s(d[key]), color: C.sky),
      _Heading(h('top_three', 'Top three to practise')),
      for (final (i, p) in plan.take(3).indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('${i + 1}. ${_s(p['topic'])}: ${_s(p['how_to_practise'])}', style: sans(size: 15, height: 1.45)),
        ),
      const SizedBox(height: 18),
      if (!_full)
        Center(
          child: SizedBox(
            width: 260,
            child: PillButton(
              label: h('full_report', 'Full report'),
              icon: Icons.expand_more,
              filled: false,
              onPressed: () => setState(() => _full = true),
            ),
          ),
        ),
    ];
    if (!_full) return onePage;
    return [
      ...onePage,

      // Skill areas
      _Heading(h('by_area', 'By area')),
      for (final a in _maps(r['skill_areas'])) _AreaRow(name: _s(a['area']), score: (a['score'] as num?)?.toInt() ?? 0, comment: _s(a['comment'])),

      // How they came across
      _Heading(h('how_you_came_across', 'How you came across')),
      for (final (label, key) in const [
        ('Confidence', 'confidence'),
        ('Tone', 'tone'),
        ('Pace and clarity', 'pace_and_clarity'),
        ('Fillers and hesitation', 'fillers_and_hesitation'),
        ('Nervousness', 'nervousness'),
        ('Listening and pressure', 'listening_and_pressure'),
      ])
        if (_s(_map(r['delivery'])[key]).isNotEmpty) _Pair(label, _s(_map(r['delivery'])[key])),

      // Question by question
      _Heading(h('question_by_question', customer ? 'Call exchanges' : 'Question by question')),
      for (final (i, e) in _maps(r['exchanges']).indexed) _Exchange(n: i + 1, e: e, h: h, customer: customer),

      // Situations
      if (_maps(r['situations']).isNotEmpty) ...[
        _Heading(h('situations', 'Situations, and how to handle them')),
        for (final s in _maps(r['situations']))
          _Card(children: [
            Text(_s(s['moment']), style: sans(size: 15.5, weight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(_s(s['what_happened']), style: sans(size: 14.5, color: C.subtle, height: 1.45)),
            const SizedBox(height: 8),
            _Pair(h('next_time', 'Next time'), _s(s['how_to_tackle'])),
          ]),
      ],

      // Practice plan
      _Heading(h('what_to_practise', 'What to practise')),
      for (final p in plan)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Chip(_s(p['priority']), color: _s(p['priority']) == 'P0' ? C.coral : C.sky),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_s(p['topic']), style: sans(size: 15, weight: FontWeight.w600)),
                    Text(_s(p['how_to_practise']), style: sans(size: 14, color: C.subtle, height: 1.4)),
                  ],
                ),
              ),
            ],
          ),
        ),
    ];
  }
}

class _Exchange extends StatelessWidget {
  const _Exchange({required this.n, required this.e, required this.h, required this.customer});
  final bool customer;
  final int n;
  final Map<String, Object?> e;
  final String Function(String key, String fallback) h;

  String _s(Object? o) => o == null ? '' : '$o';

  @override
  Widget build(BuildContext context) {
    final tag = _s(e['label']);
    final good = tag == 'Genuine strength' || tag == 'Good';
    final steps = e['how_to_tackle'] is List ? [for (final x in e['how_to_tackle'] as List) '$x'] : const <String>[];
    return _Card(children: [
      Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          initiallyExpanded: n <= 2,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                _Chip(tag, color: good ? C.emerald : tag == 'Average' || tag == 'Partly there' ? C.amber : C.coral),
                Text('${e['score'] ?? '-'}/10', style: mono(size: 13, color: C.subtle)),
                Text([_s(e['asked_by']), _s(e['at'])].where((x) => x.isNotEmpty).join('  '), style: sans(size: 12.5, color: C.subtle)),
              ]),
              const SizedBox(height: 8),
              Text('$n. ${_s(e['question'])}', style: sans(size: 15.5, weight: FontWeight.w600, height: 1.35)),
            ],
          ),
          children: [
            const SizedBox(height: 6),
            _Pair(h('what_they_were_testing', customer ? 'What the customer needed' : 'What they were testing'), _s(e['testing'])),
            _Pair(h('what_you_said', 'What you said'), _s(e['what_happened'])),
            _Pair(h('what_was_missing', 'What was missing'), _s(e['what_was_missing'])),
            const SizedBox(height: 4),
            Text(h('stronger_answer', customer ? 'A stronger response' : 'A stronger answer'), style: label(size: 12.5)),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.surface3, borderRadius: BorderRadius.circular(10)),
              child: Text(_s(e['stronger_answer']), style: sans(size: 14.5, height: 1.45)),
            ),
            const SizedBox(height: 10),
            if (steps.isNotEmpty) ...[
              Text(h('how_to_tackle', customer ? 'How to handle a similar call' : 'How to tackle this kind of question'), style: label(size: 12.5)),
              const SizedBox(height: 4),
              for (final (i, step) in steps.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('${i + 1}. $step', style: sans(size: 14.5, height: 1.4)),
                ),
              const SizedBox(height: 6),
            ],
            _Pair(h('how_you_sounded', 'How you sounded'), _s(e['delivery'])),
          ],
        ),
      ),
    ]);
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: 26, bottom: 10), child: Text(text, style: sans(size: 19, weight: FontWeight.w700)));
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text, {required this.color});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 7), child: Icon(Icons.circle, size: 7, color: color)),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: sans(size: 15, height: 1.45))),
        ]),
      );
}

class _Pair extends StatelessWidget {
  const _Pair(this.label, this.text);
  final String label;
  final String text;
  @override
  Widget build(BuildContext context) => text.trim().isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: sans(size: 12.5, color: C.subtle)),
            const SizedBox(height: 2),
            Text(text, style: sans(size: 14.5, height: 1.45)),
          ]),
        );
}

class _AreaRow extends StatelessWidget {
  const _AreaRow({required this.name, required this.score, required this.comment});
  final String name;
  final int score;
  final String comment;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(name, style: sans(size: 15, weight: FontWeight.w600))),
            Text('$score/10', style: mono(size: 13, color: C.subtle)),
          ]),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: score / 10,
              minHeight: 6,
              backgroundColor: C.surface3,
              color: score >= 7 ? C.emerald : score >= 5 ? C.amber : C.coral,
            ),
          ),
          if (comment.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(comment, style: sans(size: 13.5, color: C.subtle, height: 1.4)),
          ],
        ]),
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}

class _Callout extends StatelessWidget {
  const _Callout({required this.title, required this.text});
  final String title;
  final String text;
  @override
  Widget build(BuildContext context) => text.isEmpty
      ? const SizedBox.shrink()
      : Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 18),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: C.surface2,
            borderRadius: BorderRadius.circular(14),
            border: const Border(left: BorderSide(color: C.amber, width: 3)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: sans(size: 12.5, color: C.subtle)),
            const SizedBox(height: 4),
            Text(text, style: sans(size: 15.5, height: 1.45)),
          ]),
        );
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {required this.color});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: sans(size: 12.5, weight: FontWeight.w600, color: color)),
      );
}

/// Theory and practical, scored apart: knowing it versus doing it. Hidden on older reports.
class _TheoryPractical extends StatelessWidget {
  const _TheoryPractical({required this.theory, required this.practical});
  final int? theory;
  final int? practical;

  @override
  Widget build(BuildContext context) {
    final rows = [
      if (theory != null && theory! >= 0) ('Theory', theory!),
      if (practical != null && practical! >= 0) ('Practical', practical!),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        children: [
          for (final (name, v) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(width: 84, child: Text(name, style: sans(size: 14, color: C.subtle))),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: v.clamp(0, 100) / 100,
                      minHeight: 8,
                      backgroundColor: C.surface3,
                      color: v >= 70 ? C.emerald : C.amber,
                    ),
                  ),
                ),
                SizedBox(width: 44, child: Text('$v', textAlign: TextAlign.right, style: sans(size: 14, weight: FontWeight.w600))),
              ]),
            ),
        ],
      ),
    );
  }
}
