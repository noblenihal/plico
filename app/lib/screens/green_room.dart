import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../cast.dart';
import '../models.dart';
import '../services/recorder.dart';
import '../state/app_state.dart';
import '../state/class_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/sheets.dart';
import 'call_screen.dart';

class ClassSetup {
  const ClassSetup({
    required this.topic,
    required this.concepts,
    required this.level,
    required this.language,
    required this.cohort,
    required this.students,
  });

  final String topic;
  final List<Concept> concepts;
  final Level level;
  final Lang language;
  final Cohort cohort;
  final List<Student> students;
}

/// "Ready to join?" — mic check, who's waiting, and how everyone will talk.
class GreenRoom extends StatefulWidget {
  const GreenRoom({super.key, required this.setup});
  final ClassSetup setup;

  @override
  State<GreenRoom> createState() => _GreenRoomState();
}

class _GreenRoomState extends State<GreenRoom> {
  /// The same recorder the class uses: this is a true test of the class mic.
  final _mic = Recorder();

  /// Join with the mic on, or muted. On, it listens here too, as a mic test.
  bool _micOn = true;

  @override
  void initState() {
    super.initState();
    _mic.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.read<AppState>().youMode == Mode.voice) {
        _mic.start();
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _mic.removeListener(_changed);
    _mic.dispose();
    super.dispose();
  }

  Future<void> _toggleMic() async {
    setState(() => _micOn = !_micOn);
    if (_micOn) {
      await _mic.start();
    } else {
      await _mic.cancel();
    }
  }

  Future<void> _join(AppState app) async {
    await _mic.cancel();
    if (app.credits <= 0) {
      if (mounted) await showAccountSheet(context);
      return;
    }
    final s = widget.setup;
    final controller = ClassController(
      app: app,
      topic: s.topic,
      concepts: s.concepts,
      level: s.level,
      language: s.language,
      students: s.students,
      youMode: app.youMode,
      studentsMode: app.studentsMode,
      style: app.classStyle,
      startMuted: !_micOn,
    );
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => CallScreen(controller: controller, setup: s),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = widget.setup;
    final cc = app.creditConfig;
    final voices = app.studentsMode == Mode.voice;
    final estimate = cc.estimate(studentVoices: voices);
    // Two names, then "+3 more": no need to list everyone.
    final names = s.students.length <= 2
        ? s.students.map((x) => x.name).join(', ')
        : '${s.students.take(2).map((x) => x.name).join(', ')} +${s.students.length - 2} more';
    final wide = isWide(context);

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
      child: Row(
        children: [
          IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.topic,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(size: wide ? 22 : 19, weight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.lock_outline, size: 16, color: C.subtle),
                  ],
                ),
                Text(
                  '${app.classStyle.label} · ${s.level.label} · ${s.language.label} · ${s.students.length} waiting',
                  style: sans(size: 13, color: C.subtle),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: voices ? 'Audience: voice' : 'Audience: chat only',
            icon: Icon(voices ? Icons.volume_up_outlined : Icons.volume_off_outlined),
            onPressed: () => app.setStudentsMode(voices ? Mode.text : Mode.voice),
          ),
        ],
      ),
    );
    final preview = _Preview(
      mic: _mic,
      textMode: app.youMode == Mode.text,
      onMic: _toggleMic,
      micOn: _micOn,
      picture: app.user?.picture ?? '',
      big: wide,
    );
    final switches = Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: ModeSwitches(
        you: app.youMode,
        students: app.studentsMode,
        onYou: app.setYouMode,
        onStudents: app.setStudentsMode,
      ),
    );
    final estimateRow = Row(
      children: [
        Expanded(
          child: Text(
            voices
                ? 'Audience voices are most of the cost in a long session. Chat only uses about '
                    '${fmtCredits(cc.estimate(studentVoices: false))} for 10 minutes.'
                : 'Your audience will reply in text only.',
            style: sans(size: 13, color: C.subtle),
          ),
        ),
        const SizedBox(width: 12),
        CreditPill(text: '~${fmtCredits(estimate)} / 10 min'),
      ],
    );
    final join = PillButton(label: 'Join now', color: C.amberLight, onPressed: () => _join(app));
    final stylePicker = _StylePicker(selected: app.classStyle, onChanged: app.setClassStyle);
    final footer = Text(
      'Joining as the speaker · ${fmtCredits(app.credits)} credits left',
      textAlign: TextAlign.center,
      style: sans(size: 13, color: C.muted),
    );

    if (wide) {
      return Scaffold(
        backgroundColor: C.background,
        body: SafeArea(
          child: Column(
            children: [
              header,
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 16, 32, 32),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: preview),
                      const SizedBox(width: 32),
                      SizedBox(
                        width: 420,
                        // Join stays pinned at the bottom; only the settings above it scroll.
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: ListView(
                                children: [
                                  Text('Ready to join?', style: sans(size: 26, weight: FontWeight.w700)),
                                  const SizedBox(height: 16),
                                  _PeopleRow(
                                    students: s.students,
                                    names: names,
                                    onPreview: () => _showRoster(context, s.students),
                                  ),
                                  const SizedBox(height: 16),
                                  stylePicker,
                                  const SizedBox(height: 16),
                                  switches,
                                  const SizedBox(height: 12),
                                  estimateRow,
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            join,
                            const SizedBox(height: 10),
                            footer,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: C.background,
      body: SafeArea(
        child: Column(
          children: [
            header,
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                children: [
                  MaxWidth(
                    child: Column(
                      children: [
                        preview,
                        const SizedBox(height: 20),
                        _PeopleRow(students: s.students, names: names, onPreview: () => _showRoster(context, s.students)),
                        const SizedBox(height: 20),
                        stylePicker,
                        const SizedBox(height: 16),
                        switches,
                        const SizedBox(height: 12),
                        estimateRow,
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: MaxWidth(child: join)),
            Padding(padding: const EdgeInsets.only(bottom: 12), child: footer),
          ],
        ),
      ),
    );
  }

  void _showRoster(BuildContext context, List<Student> students) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text("Who's in the call", style: sans(size: 20, weight: FontWeight.w600)),
            const SizedBox(height: 8),
            for (final s in students)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Portrait(student: s, size: 44),
                title: Text(s.name, style: sans(size: 15, weight: FontWeight.w600)),
                subtitle: Text('${s.style.blurb} · ${s.strictness.label}',
                    style: sans(size: 13, color: C.subtle)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    required this.mic,
    required this.micOn,
    required this.textMode,
    required this.onMic,
    this.picture = '',
    this.big = false,
  });
  final Recorder mic;
  final bool micOn;
  final bool textMode;
  final VoidCallback onMic;
  final String picture;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final status = textMode
        ? ('Typing mode', Icons.keyboard_outlined, C.subtle)
        : mic.error != null
            ? ('Mic unavailable', Icons.mic_off_outlined, C.coral)
            : micOn
                ? ('Mic is on', Icons.mic, C.emeraldLight)
                : ("You're muted", Icons.mic_off, C.coral);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: C.surface2.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(R.xl + 8),
        border: Border.all(color: C.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(color: C.surface1, borderRadius: BorderRadius.circular(999)),
                child: Row(
                  children: [
                    Icon(status.$2, size: 16, color: status.$3),
                    const SizedBox(width: 6),
                    Text(status.$1, style: sans(size: 13)),
                  ],
                ),
              ),
              const Spacer(),
              LevelMeter(level: mic.recording ? mic.level : 0, active: mic.recording),
            ],
          ),
          SizedBox(height: big ? 80 : 28),
          // Fixed footprint: the ring only scales visually, so nothing around it moves.
          VoiceRing(
            size: big ? 160 : 96,
            level: mic.recording ? mic.level : 0,
            active: mic.recording,
            child: YouAvatar(size: big ? 160 : 96, picture: picture),
          ),
          const SizedBox(height: 10),
          Text('You', style: sans(size: 17, weight: FontWeight.w500)),
          if (mic.error != null && !textMode)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(mic.error!, textAlign: TextAlign.center, style: sans(size: 13, color: C.coral)),
            ),
          SizedBox(height: big ? 80 : 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _RoundButton(
                icon: micOn ? Icons.mic : Icons.mic_off,
                label: micOn ? 'Mute' : 'Unmute',
                background: micOn ? C.surface2 : C.coral,
                foreground: micOn ? C.text : Colors.white,
                onTap: textMode ? null : onMic,
              ),
              const SizedBox(width: 20),
              const _RoundButton(
                icon: Icons.videocam_off_outlined,
                label: 'Cameras are off for everyone',
                background: C.surface2,
                foreground: C.subtle,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            textMode
                ? "You'll type in the session"
                : micOn
                    ? "You'll join with your mic on · say something to test it"
                    : "You'll join muted. Tap the mic to unmute.",
            textAlign: TextAlign.center,
            style: sans(size: 13, weight: FontWeight.w500, color: !textMode && !micOn ? C.coral : C.subtle),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    this.onTap,
  });
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: background,
                shape: BoxShape.circle,
                border: Border.all(color: C.borderStrong),
              ),
              child: Icon(icon, color: foreground),
            ),
          ),
        ),
      );
}

class _PeopleRow extends StatelessWidget {
  const _PeopleRow({required this.students, required this.names, required this.onPreview});
  final List<Student> students;
  final String names;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    const show = 2;
    final shown = students.take(show).toList();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26.0 * shown.length + 14 + (students.length > show ? 26 : 0),
            height: 40,
            child: Stack(
              children: [
                for (final (i, s) in shown.indexed)
                  Positioned(
                    left: i * 26.0,
                    child: Container(
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.surface1, width: 2)),
                      child: Portrait(student: s, size: 38),
                    ),
                  ),
                if (students.length > show)
                  Positioned(
                    left: show * 26.0,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: C.surface3,
                        border: Border.all(color: C.surface1, width: 2),
                      ),
                      alignment: Alignment.center,
                      child: Text('+${students.length - show}', style: sans(size: 13, weight: FontWeight.w600)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${students.length} people in call', style: sans(size: 15, weight: FontWeight.w600)),
                Text(names, maxLines: 1, overflow: TextOverflow.ellipsis, style: sans(size: 13, color: C.subtle)),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onPreview,
            icon: const Icon(Icons.play_circle_outline, size: 18, color: C.amber),
            label: Text('Preview', style: sans(size: 14, color: C.amber)),
          ),
        ],
      ),
    );
  }
}

/// The small green equaliser from the design.
class LevelMeter extends StatelessWidget {
  const LevelMeter({super.key, required this.level, required this.active});
  final double level;
  final bool active;

  @override
  Widget build(BuildContext context) {
    const weights = [0.6, 1.0, 0.8, 0.45, 0.3];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: C.surface1, borderRadius: BorderRadius.circular(999)),
      // Fixed height: the bars move, the pill doesn't.
      child: SizedBox(
        height: 20,
        child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final w in weights)
            AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              width: 4,
              height: 6 + (active ? 14 * (level * w).clamp(0.0, 1.0) : 0),
              decoration: BoxDecoration(
                color: active ? C.emeraldLight : C.muted,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
      ),
    );
  }
}

/// Interactive or presentation, each with what it means.
class _StylePicker extends StatelessWidget {
  const _StylePicker({required this.selected, required this.onChanged});
  final ClassStyle selected;
  final ValueChanged<ClassStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('HOW DO YOU WANT TO TEACH?', style: label(size: 12)),
        const SizedBox(height: 8),
        for (final s in ClassStyle.values) ...[
          _StyleCard(style: s, selected: s == selected, onTap: () => onChanged(s)),
          if (s != ClassStyle.values.last) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({required this.style, required this.selected, required this.onTap});
  final ClassStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${style.label}. ${style.blurb}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.lg),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: selected ? C.amber.withValues(alpha: 0.08) : C.surface1,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: selected ? C.amber : C.border, width: 1.5),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  style == ClassStyle.interactive ? Icons.forum_outlined : Icons.co_present_outlined,
                  color: selected ? C.amber : C.subtle,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(style.label, style: sans(size: 15, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(style.blurb, style: sans(size: 13, color: C.subtle, height: 1.35)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 20,
                  color: selected ? C.amber : C.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
