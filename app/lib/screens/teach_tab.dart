import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../cast.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/google_voice.dart';
import '../services/speech.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/interview_list.dart';
import '../widgets/kiko.dart';
import '../widgets/scheduled.dart';
import '../widgets/sheets.dart';
import '../state/session.dart';
import 'live_call_screen.dart';

class TeachTab extends StatefulWidget {
  const TeachTab({super.key, required this.onViewAll, required this.onChoosePanel});
  final VoidCallback onViewAll;

  /// Opens the Panel tab, where ready-made panels and your own interviewers live.
  final VoidCallback onChoosePanel;

  @override
  State<TeachTab> createState() => TeachTabState();
}

class TeachTabState extends State<TeachTab> {
  final _topic = TextEditingController();
  final _speech = Speech();
  bool _loading = false;
  String? _refusal;

  @override
  void initState() {
    super.initState();
    _speech.addListener(() {
      if (_speech.listening && _speech.text.isNotEmpty) {
        _topic.text = _speech.text;
        _topic.selection = TextSelection.collapsed(offset: _topic.text.length);
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _topic.dispose();
    _speech.dispose();
    super.dispose();
  }

  void prefill(String topic) {
    setState(() {
      _topic.text = topic;
      _refusal = null;
    });
  }

  Future<void> _dictate(AppState app) async {
    if (_speech.listening) {
      await _speech.stop();
      return;
    }
    // On Android: Google's own voice input popup, which stops when you finish.
    final said = await GoogleVoice.recognize(
      locale: app.language.locale,
      prompt: 'What is the interview for?',
    );
    if (said != null) {
      if (said.trim().isNotEmpty && mounted) prefill(said.trim());
      return;
    }
    // Web, iOS, or no Google voice input: the browser/device recogniser, stopping at a pause.
    _speech.reset();
    await _speech.start(app.language.locale, continuous: false);
    if (_speech.error != null && mounted) _toast(_speech.error!);
  }


  /// Language, difficulty and cohort, out of the way until wanted.
  void _showAdvanced() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Consumer<AppState>(
          builder: (ctx, app, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: MaxWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Advanced settings',
                    style: sans(size: 20, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 18),
                  SectionLabel(
                    'Language',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.translate,
                          size: 16,
                          color: C.emeraldLight,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'The panel speaks it too',
                          style: sans(size: 13, color: C.emeraldLight),
                        ),
                      ],
                    ),
                  ),
                  Segmented<Lang>(
                    values: Lang.values,
                    selected: app.language,
                    label: (l) => l == Lang.hi ? 'हिंदी Hindi' : l.label,
                    onChanged: app.setLanguage,
                  ),
                  const SizedBox(height: 22),
                  SectionLabel(
                    'Difficulty',
                    trailing: Text(
                      app.level.hint,
                      style: sans(size: 13, color: C.subtle),
                    ),
                  ),
                  Segmented<Level>(
                    values: Level.values,
                    selected: app.level,
                    label: (l) => l.label,
                    onChanged: app.setLevel,
                  ),
                  const SizedBox(height: 22),
                  const SectionLabel('How tough is the panel?'),
                  Row(
                    children: [
                      for (final c in Cohort.values) ...[
                        Expanded(
                          child: _CohortCard(
                            cohort: c,
                            selected: app.cohort == c,
                            onTap: () => app.setCohort(c),
                          ),
                        ),
                        if (c != Cohort.values.last) const SizedBox(width: 12),
                      ],
                    ],
                  ),
                  const SizedBox(height: 24),
                  PillButton(
                    label: 'Done',
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _start(AppState app) async {
    final topic = _topic.text.trim();
    if (topic.isEmpty) {
      _toast('Name the role first.');
      return;
    }
    if (app.credits <= 0) {
      if (mounted) showAccountSheet(context);
      return;
    }
    if (_speech.listening) unawaited(_speech.stop());
    // Straight into the call: the panel greets within a second. The mic prompt
    // starts inside this tap (startLiveInterview does it before any await).
    await startLiveInterview(
      context,
      app,
      ClassSetup(
        topic: topic,
        concepts: const [],
        level: app.level,
        language: app.language,
        cohort: app.cohort,
        students: app.classroom,
        prep: app.prep,
        round: app.round,
        practical: app.practical,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final form = <Widget>[
      if (!app.serverReachable) _ServerWarning(onRetry: app.retryServer),
      // What a manager scheduled comes first; free practice below.
      const ScheduledSection(),
      const SizedBox(height: 20),
      _TopicField(
        controller: _topic,
        listening: _speech.listening,
        onMic: () => _dictate(app),
        onSubmit: () => _start(app),
        onChanged: (_) => setState(() => _refusal = null),
      ),
      if (_refusal != null) _Refusal(text: _refusal!),
      const SizedBox(height: 12),
      const _PrepRow(),
      const SizedBox(height: 14),
      // Examples only while there's nothing yet; the setup note takes their place.
      if (_loading)
        const _SettingUp()
      else if (_topic.text.trim().isEmpty && app.prep.isEmpty) ...[
        _Suggestions(onPick: prefill),
        const SizedBox(height: 16),
      ],
      Row(
        children: [
          Expanded(
            child: PillButton(
              label: _loading ? 'Setting up…' : 'Start interview',
              icon: Icons.video_call_outlined,
              loading: _loading,
              onPressed: () => _start(app),
            ),
          ),
          const SizedBox(width: 4),
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert, color: C.subtle),
            onSelected: (v) => v == 'advanced'
                ? _showAdvanced()
                : _toast("Joining someone else's session is coming soon."),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'advanced',
                child: Text('Advanced settings'),
              ),
              PopupMenuItem(
                value: 'join',
                child: Text('Join a session by code'),
              ),
            ],
          ),
        ],
      ),
    ];
    final live = app.interviews;
    final recent = <Widget>[
      SectionLabel(
        'Recent interviews',
        trailing: live.isEmpty && app.history.isEmpty
            ? null
            : GestureDetector(
                onTap: widget.onViewAll,
                child: Text('All reports', style: sans(size: 14, color: C.amber)),
              ),
      ),
      if (live.isNotEmpty)
        InterviewList(items: live.take(isWide(context) ? 5 : 3).toList())
      else if (app.history.isEmpty)
        _EmptyHistory()
      else
        SessionList(
          records: app.history.take(isWide(context) ? 5 : 3).toList(),
          onTeachAgain: prefill,
        ),
    ];

    if (isWide(context)) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 28, 40, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (app.user?.firstName ?? '').isEmpty
                      ? 'What is the interview for?'
                      : 'What is the interview for, ${app.user!.firstName}?',
                  style: sans(size: 30, weight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Name the role. The panel asks first and follows up.',
                  style: sans(size: 16, color: C.subtle),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: form,
                      ),
                    ),
                    const SizedBox(width: 40),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 20),
                          Row(
                            children: [
                              Text('Your panel', style: sans(size: 15, weight: FontWeight.w600)),
                              const Spacer(),
                              OutlinedButton.icon(
                                onPressed: widget.onChoosePanel,
                                icon: const Icon(Icons.groups_outlined, size: 18),
                                label: const Text('Choose your panel'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: C.text,
                                  side: const BorderSide(color: C.borderStrong),
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _PanelStrip(students: app.classroom),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(app: app),
                ...form,
                const SizedBox(height: 28),
                ...recent,
              ],
            ),
          ),
        ],
      ),
    );
  }
}



class _Header extends StatelessWidget {
  const _Header({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Row(
        children: [
          const BrandMark(size: 34),
          const SizedBox(width: 10),
          Text('Plico', style: wordmark(size: 24)),
          const Spacer(),
          CreditPill(
            text: fmtCredits(app.credits),
            color: app.lowBalance ? C.coral : C.emeraldLight,
            onTap: () => showAccountSheet(context),
          ),
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'Account',
            child: GestureDetector(
              onTap: () => showAccountSheet(context),
              child: YouAvatar(size: 40, picture: app.user?.picture ?? ''),
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerWarning extends StatelessWidget {
  const _ServerWarning({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: C.coral.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: C.coral.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 18, color: C.coral),
          const SizedBox(width: 10),
          Expanded(
            child: Text("Can't reach the Plico server.", style: sans(size: 14)),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _TopicField extends StatelessWidget {
  const _TopicField({
    required this.controller,
    required this.listening,
    required this.onMic,
    required this.onSubmit,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool listening;
  final VoidCallback onMic;
  final VoidCallback onSubmit;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: listening ? C.amber : C.borderStrong),
      ),
      child: Row(
        children: [
          const Icon(Icons.search, color: C.subtle),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              onSubmitted: (_) => onSubmit(),
              textInputAction: TextInputAction.go,
              style: sans(size: 17),
              decoration: const InputDecoration(
                hintText: 'A role, like Product manager at Zomato',
              ),
            ),
          ),
          Semantics(
            button: true,
            label: listening ? 'Stop dictating' : 'Say the topic',
            child: GestureDetector(
              onTap: onMic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: listening ? C.amber : C.surface2,
                ),
                child: Icon(
                  listening ? Icons.stop_rounded : Icons.mic_none_rounded,
                  color: listening ? C.onAmber : C.amber,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Refusal extends StatelessWidget {
  const _Refusal({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: C.coral.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.block, size: 18, color: C.coral),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Can't set this up",
                  style: sans(size: 14, weight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(text, style: sans(size: 14, color: C.subtle)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CohortCard extends StatelessWidget {
  const _CohortCard({
    required this.cohort,
    required this.selected,
    required this.onTap,
  });
  final Cohort cohort;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: C.surface1,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(
              color: selected ? C.amber.withValues(alpha: 0.7) : C.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: C.surface2,
                ),
                child: Icon(
                  cohort == Cohort.study
                      ? Icons.groups_outlined
                      : Icons.psychology_outlined,
                  size: 20,
                  color: selected ? C.amberLight : C.subtle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cohort.label,
                      style: sans(size: 15, weight: FontWeight.w600),
                    ),
                    Text(
                      cohort.describe(context.watch<AppState>().roster),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(size: 13, color: C.subtle),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.check_circle_outline
                    : Icons.radio_button_unchecked,
                size: 22,
                color: selected ? C.amber : C.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: Text(
        'Your interviews will show up here. Name a role and start your first one.',
        style: sans(size: 14, color: C.subtle),
      ),
    );
  }
}

/// List of past classes, shared by Teach and History.
class SessionList extends StatelessWidget {
  const SessionList({
    super.key,
    required this.records,
    required this.onTeachAgain,
  });
  final List<SessionRecord> records;
  final ValueChanged<String> onTeachAgain;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: Column(
        children: [
          for (final (i, r) in records.indexed) ...[
            if (i > 0) const Divider(height: 1, color: C.border),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (r.passed ? C.emerald : C.amber).withValues(
                    alpha: 0.15,
                  ),
                ),
                child: Icon(
                  r.passed ? Icons.check_circle_outline : Icons.timelapse,
                  color: r.passed ? C.emeraldLight : C.amberLight,
                ),
              ),
              title: Text(
                r.topic,
                style: sans(size: 16, weight: FontWeight.w600),
              ),
              subtitle: Text(
                '${timeAgo(r.at)}, ${r.cleared} of ${r.total} answers landed, ${fmtCredits(r.credits)} credits',
                style: sans(size: 13, color: C.subtle),
              ),
              trailing: IconButton(
                tooltip: 'Interview again',
                icon: const Icon(Icons.replay, color: C.subtle),
                onPressed: () => onTeachAgain(r.topic),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One swipeable line of example topics under the topic box.
class _Suggestions extends StatelessWidget {
  const _Suggestions({required this.onPick});
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          Center(
            child: Text('Try:', style: sans(size: 13, color: C.muted)),
          ),
          const SizedBox(width: 8),
          for (final t in suggestedTopics)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => onPick(t),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: C.border),
                  ),
                  child: Text(t, style: sans(size: 13, color: C.subtle)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


/// Shown while the panel reads the role (and the CV and job, if given).
class _SettingUp extends StatelessWidget {
  const _SettingUp();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        const KikoThinking(height: 44),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'The panel is reading the role and getting ready.',
            style: sans(size: 14, color: C.subtle),
          ),
        ),
      ],
    ),
  );
}

/// The CV, job description and notes the panel prepares from. All optional.
class _PrepRow extends StatefulWidget {
  const _PrepRow();

  @override
  State<_PrepRow> createState() => _PrepRowState();
}

class _PrepRowState extends State<_PrepRow> {
  bool _reading = false;

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  static String _mimeOf(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.pdf')) return 'application/pdf';
    if (n.endsWith('.docx'))
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    return 'text/plain';
  }

  /// The kind of round, grouped by field.
  Future<void> _pickRound(AppState app) async {
    final picked = await showModalBottomSheet<Round>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final fields = <String, List<Round>>{};
        for (final r in Round.values) {
          fields.putIfAbsent(r.field, () => []).add(r);
        }
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: MaxWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Which round?', style: sans(size: 20, weight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('The board opens with the right tool for it.', style: sans(size: 14, color: C.subtle)),
                  for (final e in fields.entries) ...[
                    const SizedBox(height: 14),
                    Text(e.key, style: label()),
                    for (final r in e.value)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(r.label),
                        subtitle: Text(r.blurb),
                        trailing: r == app.round ? const Icon(Icons.check, color: C.amber) : null,
                        onTap: () => Navigator.pop(ctx, r),
                      ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked != null) app.setRound(picked);
  }

  /// The theory and practical meter: how much of the interview is knowing versus doing.
  Future<void> _pickMix(AppState app) async {
    var auto = app.practical == null;
    var v = (app.practical ?? 50).toDouble();
    String meaning(int p) => switch (p) {
          0 => 'Only theory.',
          <= 30 => 'Mostly theory.',
          <= 60 => 'Half and half.',
          < 100 => 'Mostly practical.',
          _ => 'Only practical.',
        };
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final p = v.round();
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Theory or practical?', style: sans(size: 20, weight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      'Theory: explain what and why. Practical: do it, like a role-play, a calculation or a real situation.',
                      style: sans(size: 14, color: C.subtle, height: 1.4),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: C.amber,
                      title: const Text('Let the panel decide for this role'),
                      subtitle: Text('The mix that suits the role.', style: sans(size: 13, color: C.subtle)),
                      value: auto,
                      onChanged: (x) => set(() => auto = x),
                    ),
                    if (!auto) ...[
                      const SizedBox(height: 10),
                      Row(children: [
                        Text('Theory ${100 - p}%', style: sans(size: 15, weight: FontWeight.w600)),
                        const Spacer(),
                        Text('Practical $p%', style: sans(size: 15, weight: FontWeight.w600, color: C.amberLight)),
                      ]),
                      Slider(
                        value: v,
                        min: 0,
                        max: 100,
                        divisions: 10,
                        activeColor: C.amber,
                        inactiveColor: C.surface3,
                        label: '$p% practical',
                        onChanged: (x) => set(() => v = x),
                      ),
                      Text(meaning(p), style: sans(size: 14, height: 1.4)),
                    ],
                    const SizedBox(height: 16),
                    PillButton(label: 'Done', color: C.amberLight, onPressed: () => Navigator.pop(ctx, true)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (done == true) app.setPractical(auto ? null : v.round());
  }

  /// Upload a file or paste the text: one chip, two ways in.
  Future<void> _cvChoice(AppState app) async {
    final how = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: const Text('Upload a file'),
              subtitle: const Text('PDF, Word or text'),
              onTap: () => Navigator.pop(ctx, 'upload'),
            ),
            ListTile(
              leading: const Icon(Icons.content_paste),
              title: const Text('Paste the text'),
              onTap: () => Navigator.pop(ctx, 'paste'),
            ),
          ],
        ),
      ),
    );
    if (how == 'upload') await _addCv(app);
    if (how == 'paste') await _edit(app, 'cv');
  }

  Future<void> _addCv(AppState app) async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'docx', 'txt'],
    );
    if (file == null || !mounted) return;
    final bytes = await file.xFile.readAsBytes();
    if (bytes.length > 6 * 1024 * 1024) {
      _toast('That file is over 6 MB. Try a smaller PDF, or paste the text.');
      return;
    }
    setState(() => _reading = true);
    try {
      final r = await app.api.readMaterial(
        kind: 'cv',
        name: file.name,
        mime: _mimeOf(file.name),
        bytes: bytes,
      );
      app.setBalance(r.charge.balance);
      if (r.text.trim().isEmpty) {
        _toast("Couldn't find any text in that file. Paste your CV instead.");
        return;
      }
      app.setPrep(app.prep.copyWith(cv: r.text, cvName: file.name));
      _toast(
        r.truncated
            ? 'CV added. It was long, so the panel reads the first part.'
            : 'CV added. The panel will read it.',
      );
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _edit(AppState app, String kind) async {
    final title = switch (kind) {
      'cv' => 'Your CV',
      'jd' => 'The job description',
      _ => 'Notes to prepare from',
    };
    final hint = switch (kind) {
      'cv' => 'Paste your CV as text',
      'jd' => 'Paste the job description',
      _ => 'Anything the panel should know: the company, your project, topics to cover',
    };
    final current = switch (kind) {
      'cv' => app.prep.cv,
      'jd' => app.prep.jd,
      _ => app.prep.notes,
    };
    final controller = TextEditingController(text: current);
    final saved = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          16 + MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: MaxWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: sans(size: 20, weight: FontWeight.w600)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: C.surface2,
                  borderRadius: BorderRadius.circular(R.md),
                  border: Border.all(color: C.border),
                ),
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  minLines: 6,
                  maxLines: 14,
                  maxLength: kind == 'cv'
                      ? 12000
                      : kind == 'jd'
                      ? 8000
                      : 6000,
                  style: sans(size: 15, height: 1.45),
                  decoration: InputDecoration(
                    hintText: hint,
                    counterStyle: sans(size: 12, color: C.muted),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (current.isNotEmpty)
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, ''),
                      child: const Text('Remove'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, controller.text.trim()),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == null) return;
    app.setPrep(switch (kind) {
      'cv' => app.prep.copyWith(
        cv: saved,
        cvName: saved.isEmpty
            ? ''
            : (app.prep.cvName.isEmpty ? 'Pasted CV' : app.prep.cvName),
      ),
      'jd' => app.prep.copyWith(jd: saved),
      _ => app.prep.copyWith(notes: saved),
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final prep = app.prep;
    Widget chip({
      required IconData icon,
      required String text,
      required bool done,
      required VoidCallback onTap,
      VoidCallback? onClear,
    }) {
      return InputChip(
        avatar: Icon(
          done ? Icons.check_circle : icon,
          size: 18,
          color: done ? C.emeraldLight : C.subtle,
        ),
        label: Text(text, overflow: TextOverflow.ellipsis),
        labelStyle: sans(size: 13.5, color: done ? C.text : C.subtle),
        backgroundColor: C.surface1,
        side: BorderSide(color: done ? C.emerald : C.border),
        shape: const StadiumBorder(),
        onPressed: onTap,
        onDeleted: done ? onClear : null,
        deleteIconColor: C.subtle,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            InputChip(
              avatar: const Icon(Icons.tune, size: 18, color: C.amberLight),
              label: Text('Round: ${app.round.label}'),
              labelStyle: sans(size: 13.5, color: C.text),
              backgroundColor: C.surface1,
              side: BorderSide(color: app.round == Round.general ? C.border : C.amber),
              shape: const StadiumBorder(),
              onPressed: () => _pickRound(app),
            ),
            InputChip(
              avatar: const Icon(Icons.balance, size: 18, color: C.amberLight),
              label: Text(app.practical == null ? 'Theory or practical: auto' : '${100 - app.practical!}% theory, ${app.practical}% practical'),
              labelStyle: sans(size: 13.5, color: C.text),
              backgroundColor: C.surface1,
              side: BorderSide(color: app.practical == null ? C.border : C.amber),
              shape: const StadiumBorder(),
              onPressed: () => _pickMix(app),
            ),
            if (_reading)
              Chip(
                avatar: const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: C.amber,
                  ),
                ),
                label: const Text('Reading your CV…'),
                labelStyle: sans(size: 13.5, color: C.subtle),
                backgroundColor: C.surface1,
                side: const BorderSide(color: C.border),
                shape: const StadiumBorder(),
              )
            else
              chip(
                icon: Icons.upload_file,
                text: prep.cv.isEmpty
                    ? 'Add CV'
                    : (prep.cvName.isEmpty ? 'CV added' : prep.cvName),
                done: prep.cv.isNotEmpty,
                onTap: () => prep.cv.isEmpty ? _cvChoice(app) : _edit(app, 'cv'),
                onClear: () => app.setPrep(prep.copyWith(cv: '', cvName: '')),
              ),
            chip(
              icon: Icons.work_outline,
              text: prep.jd.isEmpty
                  ? 'Add job description'
                  : 'Job description added',
              done: prep.jd.isNotEmpty,
              onTap: () => _edit(app, 'jd'),
              onClear: () => app.setPrep(prep.copyWith(jd: '')),
            ),
            chip(
              icon: Icons.notes,
              text: prep.notes.isEmpty ? 'Add notes' : 'Notes added',
              done: prep.notes.isNotEmpty,
              onTap: () => _edit(app, 'notes'),
              onClear: () => app.setPrep(prep.copyWith(notes: '')),
            ),
          ],
        ),
      ],
    );
  }
}


/// Who's on the panel, compactly: faces, names and roles.
class _PanelStrip extends StatelessWidget {
  const _PanelStrip({required this.students});
  final List<Student> students;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: Column(
        children: [
          for (final (i, s) in students.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            Row(
              children: [
                Portrait(student: s, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i == 0 ? '${s.name}, leads' : s.name, style: sans(size: 14.5, weight: FontWeight.w600)),
                      Text(s.roleLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: sans(size: 12.5, color: C.subtle)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
