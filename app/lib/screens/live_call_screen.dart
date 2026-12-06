import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/live_audio.dart';
import '../state/app_state.dart';
import '../state/live_controller.dart';
import '../state/session.dart';
import '../state/workspace.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/sheets.dart';
import '../widgets/tiles.dart';
import '../widgets/workspace_panel.dart';
import 'live_end_screen.dart';

/// Starts a live interview from a tap. The mic prompt and audio unlock happen
/// here, synchronously, before any await: browsers only allow them inside the
/// user's gesture. Live interviews run in the browser.
Future<void> startLiveInterview(BuildContext context, AppState app, ClassSetup setup, {bool replace = false}) async {
  if (!LiveAudio.supported) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('To take a practice call, open plico.live/app in Chrome or Edge on a laptop.')),
    );
    return;
  }
  final micReady = LiveAudio.prime();
  final controller = LiveController(app: app, setup: setup, micReady: micReady);
  final route = MaterialPageRoute<void>(
    builder: (_) => LiveCallScreen(controller: controller),
  );
  final nav = Navigator.of(context);
  await (replace ? nav.pushReplacement(route) : nav.push(route));
  // The call has ended: it now shows in Recent interviews and Reports.
  unawaited(app.loadInterviews());
}

/// The live interview: the panel is there, the candidate talks. Nothing to press
/// to answer. The only sounds are voices.
class LiveCallScreen extends StatefulWidget {
  const LiveCallScreen({super.key, required this.controller});
  final LiveController controller;

  @override
  State<LiveCallScreen> createState() => _LiveCallScreenState();
}

class _LiveCallScreenState extends State<LiveCallScreen> {
  LiveController get c => widget.controller;
  bool _board = false;
  bool _sheetOpen = false;
  bool _ending = false;
  bool _offeredReport = false;
  bool _finishing = false;
  bool _echoTipClosed = false;

  @override
  void initState() {
    super.initState();
    // Notices (like "your report is ready") wait until the call is over.
    c.app.inCall = true;
    c.addListener(_watch);
    c.workspace.addListener(_watchBoard);
    if (!c.setup.isCustomerCall && c.setup.round.board != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && isWide(context)) setState(() => _board = true);
      });
    }
    unawaited(c.start());
  }

  @override
  void dispose() {
    c.app.inCall = false;
    c.removeListener(_watch);
    c.workspace.removeListener(_watchBoard);
    c.dispose();
    super.dispose();
  }

  /// The panel finished the interview: offer the report.
  void _watch() {
    if (!mounted || _offeredReport || c.status != LiveStatus.ended) return;
    _offeredReport = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
  }

  /// A panelist put a problem on the board: show it.
  void _watchBoard() {
    if (!mounted || c.setup.isCustomerCall || c.workspace.owner != BoardOwner.panel) return;
    if (isWide(context) ? _board : _sheetOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toggleBoard(context);
    });
  }

  Future<void> _toggleBoard(BuildContext context) async {
    if (isWide(context)) {
      setState(() => _board = !_board);
      return;
    }
    if (_sheetOpen) return;
    _sheetOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.surface1,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.86,
        child: WorkspacePanel(ws: c.workspace, onClose: () => Navigator.pop(ctx)),
      ),
    );
    _sheetOpen = false;
  }

  /// End: the server closes the interview and sends back every question.
  Future<void> _end() async {
    if (_ending) return;
    if (c.status != LiveStatus.live && c.status != LiveStatus.reconnecting) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _ending = true);
    // The server's "ended" reply must not start a second report flow.
    _offeredReport = true;
    // Wait for the server's summary of the questions; give up quietly after a few seconds.
    final done = Completer<void>();
    void check() {
      if (c.status == LiveStatus.ended && !done.isCompleted) done.complete();
    }

    c.addListener(check);
    c.end();
    await done.future.timeout(const Duration(seconds: 6), onTimeout: () {});
    c.removeListener(check);
    if (mounted) await _finish();
  }

  /// Once per call: the call is over, so show the end screen, where the
  /// candidate decides whether to get the report.
  Future<void> _finish() async {
    if (!mounted || _finishing) return;
    _finishing = true;
    final interviewId = c.report?['interviewId'] as String?;
    final asked = c.doubts.length;
    final duration = DateTime.now().difference(c.startedAt);
    final panelEnded = c.endReason == 'finished';
    await c.result(coaching: false); // history only; the report comes from the recording
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => LiveEndScreen(
        interviewId: interviewId,
        setup: c.setup,
        duration: duration,
        questions: asked,
        panelEnded: panelEnded,
        customerHungUp: c.endReason == 'customer_hung_up',
      ),
    ));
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
                if (c.status == LiveStatus.micBlocked) Positioned.fill(child: _MicBlocked(c: c)),
                if (c.status == LiveStatus.failed) Positioned.fill(child: _Failed(message: c.error ?? '')),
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
                            Text('Wrapping up…', style: sans(size: 15)),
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

  Widget _layout(BuildContext context) {
    final wide = isWide(context);
    final stage = Column(
      children: [
        Expanded(child: LayoutBuilder(builder: (context, box) {
          final columns = c.setup.students.length == 1 || box.maxWidth < 700 ? 2 : 3;
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _Header(c: c),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * 0.58),
                  child: _Grid(c: c, columns: columns),
                ),
                MaxWidth(width: 820, child: _QuestionCard(c: c)),
                MaxWidth(width: 820, child: _Caption(c: c)),
                MaxWidth(width: 820, child: _Notices(c: c, echoTip: c.echoTip && !_echoTipClosed,
                    onCloseEcho: () => setState(() => _echoTipClosed = true))),
              ]),
            ),
          );
        })),
        MaxWidth(
          width: 420,
          child: _Dock(c: c, onEnd: _end, onBoard: () => _toggleBoard(context), boardOpen: _board),
        ),
      ],
    );
    if (!wide || !_board) return stage;
    return Row(
      children: [
        Expanded(child: stage),
        const VerticalDivider(width: 1, color: C.border),
        SizedBox(width: (MediaQuery.sizeOf(context).width * 0.44).clamp(0, 540), child: WorkspacePanel(ws: c.workspace, onClose: () => setState(() => _board = false))),
      ],
    );
  }
}

/* ------------------------------------------------------------------ header -- */

class _Header extends StatelessWidget {
  const _Header({required this.c});
  final LiveController c;

  @override
  Widget build(BuildContext context) {
    final latency = c.latencyMs;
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
                        c.setup.title,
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
                Text(
                  switch (c.status) {
                    LiveStatus.connecting => 'Connecting your call…',
                    LiveStatus.reconnecting => 'Reconnecting…',
                    _ => [
                        'Live · recorded for your report',
                        if (latency != null) 'response ${(latency / 1000).toStringAsFixed(1)} s',
                        '${(c.creditsLeft ?? c.app.credits).toStringAsFixed(1)} credits left',
                      ].join(' · '),
                  },
                  style: mono(size: 12.5, color: c.status == LiveStatus.reconnecting ? C.amber : C.sky),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: c.captions ? 'Hide captions' : 'Show captions',
            icon: Icon(c.captions ? Icons.closed_caption : Icons.closed_caption_off_outlined),
            onPressed: c.toggleCaptions,
          ),
          IconButton(
            tooltip: c.translateCaptions ? 'Turn off English translation' : 'Translate captions to English',
            isSelected: c.translateCaptions,
            color: c.translateCaptions ? C.sky : C.subtle,
            icon: const Icon(Icons.translate),
            onPressed: c.toggleEnglishTranslation,
          ),
          IconButton(
            tooltip: 'Transcript',
            icon: const Icon(Icons.subject),
            onPressed: () => showTranscriptSheet(
              context,
              lines: c.transcript,
              students: c.setup.students,
              startedAt: c.startedAt,
            ),
          ),
        ],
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
  late final Timer _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = DateTime.now().difference(widget.since);
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return Text('$m:$s', style: mono(size: 13, color: C.subtle));
  }
}

/* -------------------------------------------------------------------- grid -- */

class _Grid extends StatelessWidget {
  const _Grid({required this.c, required this.columns});
  final LiveController c;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      for (final s in c.setup.students)
        StudentTile(
          student: s,
          speaking: c.speakingId == s.id,
          thinking: false,
          active: c.question?.panelistId == s.id,
          handCount: 0,
          severity: 0,
          onlySkipped: false,
          satisfied: false,
          textMode: false,
          onTap: null,
        ),
      ValueListenableBuilder<double>(
        valueListenable: c.level,
        builder: (context, level, _) => YouTile(
          listening: c.youSpeaking && !c.muted,
          level: c.muted ? 0 : level,
          textMode: false,
          muted: c.muted,
          displayName: c.setup.isCustomerCall ? 'You · Support agent' : 'You · Candidate',
          picture: c.app.user?.picture ?? '',
        ),
      ),
    ];
    final rows = <List<Widget>>[];
    for (var i = 0; i < tiles.length; i += columns) {
      rows.add(tiles.sublist(i, i + columns > tiles.length ? tiles.length : i + columns));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          const gap = 8.0, ratio = 16 / 9;
          var tileW = (box.maxWidth - gap * (columns - 1)) / columns;
          var tileH = tileW / ratio;
          if (box.hasBoundedHeight) {
            final maxH = (box.maxHeight - gap * (rows.length - 1)) / rows.length;
            if (tileH > maxH) {
              tileH = maxH;
              tileW = tileH * ratio;
            }
          }
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (r, row) in rows.indexed) ...[
                  if (r > 0) const SizedBox(height: gap),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, t) in row.indexed) ...[
                        if (i > 0) const SizedBox(width: gap),
                        SizedBox(width: tileW, height: tileH, child: t),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/* ---------------------------------------------------------- question card -- */

/// The question in play, and who asked it. It clears when the question closes,
/// and for good when the candidate skips it.
class _QuestionCard extends StatelessWidget {
  const _QuestionCard({required this.c});
  final LiveController c;

  @override
  Widget build(BuildContext context) {
    final q = c.question;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: q == null
          ? const SizedBox(key: ValueKey('none'), height: 8)
          : Padding(
              key: ValueKey(q.id),
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                decoration: BoxDecoration(
                  color: C.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: C.border),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Flexible(
                              child: Text(
                                c.setup.isCustomerCall
                                    ? 'Customer’s concern'
                                    : q.id == 'q0'
                                    ? 'Introduction · ${c.student(q.panelistId).name}'
                                    : 'Question ${q.index}${q.total == null ? '' : ' of ${q.total}'} · ${c.student(q.panelistId).name}',
                                style: label(size: 12.5),
                              ),
                            ),
                            if (q.practical && !c.setup.isCustomerCall) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(color: C.amber.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(999)),
                                child: Text('Practical', style: sans(size: 12, weight: FontWeight.w600, color: C.amberLight)),
                              ),
                            ],
                          ]),
                          const SizedBox(height: 4),
                          Text(q.text, style: sans(size: 16, height: 1.35)),
                        ],
                      ),
                    ),
                    if (q.id != 'q0' && !c.setup.isCustomerCall)
                      TextButton(
                        onPressed: c.skip,
                        child: Text('Skip question', style: sans(size: 13.5, weight: FontWeight.w600, color: C.amber)),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

/* ---------------------------------------------------------------- caption -- */

class _Caption extends StatelessWidget {
  const _Caption({required this.c});
  final LiveController c;

  @override
  Widget build(BuildContext context) {
    if (!c.captions) return const SizedBox.shrink();
    Widget line(String speaker, String words, String english) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 54),
          child: SingleChildScrollView(reverse: true, child: Text.rich(TextSpan(children: [
            TextSpan(text: '$speaker  ', style: sans(size: 13.5, weight: FontWeight.w600, color: C.text)),
            TextSpan(text: words, style: sans(size: 13.5, color: C.subtle)),
          ]))),
        ),
        if (c.translateCaptions && english.isNotEmpty)
          Text(english, maxLines: 2, overflow: TextOverflow.ellipsis, style: sans(size: 13.5, color: C.text)),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (c.captionText.isNotEmpty && c.captionWho.isNotEmpty)
          line(c.student(c.captionWho).name, c.captionText, c.englishCaption),
        if (c.userCaption.isNotEmpty)
          line('You', c.userCaption, c.userEnglishCaption),
      ]),
    );
  }
}

/* ---------------------------------------------------------------- notices -- */

/// Quiet, one-line notices. Nothing pops up; nothing makes a sound.
class _Notices extends StatelessWidget {
  const _Notices({required this.c, required this.echoTip, required this.onCloseEcho});
  final LiveController c;
  final bool echoTip;
  final VoidCallback onCloseEcho;

  @override
  Widget build(BuildContext context) {
    final String? line = c.muted
        ? "You're muted. Unmute to speak."
        : c.micSilent
            ? "We can't hear you. Check that your microphone is connected."
            : null;
    if (line == null && !echoTip) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 12, 2),
      child: Row(
        children: [
          Icon(line != null ? Icons.mic_off_outlined : Icons.headphones_outlined, size: 16, color: C.subtle),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              line ?? 'Headphones give a clearer call.',
              style: sans(size: 13, color: C.subtle),
            ),
          ),
          if (line == null)
            IconButton(
              tooltip: 'Dismiss',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, color: C.subtle),
              onPressed: onCloseEcho,
            ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------- dock -- */

class _Dock extends StatelessWidget {
  const _Dock({required this.c, required this.onEnd, required this.onBoard, required this.boardOpen});
  final LiveController c;
  final VoidCallback onEnd;
  final VoidCallback onBoard;
  final bool boardOpen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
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
              icon: c.muted ? Icons.mic_off : Icons.mic_none,
              label: c.muted ? 'Unmute' : 'Mute',
              background: c.muted ? C.rose : C.surface3,
              onTap: c.toggleMute,
            ),
            if (!c.setup.isCustomerCall) _DockButton(
              icon: boardOpen ? Icons.draw : Icons.draw_outlined,
              label: boardOpen ? 'Hide the workspace' : 'Workspace: sketch, code and notes',
              dot: c.workspace.owner == BoardOwner.panel,
              onTap: onBoard,
            ),
            _DockButton(icon: Icons.call_end, label: 'End call', background: C.coral, onTap: onEnd),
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
    this.dot = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color background;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    const size = 46.0;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(color: background, shape: BoxShape.circle),
                child: Icon(icon, color: C.text, size: size * 0.46),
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
    );
  }
}

/* --------------------------------------------------------------- overlays -- */

/// No mic, no interview: one calm screen that says how to allow it.
class _MicBlocked extends StatelessWidget {
  const _MicBlocked({required this.c});
  final LiveController c;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: C.canvas,
      child: Center(
        child: MaxWidth(
          width: 460,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.mic_off_outlined, size: 32, color: C.amber),
                const SizedBox(height: 14),
                Text('Plico needs your microphone', style: sans(size: 22, weight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                  'Allow the microphone for this site, then tap Try again.',
                  style: sans(size: 15, color: C.subtle, height: 1.45),
                ),
                const SizedBox(height: 16),
                for (final (i, step) in const [
                  'Click the lock icon next to the web address.',
                  'Turn on Microphone.',
                  'Come back here and tap Try again.',
                ].indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('${i + 1}. $step', style: sans(size: 15, height: 1.4)),
                  ),
                const SizedBox(height: 18),
                PillButton(label: 'Try again', color: C.amberLight, onPressed: c.retryMic),
                const SizedBox(height: 8),
                Center(child: TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Back'))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xE6090D16),
      child: Center(
        child: MaxWidth(
          width: 420,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message.isEmpty ? 'The call dropped.' : message,
                    textAlign: TextAlign.center, style: sans(size: 17, height: 1.4)),
                const SizedBox(height: 16),
                PillButton(label: 'Back to home', color: C.amberLight, onPressed: () => Navigator.of(context).pop()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
