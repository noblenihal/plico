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
import '../widgets/sheets.dart';
import 'green_room.dart';

class TeachTab extends StatefulWidget {
  const TeachTab({super.key, required this.onViewAll});
  final VoidCallback onViewAll;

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
      prompt: 'What are you practising?',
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

  String _advancedSummary(AppState app) =>
      '${app.language == Lang.hi ? 'हिंदी' : app.language.label} · ${app.level.label} · ${app.cohort.label}';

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
                  Text('Advanced settings', style: sans(size: 20, weight: FontWeight.w600)),
                  const SizedBox(height: 18),
                  SectionLabel(
                    'Language',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.translate, size: 16, color: C.emeraldLight),
                        const SizedBox(width: 6),
                        Text('Your audience speaks it too', style: sans(size: 13, color: C.emeraldLight)),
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
                  SectionLabel('Difficulty', trailing: Text(app.level.hint, style: sans(size: 13, color: C.subtle))),
                  Segmented<Level>(
                    values: Level.values,
                    selected: app.level,
                    label: (l) => l.label,
                    onChanged: app.setLevel,
                  ),
                  const SizedBox(height: 22),
                  const SectionLabel('Classroom cohort'),
                  Row(
                    children: [
                      for (final c in Cohort.values) ...[
                        Expanded(
                          child: _CohortCard(cohort: c, selected: app.cohort == c, onTap: () => app.setCohort(c)),
                        ),
                        if (c != Cohort.values.last) const SizedBox(width: 12),
                      ],
                    ],
                  ),
                  const SizedBox(height: 24),
                  PillButton(label: 'Done', onPressed: () => Navigator.pop(ctx)),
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
    if (_speech.listening) await _speech.stop();
    final topic = _topic.text.trim();
    if (topic.isEmpty) {
      _toast("Say or type what you're practising first.");
      return;
    }
    if (app.credits <= 0) {
      if (mounted) showAccountSheet(context);
      return;
    }
    setState(() {
      _loading = true;
      _refusal = null;
    });
    try {
      app.api.session = '';
      final r = await app.api.topic(topic, app.level, app.language);
      app.setBalance(r.charge.balance);
      if (!mounted) return;
      if (!r.teachable) {
        setState(() => _refusal = r.reason.isNotEmpty
            ? r.reason
            : "That doesn't look like something we can practise. Try rephrasing it.");
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GreenRoom(
          setup: ClassSetup(
            topic: r.title.isEmpty ? topic : r.title,
            concepts: r.concepts,
            level: app.level,
            language: app.language,
            cohort: app.cohort,
            students: app.classroom,
          ),
        ),
      ));
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final form = <Widget>[
      if (!app.serverReachable) _ServerWarning(onRetry: app.retryServer),
      const SizedBox(height: 20),
      _TopicField(
        controller: _topic,
        listening: _speech.listening,
        onMic: () => _dictate(app),
        onSubmit: () => _start(app),
        onChanged: (_) {
          if (_refusal != null) setState(() => _refusal = null);
        },
      ),
      if (_refusal != null) _Refusal(text: _refusal!),
      const SizedBox(height: 10),
      _Suggestions(onPick: prefill),
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: PillButton(
              label: _loading ? 'Setting up…' : 'Start practice',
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
              PopupMenuItem(value: 'advanced', child: Text('Advanced settings')),
              PopupMenuItem(value: 'join', child: Text('Join a session by code')),
            ],
          ),
        ],
      ),
      const SizedBox(height: 6),
      _AdvancedLink(summary: _advancedSummary(app), onTap: _showAdvanced),
    ];
    final recent = <Widget>[
      SectionLabel(
        'Recent practice sessions',
        trailing: app.history.isEmpty
            ? null
            : GestureDetector(
                onTap: widget.onViewAll,
                child: Text('View all', style: sans(size: 14, color: C.amber)),
              ),
      ),
      if (app.history.isEmpty)
        _EmptyHistory()
      else
        SessionList(records: app.history.take(isWide(context) ? 5 : 3).toList(), onTeachAgain: prefill),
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
                  app.user?.firstName == null ? 'What are you practising today?' : 'What are you practising today, ${app.user!.firstName}?',
                  style: sans(size: 30, weight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Say it out loud. Every question you answer here is one you’re ready for on the day.',
                  style: sans(size: 16, color: C.subtle),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: form)),
                    const SizedBox(width: 40),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 20),
                          _ClassPreview(students: app.classroom, cohort: app.cohort),
                          const SizedBox(height: 28),
                          ...recent,
                          const SizedBox(height: 28),
                          _InviteCard(app: app),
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
                const SizedBox(height: 20),
                _InviteCard(app: app),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The room you are about to walk into (wide screens).
class _ClassPreview extends StatelessWidget {
  const _ClassPreview({required this.students, required this.cohort});
  final List<Student> students;
  final Cohort cohort;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.xl),
        border: Border.all(color: C.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: C.emeraldLight, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text('${students.length} ${students.length == 1 ? 'person' : 'people'} waiting · ${cohort.label}',
                  style: sans(size: 14, weight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 132,
            child: Row(
              children: [
                for (final (i, s) in students.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(child: Portrait(student: s, size: double.infinity, square: true)),
                        const SizedBox(height: 6),
                        Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: sans(size: 12.5)),
                        Text(s.style.label, style: sans(size: 11, color: C.muted)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Referral nudge with the teacher's own code.
class _InviteCard extends StatelessWidget {
  const _InviteCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final u = app.user;
    if (u == null || u.referralCode.isEmpty) return const SizedBox.shrink();
    return Material(
      color: C.surface1,
      borderRadius: BorderRadius.circular(R.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.lg),
        onTap: () => showAccountSheet(context),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: C.amber.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              const Icon(Icons.card_giftcard, color: C.amber),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Invite friends, get ${fmtCredits(app.creditConfig.referralReferrer)} credits each',
                        style: sans(size: 15, weight: FontWeight.w600)),
                    Text('Your code: ${u.referralCode}', style: mono(size: 13, color: C.amberLight)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: C.muted),
            ],
          ),
        ),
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
          Text('Plico', style: sans(size: 22, weight: FontWeight.w600)),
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
          Expanded(child: Text("Can't reach the Plico server.", style: sans(size: 14))),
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
              decoration: const InputDecoration(hintText: 'A viva topic, a talk, an interview answer…'),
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
                  color: listening ? const Color(0xFF2A1700) : C.amber,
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
                Text("Can't practise this", style: sans(size: 14, weight: FontWeight.w600)),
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
  const _CohortCard({required this.cohort, required this.selected, required this.onTap});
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
            border: Border.all(color: selected ? C.amber.withValues(alpha: 0.7) : C.border, width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: C.surface2),
                child: Icon(
                  cohort == Cohort.study ? Icons.groups_outlined : Icons.psychology_outlined,
                  size: 20,
                  color: selected ? C.amberLight : C.subtle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(cohort.label, style: sans(size: 15, weight: FontWeight.w600)),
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
                selected ? Icons.check_circle_outline : Icons.radio_button_unchecked,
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
        'Your sessions will show up here. Say what you’re practising and start your first one.',
        style: sans(size: 14, color: C.subtle),
      ),
    );
  }
}

/// List of past classes, shared by Teach and History.
class SessionList extends StatelessWidget {
  const SessionList({super.key, required this.records, required this.onTeachAgain});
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
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (r.passed ? C.emerald : C.amber).withValues(alpha: 0.15),
                ),
                child: Icon(
                  r.passed ? Icons.check_circle_outline : Icons.timelapse,
                  color: r.passed ? C.emeraldLight : C.amberLight,
                ),
              ),
              title: Text(r.topic, style: sans(size: 16, weight: FontWeight.w600)),
              subtitle: Text(
                '${timeAgo(r.at)}  •  ${r.cleared}/${r.total} cleared  •  ${fmtCredits(r.credits)} cr',
                style: sans(size: 13, color: C.subtle),
              ),
              trailing: IconButton(
                tooltip: 'Practise again',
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
          Center(child: Text('Try:', style: sans(size: 13, color: C.muted))),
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

/// "Advanced settings" with the current choices, opening the sheet.
class _AdvancedLink extends StatelessWidget {
  const _AdvancedLink({required this.summary, required this.onTap});
  final String summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Advanced settings: $summary',
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.tune, size: 18, color: C.amber),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Advanced settings', style: sans(size: 14, weight: FontWeight.w600, color: C.amber)),
                    Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: sans(size: 13, color: C.subtle)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 20, color: C.subtle),
            ],
          ),
        ),
      ),
    );
  }
}
