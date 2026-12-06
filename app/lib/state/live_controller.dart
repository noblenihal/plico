import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/board_frame.dart';
import '../services/live_audio.dart';
import 'app_state.dart';
import 'session.dart';
import 'workspace.dart';

enum LiveStatus { connecting, live, reconnecting, micBlocked, ended, failed }

/// The question on the card: who asked it and what it is.
class LiveQuestion {
  LiveQuestion(Map<String, Object?> j)
      : id = j['id'] as String? ?? '',
        panelistId = j['panelistId'] as String? ?? '',
        text = j['text'] as String? ?? '',
        boardKind = j['boardKind'] as String? ?? 'none',
        board = j['board'] as String? ?? '',
        practical = j['kind'] == 'practical',
        index = (j['index'] as num?)?.toInt() ?? 1,
        total = (j['total'] as num?)?.toInt();

  final String id;
  final String panelistId;
  final String text;
  final String boardKind;
  final String board;

  /// A practical question: the candidate does it (a role-play, numbers, a problem) rather than explains it.
  final bool practical;
  final int index;
  final int? total;
}

/// One live interview, as the app sees it. The server runs the interview; this
/// keeps the screen's state from its events: who's speaking, the question card,
/// captions, response time, cost, and the connection.
class LiveController extends ChangeNotifier {
  LiveController({required this.app, required this.setup, required this.micReady});

  final AppState app;
  final ClassSetup setup;

  /// The mic prompt started in the tap; resolves to "ok", "denied" or "missing".
  final Future<String> micReady;

  final workspace = Workspace();
  final startedAt = DateTime.now();
  late final double _creditsAtStart = app.credits;

  LiveStatus status = LiveStatus.connecting;
  String? error;

  /// Who holds the floor, and whether their voice is playing right now.
  String? floorId;
  bool playing = false;
  String? get speakingId => playing ? floorId : null;

  LiveQuestion? question;

  /// The current panel turn's words, for captions.
  String captionWho = '';
  String captionText = '';
  bool captions = true;
  bool translateCaptions = false;
  String englishCaption = '';
  Timer? _translationTimer;
  int _captionVersion = 0;
  String _originalPanelLine = '';
  String _panelSpeaker = '';
  String userCaption = '';
  String userEnglishCaption = '';
  bool _newUserTurn = true;
  Timer? _userTranslationTimer;

  /// The candidate's voice, as the app hears it.
  bool youSpeaking = false;
  final level = ValueNotifier<double>(0);
  bool muted = false;

  /// "We can't hear you": the mic delivers nothing.
  bool micSilent = false;

  /// The panel heard itself through the speakers once: suggest headphones, quietly.
  bool echoTip = false;

  /// From the end of the candidate's speech to the panel's first sound.
  int? latencyMs;
  double costInr = 0;

  /// Credits left, counting down as the interview uses them.
  double? creditsLeft;

  final transcript = <TranscriptLine>[];
  Map<String, Object?>? report;
  String endReason = '';

  bool _disposed = false;

  Student student(String id) =>
      setup.students.firstWhere((s) => s.id == id, orElse: () => setup.students.first);

  String _wsUrl() {
    const live = String.fromEnvironment('LIVE_BASE');
    final base = live.isNotEmpty ? live : app.api.base;
    return '${base.replaceFirst(RegExp(r'^http'), 'ws')}/api/live';
  }

  /// Connects once the mic answered. A blocked mic waits on the allow-the-mic screen.
  Future<void> start() async {
    workspace.addListener(_watchBoard);
    _boardTimer = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_syncBoard()));
    final mic = await micReady;
    if (_disposed) return;
    if (mic != 'ok') {
      status = LiveStatus.micBlocked;
      _notify();
      return;
    }
    final hello = jsonEncode({
      'type': 'hello',
      'token': app.api.token,
      'setup': {
        'role': setup.topic,
        if (setup.customerComplaint != null) 'customerComplaint': setup.customerComplaint,
        'level': setup.level.api,
        'language': setup.language.api,
        'round': setup.round.api,
        'practical': setup.practical,
        'candidateName': app.user?.firstName ?? '',
        if (setup.assignmentId != null) 'assignmentId': setup.assignmentId,
        'material': setup.prep.toApi(),
        'panel': [
          for (final s in setup.students) {...s.toApi(), 'voice': s.voice},
        ],
      },
    });
    LiveAudio.connect(_wsUrl(), hello, _onEvent);
  }

  /// After the candidate allowed the mic in the browser (needs a tap).
  Future<void> retryMic() async {
    final state = await LiveAudio.retryMic();
    if (_disposed) return;
    if (state == 'ok') {
      status = LiveStatus.connecting;
      _notify();
      final hello = jsonEncode({
        'type': 'hello',
        'token': app.api.token,
        'setup': {
          'role': setup.topic,
          if (setup.customerComplaint != null) 'customerComplaint': setup.customerComplaint,
          'level': setup.level.api,
          'language': setup.language.api,
          'round': setup.round.api,
          'practical': setup.practical,
          'candidateName': app.user?.firstName ?? '',
          if (setup.assignmentId != null) 'assignmentId': setup.assignmentId,
          'material': setup.prep.toApi(),
          'panel': [
            for (final s in setup.students) {...s.toApi(), 'voice': s.voice},
          ],
        },
      });
      LiveAudio.connect(_wsUrl(), hello, _onEvent);
    }
  }

  void _onEvent(String raw) {
    if (_disposed) return;
    final Map<String, Object?> m;
    try {
      m = (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return;
    }
    switch (m['type']) {
      case 'ready':
        status = LiveStatus.live;
        floorId = m['floor'] as String?;
      case 'status':
        status = m['status'] == 'reconnecting' ? LiveStatus.reconnecting : LiveStatus.live;
      case 'question':
        final q = m['question'];
        if (q is Map) {
          question = LiveQuestion(q.cast<String, Object?>());
          final board = question!.board.trim();
          if (board.isNotEmpty && question!.boardKind != 'none') {
            unawaited(workspace.panelWrites(
              who: student(question!.panelistId).name,
              asCode: question!.boardKind == 'code',
              text: board,
            ));
          }
        } else {
          question = null;
          if (m['clearBoard'] == true) workspace.clearAll();
        }
      case 'floor':
        floorId = m['panelistId'] as String?;
      case 'speaker':
        captionWho = m['panelistId'] as String? ?? '';
        _panelSpeaker = captionWho;
        _originalPanelLine = '';
        _newUserTurn = true;
        captionText = '';
        _queueTranslation();
      case 'caption':
        final who = m['who'] as String? ?? '';

        final part = m['text'] as String? ?? '';
        if (who == 'you') {
          userCaption = m['full'] == true || _newUserTurn ? part : userCaption + part;
          _newUserTurn = false;
          _queueUserTranslation();
        } else {
          captionWho = who;
          _panelSpeaker = who;
          _originalPanelLine = m['full'] == true ? part : _originalPanelLine + part;
          captionText = _originalPanelLine;
          _queueTranslation();
        }
      case 'turn_done':
      case 'interrupted':
        if (_originalPanelLine.trim().isNotEmpty) {
          transcript.add(TranscriptLine(_panelSpeaker, _originalPanelLine.trim(), voiced: true));
        }
      case 'local_playing':
        playing = m['on'] == true;
      case 'local_voice':
        youSpeaking = m['on'] == true;
      case 'local_level':
        level.value = (m['level'] as num?)?.toDouble() ?? 0;
        return; // no full rebuild for the meter
      case 'local_latency':
        final ms = (m['ms'] as num?)?.toInt();
        if (ms != null && ms > 0 && ms < 15000) latencyMs = ms;
      case 'local_mic':
        final state = m['state'];
        if (state == 'denied' || state == 'missing') {
          status = LiveStatus.micBlocked;
        }
        micSilent = state == 'silent';
      case 'echo':
        echoTip = true;
      case 'cost':
        costInr = (m['inr'] as num?)?.toDouble() ?? costInr;
        creditsLeft = (m['creditsLeft'] as num?)?.toDouble() ?? creditsLeft;
      case 'balance':
        app.setBalance((m['credits'] as num?)?.toDouble());
        creditsLeft = (m['credits'] as num?)?.toDouble() ?? creditsLeft;
      case 'error':
        if (m['fatal'] == true) {
          status = LiveStatus.failed;
          error = m['message'] as String? ?? 'The call dropped.';
        }
      case 'ended':
        status = LiveStatus.ended;
        endReason = m['reason'] as String? ?? '';
        final r = m['report'];
        if (r is Map) report = r.cast<String, Object?>();
        playing = false;
      default:
        return;
    }
    _notify();
  }

  /// No Done button: every 5 seconds, if the board changed, the panel gets the new
  /// board as context (it keeps the latest one), and the change counts as activity.
  Timer? _boardTimer;
  String _sentBoard = '';
  String _sentSketch = '';

  void _watchBoard() {}

  int _sentToolVersion = -1;

  Future<void> _syncBoard() async {
    if (status != LiveStatus.live || workspace.owner == BoardOwner.panel) return;
    // Excalidraw or draw.io: their own change counter, and a PNG straight from the tool.
    if (workspace.sketchTool != 'pad' && BoardFrame.supported) {
      final v = BoardFrame.version;
      if (v != _sentToolVersion) {
        _sentToolVersion = v;
        final png = await BoardFrame.exportPng();
        if (_disposed) return;
        if (png.isNotEmpty) {
          LiveAudio.send(jsonEncode({'type': 'board_update', 'text': 'Drawn in ${workspace.sketchTool == 'drawio' ? 'draw.io' : 'Excalidraw'}.', 'image': png}));
        }
      }
    }
    final sig = workspace.signature;
    if (sig == _sentBoard) return;
    final sketchChanged = workspace.sketchSignature != _sentSketch;
    _sentBoard = sig;
    _sentSketch = workspace.sketchSignature;
    final code = workspace.code.text.trim();
    final notes = workspace.notes.text.trim();
    String cap(String s) => s.length > 8000 ? s.substring(0, 8000) : s;
    final text = [
      if (code.isNotEmpty) 'Code (${workspace.language}):\n${cap(code)}',
      if (notes.isNotEmpty) 'Notes:\n${cap(notes)}',
    ].join('\n\n');
    final png = sketchChanged ? await workspace.sketchPng() : null;
    if (_disposed || (text.isEmpty && png == null && !sketchChanged)) return;
    LiveAudio.send(jsonEncode({
      'type': 'board_update',
      'text': text,
      if (png != null) 'image': base64Encode(png),
    }));
  }

  void toggleMute() {
    muted = !muted;
    LiveAudio.mute(muted);
    _notify();
  }

  void toggleCaptions() {
    captions = !captions;
    _queueTranslation();
    _queueUserTranslation();
    _notify();
  }

  void toggleEnglishTranslation() {
    translateCaptions = !translateCaptions;
    if (translateCaptions) captions = true;
    _queueTranslation();
    _queueUserTranslation();
    _notify();
  }

  void _queueUserTranslation() {
    _userTranslationTimer?.cancel();
    userEnglishCaption = '';
    final original = userCaption;
    if (!captions || !translateCaptions || original.trim().isEmpty) return;
    _userTranslationTimer = Timer(const Duration(milliseconds: 450), () async {
      try {
        final english = await app.api.englishCaption(original);
        if (_disposed || !captions || !translateCaptions || userCaption != original) return;
        userEnglishCaption = english;
        _notify();
      } on Exception {
        // Keep the recognised words visible when translation is unavailable.
      }
    });
  }

  void _queueTranslation() {
    _translationTimer?.cancel();
    final version = ++_captionVersion;
    englishCaption = '';
    final original = captionText.trim();
    if (!captions || !translateCaptions || original.isEmpty) return;
    _translationTimer = Timer(const Duration(milliseconds: 450), () async {
      try {
        final english = await app.api.englishCaption(original);
        if (_disposed || version != _captionVersion) return;
        englishCaption = english;
        _notify();
      } on Exception {
        // Keep the original caption visible if translation is unavailable.
      }
    });
  }

  /// "Skip question" on the card: the same as saying it.
  void skip() {
    if (question == null) return;
    question = null;
    workspace.clearAll();
    LiveAudio.send(jsonEncode({'type': 'skip'}));
    _notify();
  }

  /// Ends the call; the server answers with the report data ('ended').
  void end() => LiveAudio.end();

  /// Every question asked and how it ended, in the report's shape.
  List<Doubt> get doubts {
    final qs = (report?['questions'] as List?)?.cast<Map>() ?? const [];
    return [
      for (final q in qs)
        Doubt(
          id: q['id'] as String? ?? '',
          studentId: q['panelistId'] as String? ?? setup.students.first.id,
          question: q['text'] as String? ?? '',
          lookingFor: q['lookingFor'] as String? ?? '',
          conceptId: '',
          severity: 1,
          raisedAt: startedAt,
        )
          ..status = switch (q['status']) {
            'answered' => DoubtStatus.cleared,
            'partly' => DoubtStatus.didntLand,
            'skipped' => DoubtStatus.skipped,
            'to_learn' => DoubtStatus.toLearn,
            _ => DoubtStatus.open,
          }
          ..gap = q['status'] == 'partly' || q['status'] == 'to_learn' ? (q['note'] as String? ?? '') : '',
    ];
  }

  double get creditsUsed => (_creditsAtStart - app.credits).clamp(0, double.infinity).toDouble();

  /// The report, with coaching notes only when asked for (one short AI call).
  Future<ClassResult> result({required bool coaching}) async {
    final ds = doubts;
    var note = '';
    var focus = '';
    if (coaching && ds.isNotEmpty && app.credits > 0) {
      try {
        final s = await app.api.summary(
          topic: setup.topic,
          level: setup.level,
          doubts: [
            for (final d in ds)
              (
                student: student(d.studentId).name,
                question: d.original,
                status: d.status == DoubtStatus.open ? 'Never reached' : d.status.label,
                gap: d.gap,
              ),
          ],
        );
        app.setBalance(s.charge.balance);
        note = s.note;
        focus = s.focus;
      } catch (_) {}
    }
    final seconds = DateTime.now().difference(startedAt).inSeconds;
    app.addRecord(SessionRecord(
      id: report?['interviewId'] as String? ?? startedAt.toIso8601String(),
      topic: setup.topic,
      customerComplaint: setup.customerComplaint,
      level: setup.level,
      language: setup.language,
      at: startedAt,
      cleared: ds.where((d) => d.status.isCleared).length,
      total: ds.length,
      credits: creditsUsed,
      seconds: seconds,
    ));
    return ClassResult(
      topic: setup.topic,
      level: setup.level,
      language: setup.language,
      students: setup.students,
      doubts: ds,
      transcript: List.of(transcript),
      note: note,
      focus: focus,
      credits: creditsUsed,
      creditsLeft: app.credits,
      seconds: seconds,
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _boardTimer?.cancel();
    workspace.removeListener(_watchBoard);
    LiveAudio.stop();
    _userTranslationTimer?.cancel();
    _translationTimer?.cancel();
    workspace.dispose();
    level.dispose();
    super.dispose();
  }
}
