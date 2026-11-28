import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../state/class_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/sheets.dart';
import '../widgets/tiles.dart';
import 'green_room.dart';
import 'report_screen.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key, required this.controller, required this.setup});
  final ClassController controller;
  final ClassSetup setup;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  ClassController get c => widget.controller;
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  bool _ending = false;
  bool _creditDialogOpen = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_watchCredits);
    c.greet();
  }

  @override
  void dispose() {
    c.removeListener(_watchCredits);
    c.dispose();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _watchCredits() {
    if (!mounted) return;
    if (c.outOfCredits && !_creditDialogOpen) {
      _creditDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _outOfCredits());
    } else if (c.lowBalanceNotice) {
      c.lowBalanceNotice = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Only ${c.app.credits} credits left.'),
          action: c.studentsMode == Mode.voice
              ? SnackBarAction(label: 'Audience → chat', onPressed: () => c.setStudentsMode(Mode.text))
              : null,
        ));
      });
    }
  }

  Future<void> _outOfCredits() async {
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text("You're out of credits"),
        content: const Text('The session is paused. Top up to keep going, or end the session to see your report.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'topup'), child: const Text('Top up')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'end'), child: const Text('End session')),
        ],
      ),
    );
    _creditDialogOpen = false;
    c.dismissCreditNotices();
    if (!mounted) return;
    if (choice == 'end') {
      await _end(confirm: false);
    } else {
      await showCreditsSheet(context);
    }
  }

  Future<void> _end({bool confirm = true}) async {
    if (_ending) return;
    if (confirm && c.openCount > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${c.openCount} doubt${c.openCount == 1 ? ' is' : 's are'} still open'),
          content: const Text('Hands still up count against you on the report card.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep going')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('End session')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _ending = true);
    final result = await c.end();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => ReportScreen(result: result, setup: widget.setup),
    ));
  }

  /// Send: the recording and/or what's typed.
  Future<void> _send() async {
    final text = _input.text;
    _input.clear();
    final back = await c.send(text);
    if (back != null && mounted) _input.text = back;
  }

  /// ■: the recording becomes text in the box, to read before sending.
  Future<void> _stop() async => _intoBox(await c.stopRecording());

  /// Retry a recording that couldn't be turned into text.
  Future<void> _retry() async => _intoBox(await c.retryTake());

  void _intoBox(String heard) {
    if (heard.isEmpty || !mounted) return;
    _input.text = [_input.text.trim(), heard].where((s) => s.isNotEmpty).join(' ');
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
  }

  /// Phones: the stage alone. Wide screens: a 3-column stage plus a side panel.
  Widget _layout(BuildContext context) {
    final wide = isWide(context);
    final stage = Column(
      children: [
        _Header(c: c),
        Expanded(flex: 5, child: _Grid(c: c, columns: 3)),
        // Everything said in class, stacked. Fixed share of the screen: it never
        // pushes the tiles around.
        Expanded(
          flex: 4,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: SizedBox.expand(child: _Feed(c: c)),
            ),
          ),
        ),
        MaxWidth(
          width: 820,
          child: _ActionArea(c: c, input: _input, focus: _inputFocus, onSend: _send, onStop: _stop, onRetry: _retry),
        ),
        MaxWidth(width: 520, child: _Dock(c: c, onEnd: _end)),
      ],
    );
    if (!wide) return stage;
    return Row(
      children: [
        Expanded(child: stage),
        const VerticalDivider(width: 1, color: C.border),
        SizedBox(width: 360, child: _SidePanel(c: c)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _end();
      },
      child: Scaffold(
        backgroundColor: C.canvas,
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => SafeArea(
            child: Stack(
              children: [
                _layout(context),
                if (_ending)
                  Positioned.fill(
                    child: ColoredBox(
                      color: const Color(0xCC090D16),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(color: C.amber),
                            const SizedBox(height: 16),
                            Text('Writing your report card…', style: sans(size: 15)),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ header -- */

class _Header extends StatelessWidget {
  const _Header({required this.c});
  final ClassController c;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        c.topic,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(size: 17, weight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _Timer(since: c.startedAt),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text('Plico  •  ', style: sans(size: 12.5, color: C.subtle)),
                    Text('${fmtCredits(c.creditsUsed)} credits', style: mono(size: 12.5, color: C.sky)),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: c.studentsMode == Mode.voice ? 'Audience: voice (tap for chat only)' : 'Audience: chat only (tap for voice)',
            icon: Icon(c.studentsMode == Mode.voice ? Icons.volume_up_outlined : Icons.volume_off_outlined),
            onPressed: () => c.setStudentsMode(c.studentsMode == Mode.voice ? Mode.text : Mode.voice),
          ),
          IconButton(
            tooltip: 'Transcript',
            icon: const Icon(Icons.subject),
            onPressed: () =>
                showTranscriptSheet(context, lines: c.transcript, students: c.students, startedAt: c.startedAt),
          ),
          IconButton(
            tooltip: 'Session info',
            icon: const Icon(Icons.info_outline),
            onPressed: () => _info(context),
          ),
        ],
      ),
    );
  }

  void _info(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(c.topic, style: sans(size: 20, weight: FontWeight.w600)),
            Text('${c.level.label} · ${c.language.label}', style: sans(size: 14, color: C.subtle)),
            const SizedBox(height: 16),
            const SectionLabel('A full explanation covers'),
            for (final k in c.concepts)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 3),
                      child: Icon(Icons.circle, size: 7, color: C.amber),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(k.name, style: sans(size: 15, weight: FontWeight.w600)),
                          Text(k.gist, style: sans(size: 13, color: C.subtle)),
                        ],
                      ),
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

class _Timer extends StatefulWidget {
  const _Timer({required this.since});
  final DateTime since;

  @override
  State<_Timer> createState() => _TimerState();
}

class _TimerState extends State<_Timer> {
  late final Timer _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: BorderRadius.circular(999)),
        child: Text(
          clock(DateTime.now().difference(widget.since).inSeconds),
          style: mono(size: 12, color: C.text.withValues(alpha: 0.8)),
        ),
      );
}

/* -------------------------------------------------------------------- grid -- */

class _Grid extends StatelessWidget {
  const _Grid({required this.c, this.columns = 2});
  final ClassController c;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      for (final s in c.students) _tileFor(s),
      YouTile(
        listening: c.listening,
        level: c.rec.level,
        textMode: c.youMode == Mode.text,
        muted: c.muted,
        picture: c.app.user?.picture ?? '',
      ),
    ];
    final rows = <List<Widget>>[];
    for (var i = 0; i < tiles.length; i += columns) {
      rows.add(tiles.sublist(i, i + columns > tiles.length ? tiles.length : i + columns));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Column(
        children: [
          for (final row in rows)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    for (final (i, t) in row.indexed) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: t),
                    ],
                    for (var k = row.length; k < columns; k++) ...[
                      const SizedBox(width: 8),
                      const Expanded(child: SizedBox()),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tileFor(Student s) {
    final open = c.openOf(s.id);
    final had = c.doubts.where((d) => d.studentId == s.id).toList();
    final canTake = open.isNotEmpty && (c.phase == Phase.hands || c.phase == Phase.explaining);
    final speaking = c.speakingId == s.id;
    return StudentTile(
      student: s,
      speaking: speaking,
      thinking: c.thinkingId == s.id,
      active: c.active?.studentId == s.id,
      handCount: open.length,
      severity: c.severityOf(s.id),
      onlySkipped: open.isNotEmpty && open.every((d) => d.status == DoubtStatus.skipped),
      satisfied: had.isNotEmpty && open.isEmpty && had.every((d) => d.status.isCleared),
      textMode: c.studentsMode == Mode.text,
      onTap: speaking ? c.interrupt : canTake ? () => c.takeHand(s.id) : null,
    );
  }
}

/* -------------------------------------------------------------------- feed -- */

/// Everything said in class, stacked like a chat: each note you send is its own
/// point. Students' spoken lines show as "🔊 spoke" unless captions are on.
class _Feed extends StatefulWidget {
  const _Feed({required this.c});
  final ClassController c;

  @override
  State<_Feed> createState() => _FeedState();
}

class _FeedState extends State<_Feed> {
  final _revealed = <TranscriptLine>{};

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final lines = c.transcript;
    final thinking = c.thinkingId;
    final extra = thinking != null ? 1 : 0;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 2, 10, 4),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: lines.isEmpty && thinking == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  c.style == ClassStyle.interactive
                      ? 'Say a point and send it. Your audience asks as you go.'
                      : 'Explain at your own pace, one note at a time. Open for questions when you’re done.',
                  textAlign: TextAlign.center,
                  style: sans(size: 14, color: C.subtle, height: 1.4),
                ),
              ),
            )
          : ListView.builder(
              reverse: true,
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
              itemCount: lines.length + extra,
              itemBuilder: (context, i) {
                if (thinking != null && i == 0) {
                  final name = c.student(thinking).name;
                  return _Typing(
                    student: c.student(thinking),
                    text: c.phase == Phase.judging
                        ? '$name is making sense of your answer…'
                        : '$name is thinking…',
                  );
                }
                final line = lines[lines.length - 1 - (i - extra)];
                return _Bubble(
                  c: c,
                  line: line,
                  revealed: _revealed.contains(line),
                  onReveal: () => setState(() => _revealed.add(line)),
                );
              },
            ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.c, required this.line, required this.revealed, required this.onReveal});
  final ClassController c;
  final TranscriptLine line;
  final bool revealed;
  final VoidCallback onReveal;

  @override
  Widget build(BuildContext context) {
    final you = line.speaker == 'you';
    final s = you ? null : c.student(line.speaker);
    final Widget body;
    if (s != null && line.voiced && !c.captionsOn && !revealed) {
      body = Material(
        color: C.surface2,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onReveal,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.volume_up_outlined, size: 15, color: C.sky),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('${s.name} spoke', overflow: TextOverflow.ellipsis, style: sans(size: 13, color: C.subtle)),
                ),
                const SizedBox(width: 10),
                Text('Show', style: sans(size: 13, weight: FontWeight.w600, color: C.amber)),
              ],
            ),
          ),
        ),
      );
    } else {
      body = Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
        decoration: BoxDecoration(
          color: you ? C.amber.withValues(alpha: 0.15) : C.surface2,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(you ? 16 : 4),
            bottomRight: Radius.circular(you ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (s != null) Text(s.name, style: sans(size: 12, weight: FontWeight.w600, color: C.sky)),
            Text(line.text, style: sans(size: 14.5, height: 1.35)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: you ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (s != null) ...[Portrait(student: s, size: 26), const SizedBox(width: 6)],
          if (you) const SizedBox(width: 48),
          Flexible(child: body),
          if (!you) const SizedBox(width: 48),
        ],
      ),
    );
  }
}

/// "Dr. Iyer is thinking…": shown before a student says anything.
class _Typing extends StatelessWidget {
  const _Typing({required this.student, required this.text});
  final Student student;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Portrait(student: student, size: 26),
          const SizedBox(width: 6),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(16)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2, color: C.sky),
                  ),
                  const SizedBox(width: 8),
                  Flexible(child: Text(text, style: sans(size: 13, color: C.subtle))),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------- action area -- */

/// One line saying what's happening (or "Open for questions"), then the composer.
class _ActionArea extends StatelessWidget {
  const _ActionArea({
    required this.c,
    required this.input,
    required this.focus,
    required this.onSend,
    required this.onStop,
    required this.onRetry,
  });

  final ClassController c;
  final TextEditingController input;
  final FocusNode focus;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 50, child: _line()),
          _Composer(c: c, input: input, focus: focus, onSend: onSend, onStop: onStop, onRetry: onRetry),
        ],
      ),
    );
  }

  Widget _text(String t, {Color color = C.subtle}) =>
      Text(t, maxLines: 2, overflow: TextOverflow.ellipsis, style: sans(size: 13, color: color, height: 1.3));

  Widget _line() {
    String name(String? id) => c.student(id ?? c.students.first.id).name;
    final err = c.error;
    switch (c.phase) {
      case Phase.explaining:
        final interactive = c.style == ClassStyle.interactive;
        return Row(
          children: [
            Expanded(
              child: err != null
                  ? _text(err, color: C.coral)
                  : _text(c.notice ??
                      (interactive
                          ? 'Interactive: your audience asks after a point or two.'
                          : 'Presentation: questions wait till you open them.')),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 196,
              child: PillButton(
                label: 'Open for questions',
                icon: Icons.front_hand_outlined,
                filled: !interactive,
                height: 42,
                onPressed: c.explanation.isNotEmpty || c.hasUnsent ? c.openForQuestions : null,
              ),
            ),
          ],
        );
      case Phase.gathering:
        return const _Status(text: 'Hands are going up…', spinner: true);
      case Phase.hands:
        final next = c.nextHand;
        return _Status(
          text: next == null ? 'Every hand is down.' : '${name(next)} is next · tap a raised hand to pick someone else',
        );
      case Phase.asking:
        return _Status(text: '${name(c.active?.studentId)} is asking…');
      case Phase.answering:
        return Row(
          children: [
            Expanded(
              child: err != null
                  ? _text(err, color: C.coral)
                  : _text('Your turn: answer ${name(c.active?.studentId)}, then tap Send.'),
            ),
            TextButton(
              onPressed: c.skip,
              child: Text('Answer later', style: sans(size: 14, weight: FontWeight.w600, color: C.amber)),
            ),
          ],
        );
      case Phase.judging:
        return _Status(text: '${name(c.thinkingId)} is making sense of your answer…', spinner: true);
      case Phase.replying:
        return const SizedBox.shrink();
    }
  }
}

/* ---------------------------------------------------------------- composer -- */

/// Type, or record like a voice note. While recording: ✕ throws it away, ■ stops so
/// you can read it first, Send sends it. Nothing is sent until you tap Send.
class _Composer extends StatefulWidget {
  const _Composer({
    required this.c,
    required this.input,
    required this.focus,
    required this.onSend,
    required this.onStop,
    required this.onRetry,
  });

  final ClassController c;
  final TextEditingController input;
  final FocusNode focus;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onRetry;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _levels = <double>[];
  DateTime? _since;
  Timer? _tick;

  ClassController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.rec.addListener(_onSpeech);
    widget.input.addListener(_onText);
  }

  @override
  void dispose() {
    c.rec.removeListener(_onSpeech);
    widget.input.removeListener(_onText);
    _tick?.cancel();
    super.dispose();
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  void _onSpeech() {
    if (!mounted) return;
    if (c.rec.recording && _since == null) {
      _since = DateTime.now();
      _levels.clear();
      _tick = Timer.periodic(const Duration(milliseconds: 80), (_) {
        if (!mounted) return;
        setState(() {
          _levels.add(c.rec.level);
          if (_levels.length > 160) _levels.removeAt(0);
        });
      });
    } else if (!c.rec.recording && _since != null) {
      _since = null;
      _tick?.cancel();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final recording = c.rec.recording;
    final open = c.myTurn || c.phase == Phase.hands;
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: recording ? C.coral.withValues(alpha: 0.7) : C.borderStrong),
      ),
      child: recording
          ? _recording()
          : c.transcribing
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: C.amber)),
                    const SizedBox(width: 10),
                    Text('Turning your voice into text…', style: sans(size: 14, color: C.subtle)),
                  ],
                )
              : open
              ? _idle()
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.mic_none, size: 18, color: C.muted),
                    const SizedBox(width: 8),
                    Text('Mic paused while your audience talks', style: sans(size: 14, color: C.muted)),
                  ],
                ),
    );
  }

  Widget _recording() {
    final secs = _since == null ? 0 : DateTime.now().difference(_since!).inSeconds;
    return Row(
      children: [
        _CircleButton(icon: Icons.close, tooltip: 'Discard recording', onTap: c.cancelRecording),
        const SizedBox(width: 10),
        Container(width: 8, height: 8, decoration: const BoxDecoration(color: C.coral, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(clock(secs), style: mono(size: 13)),
        const SizedBox(width: 8),
        Expanded(child: SizedBox(height: 34, child: CustomPaint(painter: _WavePainter(List.of(_levels))))),
        const SizedBox(width: 8),
        _CircleButton(icon: Icons.stop_rounded, tooltip: 'Stop and read it first', onTap: widget.onStop),
        const SizedBox(width: 6),
        _SendButton(onTap: widget.onSend),
      ],
    );
  }

  Widget _idle() {
    final muted = c.muted && c.youMode == Mode.voice;
    final answering = c.phase == Phase.answering;
    final hasText = widget.input.text.trim().isNotEmpty;
    return Row(
      children: [
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: widget.input,
            focusNode: widget.focus,
            minLines: 1,
            maxLines: 3,
            style: sans(size: 15),
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => widget.onSend(),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: muted
                  ? 'Muted · tap the mic to talk'
                  : answering
                      ? 'Type your answer, or tap the mic'
                      : 'Type a point, or tap the mic',
              hintStyle: sans(size: 15, color: muted ? C.coral : C.muted),
            ),
          ),
        ),
        if (c.failedTake != null) ...[
          TextButton(
            onPressed: widget.onRetry,
            child: Text('Retry', style: sans(size: 14, weight: FontWeight.w700, color: C.amber)),
          ),
          const SizedBox(width: 2),
        ],
        _CircleButton(
          icon: muted ? Icons.mic_off : Icons.mic,
          tooltip: muted ? 'Unmute and record' : 'Record',
          size: 44,
          background: muted ? C.coral : C.amber.withValues(alpha: 0.16),
          foreground: muted ? Colors.white : C.amber,
          onTap: c.record,
        ),
        const SizedBox(width: 6),
        _SendButton(onTap: hasText ? widget.onSend : null),
      ],
    );
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 40,
    this.background = C.surface3,
    this.foreground = C.text,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          child: Material(
            color: background,
            shape: const CircleBorder(side: BorderSide(color: C.borderStrong)),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: size, height: size, child: Icon(icon, size: size * 0.5, color: foreground)),
            ),
          ),
        ),
      );
}

/// The one obvious way to send: amber, labelled.
class _SendButton extends StatelessWidget {
  const _SendButton({required this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF2A1700);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: 'Send',
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Material(
          color: C.amber,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Send', style: sans(size: 15, weight: FontWeight.w700, color: ink)),
                  const SizedBox(width: 4),
                  const Icon(Icons.arrow_upward_rounded, size: 18, color: ink),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A recorder's waveform: newest on the right, dots for silence.
class _WavePainter extends CustomPainter {
  _WavePainter(this.levels);
  final List<double> levels;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 4.0;
    final count = (size.width / step).floor();
    final bar = Paint()
      ..color = C.text.withValues(alpha: 0.8)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final dot = Paint()..color = C.muted;
    final mid = size.height / 2;
    for (var i = 0; i < count; i++) {
      final k = levels.length - count + i;
      final v = k >= 0 ? levels[k] : 0.0;
      final x = i * step + step / 2;
      if (v < 0.08) {
        canvas.drawCircle(Offset(x, mid), 1, dot);
      } else {
        final h = (v * size.height).clamp(4.0, size.height);
        canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), bar);
      }
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => true;
}

class _Status extends StatelessWidget {
  const _Status({required this.text, this.spinner = false});
  final String text;
  final bool spinner;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (spinner) ...[
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: C.sky)),
            const SizedBox(width: 10),
          ],
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(size: 14, color: C.subtle),
            ),
          ),
        ],
      );
}

/* -------------------------------------------------------------------- dock -- */

class _Dock extends StatelessWidget {
  const _Dock({required this.c, required this.onEnd});
  final ClassController c;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final hands = c.handQueue.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: C.surface2.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: C.borderStrong),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _DockButton(
              icon: Icons.call_end,
              label: 'End session',
              background: C.coral,
              foreground: Colors.white,
              size: 44,
              onTap: onEnd,
            ),
            _DockButton(
              icon: Icons.front_hand_outlined,
              label: 'Raised hands',
              dot: hands,
              size: 44,
              onTap: () => showHandQueueSheet(context, c),
            ),
            _DockButton(
              icon: Icons.more_vert,
              label: 'More options',
              size: 44,
              onTap: () => showCallOptions(context, c),
            ),
          ],
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.background = C.surface3,
    this.foreground = C.text,
    this.size = 48,
    this.dot = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color background;
  final Color foreground;
  final double size;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        enabled: onTap != null,
        child: GestureDetector(
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null ? 0.45 : 1,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(color: background, shape: BoxShape.circle),
                  child: Icon(icon, color: foreground, size: size * 0.46),
                ),
                if (dot)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(color: C.amber, shape: BoxShape.circle),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/* -------------------------------------------------------------- side panel -- */

/// Wide screens: raised hands, the live transcript and the topic, always in view.
class _SidePanel extends StatelessWidget {
  const _SidePanel({required this.c});
  final ClassController c;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: C.surface1,
      child: DefaultTabController(
        length: 2,
        child: Column(
          children: [
            TabBar(
              labelColor: C.amber,
              unselectedLabelColor: C.subtle,
              indicatorColor: C.amber,
              dividerColor: C.border,
              labelStyle: sans(size: 14, weight: FontWeight.w600),
              tabs: [
                Tab(text: 'Hands${c.openCount > 0 ? ' (${c.openCount})' : ''}'),
                const Tab(text: 'Topic'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [_hands(), _topic()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hands() {
    final queue = c.handQueue;
    if (queue.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            c.doubts.isEmpty
                ? 'Hands go up when your audience has questions.'
                : c.allClear
                    ? 'Every hand is down.'
                    : 'No hands up right now.',
            textAlign: TextAlign.center,
            style: sans(size: 14, color: C.subtle),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final id in queue)
          for (final (i, d) in c.openOf(id).indexed)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: C.surface2,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(
                  color: d.status == DoubtStatus.active ? C.amber : C.border,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Portrait(student: c.student(id), size: 28),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(c.student(id).name, style: sans(size: 14, weight: FontWeight.w600)),
                      ),
                      if (d.status == DoubtStatus.skipped)
                        Text('later', style: sans(size: 12, color: C.rose))
                      else
                        UrgencyChip(d.severity),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    i == 0 || d.status == DoubtStatus.active ? d.question : 'Another doubt waiting',
                    style: sans(size: 13.5, color: i == 0 ? C.text : C.muted, height: 1.35),
                  ),
                  if (i == 0 && (c.phase == Phase.hands || c.phase == Phase.explaining))
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: () => c.takeHand(id), child: const Text('Take')),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _topic() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(c.topic, style: sans(size: 17, weight: FontWeight.w600)),
          Text('${c.level.label} · ${c.language.label}', style: sans(size: 13, color: C.subtle)),
          const SizedBox(height: 16),
          Text('A FULL EXPLANATION COVERS', style: label(size: 11.5)),
          const SizedBox(height: 10),
          for (final k in c.concepts)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(k.name, style: sans(size: 14, weight: FontWeight.w600)),
                  Text(k.gist, style: sans(size: 13, color: C.subtle, height: 1.35)),
                ],
              ),
            ),
        ],
      );
}
