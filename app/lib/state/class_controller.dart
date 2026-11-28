import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/recorder.dart';
import '../services/voice.dart';
import 'app_state.dart';

enum Phase {
  /// The teacher is explaining. No hands go up.
  explaining,

  /// The class is reading the explanation and forming doubts.
  gathering,

  /// Hands are up, waiting for the teacher to take one.
  hands,

  /// A student is asking their doubt.
  asking,

  /// The teacher is answering.
  answering,

  /// The student is judging the answer.
  judging,

  /// The student, and anyone whose doubt was also cleared, is replying.
  replying,
}

/// What the report card needs once the class ends.
class ClassResult {
  ClassResult({
    required this.topic,
    required this.level,
    required this.language,
    required this.students,
    required this.doubts,
    required this.transcript,
    required this.note,
    required this.focus,
    required this.credits,
    required this.creditsLeft,
    required this.seconds,
  });

  final String topic;
  final Level level;
  final Lang language;
  final List<Student> students;
  final List<Doubt> doubts;
  final List<TranscriptLine> transcript;
  final String note;
  final String focus;
  final double credits;
  final double creditsLeft;
  final int seconds;

  int get cleared => doubts.where((d) => d.status.isCleared).length;
  bool get passed => doubts.isNotEmpty && cleared == doubts.length;
  Student student(String id) => students.firstWhere((s) => s.id == id, orElse: () => students.first);
}

/// Runs one class: explanation, hands, doubts, answers, follow-ups and the
/// moments when one answer clears somebody else's doubt too.
class ClassController extends ChangeNotifier {
  ClassController({
    required this.app,
    required this.topic,
    required this.concepts,
    required this.level,
    required this.language,
    required this.students,
    required this.youMode,
    required this.studentsMode,
    required this.style,
    bool startMuted = false,
  }) : startedAt = DateTime.now() {
    muted = startMuted;
    captionsOn = app.captions;
    api.session = sessionId;
    voice = Voice(api, _charged);
    rec.addListener(_onRec);
  }

  /* -------------------------------------------------------------- hello -- */

  String get _teacherName => app.user?.firstName ?? '';

  String get _hello {
    final n = _teacherName.isEmpty ? '' : ' $_teacherName';
    return switch (language) {
      Lang.en => "Hi$n! We're all here. Start whenever you're ready.",
      Lang.hi => 'नमस्ते$n! हम सब तैयार हैं, जब चाहें शुरू कीजिए।',
      Lang.hinglish => 'Hi$n! Hum sab ready hain, jab chahein shuru kijiye.',
    };
  }

  bool _greeted = false;

  /// One student says hello as the teacher joins.
  Future<void> greet() async {
    if (_greeted) return;
    _greeted = true;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (_disposed || phase != Phase.explaining || rec.recording || transcript.isNotEmpty) return;
    final s = students[DateTime.now().millisecond % students.length];
    await _say(s.id, _hello);
    await _micOnIfWanted();
  }

  /* ------------------------------------------------------ short phrases -- */

  /// Notes up to this many words get a quick check: small talk, "any questions?" in
  /// whatever words, or just part of the lesson. Longer notes are always lesson.
  static const _shortPhrase = 12;

  /// Interactive classes: once this many new words are in, the class asks about them.
  static const _roundWords = 40;

  bool _checking = false;

  /// A note the teacher sent while explaining. It stacks in the feed as its own point.
  void _point(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    notice = null;
    error = null;
    transcript.add(TranscriptLine('you', t));
    _notify();
    if (!_checking && wordCount(t) <= _shortPhrase && app.credits > 0) {
      unawaited(_checkPhrase(t));
    } else {
      _lesson(t);
      unawaited(_micOnIfWanted());
    }
  }

  /// Part of the explanation the class will ask about. In an interactive class,
  /// enough new explanation opens a round of questions by itself.
  void _lesson(String t, {bool mayOpen = true}) {
    explanation.add(t);
    _wordsSinceRound += wordCount(t);
    _notify();
    if (mayOpen) _roundWhenQuiet();
  }

  Timer? _roundTimer;

  /// Interactive classes: once enough new explanation is in, the class asks, but only
  /// when the teacher has sent what they said and paused. Never over unsent words.
  void _roundWhenQuiet() {
    if (style != ClassStyle.interactive || _wordsSinceRound < _roundWords || phase != Phase.explaining) return;
    _roundTimer?.cancel();
    _roundTimer = Timer.periodic(const Duration(milliseconds: 500), (t) {
      if (_disposed || phase != Phase.explaining || _opening) {
        t.cancel();
        return;
      }
      // Quiet: not recording, or recording for a while with nothing said yet.
      final quiet = !rec.recording || (!rec.heardVoice && rec.elapsed > const Duration(milliseconds: 2500));
      if (quiet && !_checking && !transcribing) {
        t.cancel();
        unawaited(_openRound(auto: true));
      }
    });
  }

  /// Asks what a short note was for, and reacts.
  Future<void> _checkPhrase(String phrase) async {
    final at = _epoch;
    _checking = true;
    var intent = 'lesson';
    var studentId = '';
    var reply = '';
    try {
      final r = await api.chat(
        topic: topic,
        language: language,
        teacherName: _teacherName,
        utterance: phrase,
        students: students,
      );
      _charged(r.charge);
      intent = r.intent;
      studentId = r.studentId;
      reply = r.reply;
    } catch (_) {
      // Treat it as part of the lesson: nothing is lost.
    } finally {
      _checking = false;
    }
    if (_disposed) return;
    // The teacher said something new while we were checking: this reaction is stale.
    final moved = at != _epoch || (rec.recording && rec.heardVoice);
    if (moved && intent != 'lesson') {
      if (intent == 'small_talk') return;
      intent = 'lesson';
    }
    if (phase == Phase.explaining && intent == 'questions') {
      await openForQuestions();
    } else if (phase == Phase.explaining && intent == 'small_talk') {
      // The mic pauses while the student talks, so it doesn't hear them.
      if (rec.recording) await _stopMic(commit: true);
      await _say(studentId, reply);
    } else {
      _lesson(phrase);
    }
    await _micOnIfWanted();
  }

  final AppState app;
  final String topic;
  final List<Concept> concepts;
  final Level level;
  final Lang language;
  final List<Student> students;
  final DateTime startedAt;
  final String sessionId = 'c${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  Api get api => app.api;
  /// The teacher's mic: records like a voice note, transcribed on Send.
  final Recorder rec = Recorder();
  late final Voice voice;

  Mode youMode;
  Mode studentsMode;

  Phase phase = Phase.explaining;
  final List<Doubt> doubts = [];
  final List<TranscriptLine> transcript = [];
  final List<String> explanation = [];

  String? activeId;
  String? speakingId;
  String? thinkingId;
  ({String speaker, String text})? caption;
  /// Students' words as text while they speak. Off by default: when on, the words
  /// appear as the voice starts, never before it.
  bool captionsOn = false;

  double creditsUsed = 0;
  String? error;

  /// Set once when the balance first drops to the low-balance line.
  bool lowBalanceNotice = false;

  /// Set when an action needs credits and there are none left.
  bool outOfCredits = false;

  bool _disposed = false;

  /// Interactive or presentation, chosen before joining.
  final ClassStyle style;

  /// Joined muted, or stopped the mic since: it won't turn on by itself.
  bool muted = false;

  /// A short line for the teacher, like "All clear. Carry on…".
  String? notice;

  Timer? _nextTimer;
  int _wordsSinceRound = 0;

  /* ------------------------------------------------------------ lookups -- */

  Student student(String id) => students.firstWhere((s) => s.id == id, orElse: () => students.first);

  Doubt? get active {
    final id = activeId;
    if (id == null) return null;
    for (final d in doubts) {
      if (d.id == id) return d;
    }
    return null;
  }

  List<Doubt> openOf(String studentId) =>
      doubts.where((d) => d.studentId == studentId && d.status.isOpen).toList();

  /// Students with a hand up, in the order the hands went up. Students whose
  /// only open doubts were skipped come after the rest.
  List<String> get handQueue {
    final ids = students.map((s) => s.id).where((id) => openOf(id).isNotEmpty).toList();
    DateTime first(String id) =>
        openOf(id).map((d) => d.raisedAt).reduce((a, b) => a.isBefore(b) ? a : b);
    bool onlySkipped(String id) => openOf(id).every((d) => d.status == DoubtStatus.skipped);
    ids.sort((a, b) {
      final s = (onlySkipped(a) ? 1 : 0) - (onlySkipped(b) ? 1 : 0);
      return s != 0 ? s : first(a).compareTo(first(b));
    });
    return ids;
  }

  int get openCount => doubts.where((d) => d.status.isOpen).length;

  /// The most urgent open doubt's severity for a student's hand badge.
  int severityOf(String studentId) =>
      openOf(studentId).fold(0, (m, d) => d.severity > m ? d.severity : m);

  bool get allClear => doubts.isNotEmpty && openCount == 0;

  /* ------------------------------------------------------------ credits -- */

  /// Records what the server charged for a call and the balance it reported.
  void _charged(Charge c) {
    creditsUsed += c.credits;
    app.setBalance(c.balance);
    if (app.lowBalance && !lowBalanceNotice) lowBalanceNotice = true;
    _notify();
  }

  /// Turns API failures into class state. Returns the message to show.
  String _handle(ApiException e) {
    if (e.kind == 'out_of_credits') {
      app.setBalance(0);
      outOfCredits = true;
    }
    return e.message;
  }

  bool _canSpend() {
    if (app.credits > 0) return true;
    outOfCredits = true;
    _notify();
    return false;
  }

  void dismissCreditNotices() {
    lowBalanceNotice = false;
    outOfCredits = false;
    _notify();
  }

  /* -------------------------------------------------------------- modes -- */

  Future<void> setYouMode(Mode m) async {
    if (m == youMode) return;
    if (m == Mode.text && rec.recording) await _stopMic(commit: phase == Phase.explaining);
    youMode = m;
    app.setYouMode(m);
    _notify();
    if (m == Mode.voice) {
      muted = false;
      await _micOnIfWanted();
    }
  }

  Future<void> setStudentsMode(Mode m) async {
    if (m == studentsMode) return;
    studentsMode = m;
    app.setStudentsMode(m);
    if (m == Mode.text) await voice.stop();
    _notify();
  }

  void toggleCaptions() {
    captionsOn = !captionsOn;
    app.setCaptions(captionsOn);
    _notify();
  }

  /* -------------------------------------------------------------- lines -- */

  Future<void> _say(String studentId, String text) async {
    if (text.trim().isEmpty) return;
    final s = student(studentId);
    // "Thinking…" first. The words show up as the voice starts, never before it.
    thinkingId = studentId;
    _notify();
    var shown = false;
    void show({required bool voiced}) {
      if (_disposed || shown) return;
      shown = true;
      if (thinkingId == studentId) thinkingId = null;
      transcript.add(TranscriptLine(studentId, text, voiced: voiced));
      caption = (speaker: s.name, text: text);
      speakingId = studentId;
      _notify();
    }

    if (studentsMode == Mode.voice && app.credits > 0) {
      await voice.speak(text, s, onStart: () => show(voiced: true));
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 450)); // typing…
    }
    if (_disposed) return;
    if (!shown) {
      show(voiced: false);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (_disposed) return;
    }
    if (thinkingId == studentId) thinkingId = null;
    speakingId = null;
    _notify();
  }

  /// Cuts off whoever is speaking.
  Future<void> interrupt() => voice.stop();

  void _prefetchHands() {
    if (studentsMode != Mode.voice || app.credits <= 0) return;
    for (final id in handQueue) {
      final d = _topOf(id);
      if (d != null) voice.prefetch(d.question, student(id));
    }
  }

  /* -------------------------------------------------------- microphone -- */

  void _onRec() {
    if (rec.error != null) error = rec.error;
    _notify();
  }

  /// Bumped each time the teacher sends something: anything the class was still
  /// preparing from before is dropped.
  int _epoch = 0;

  bool get listening => rec.recording;

  /// Recording, and something has been said that isn't sent yet.
  bool get hasUnsent => rec.recording && rec.heardVoice;

  /// The teacher's turn to talk: explaining, or answering a question.
  bool get myTurn => phase == Phase.explaining || phase == Phase.answering;

  /// In voice mode the mic turns on by itself on the teacher's turn, unless they
  /// stopped it.
  Future<void> _micOnIfWanted() async {
    if (_disposed || muted || youMode != Mode.voice || rec.recording || !myTurn || transcribing) return;
    error = null;
    await rec.start();
  }

  /* ------------------------------------------------------- transcription -- */

  /// A recording is being turned into text.
  bool transcribing = false;

  /// A recording that couldn't be turned into text, kept so it can be retried.
  Take? failedTake;

  /// Text for a recording, or null when transcription failed (the audio is kept).
  Future<String?> _transcribe(Take take) async {
    transcribing = true;
    error = null;
    _notify();
    try {
      final r = await api.transcribe(audio: take.bytes, mime: take.mime, language: language, topic: topic);
      _charged(r.charge);
      failedTake = null;
      return r.text.trim();
    } on ApiException catch (e) {
      failedTake = take;
      error = e.kind == 'out_of_credits' ? _handle(e) : "Couldn't turn your recording into text. Tap Retry.";
      return null;
    } catch (_) {
      failedTake = take;
      error = "Couldn't turn your recording into text. Tap Retry.";
      return null;
    } finally {
      transcribing = false;
      _notify();
    }
  }

  /// Retry: the kept recording's text, to put in the box.
  Future<String> retryTake() async {
    final take = failedTake;
    if (take == null) return '';
    return await _transcribe(take) ?? '';
  }

  /// The composer's mic: start recording.
  Future<void> record() async {
    if (rec.recording || transcribing) return;
    if (phase == Phase.hands) await keepExplaining();
    if (!myTurn) return;
    muted = false;
    error = null;
    await rec.start();
    _notify();
  }

  /// ✕: throws the recording away. The mic stays off until tapped.
  Future<void> cancelRecording() async {
    muted = true;
    await rec.cancel();
    _notify();
  }

  /// ■: stops recording and hands back its text, to read before sending.
  /// The mic stays off until tapped.
  Future<String> stopRecording() async {
    muted = true;
    final take = await rec.stop();
    if (take == null) return '';
    return await _transcribe(take) ?? '';
  }

  /// Send: what the teacher recorded and/or typed. Returns text to put back in the
  /// box when it can't be sent yet.
  Future<String?> send(String typed) async {
    _epoch++;
    var text = typed.trim();
    if (rec.recording) {
      final take = await rec.stop();
      if (take != null) {
        final spoken = await _transcribe(take);
        if (spoken == null) return text.isEmpty ? null : text; // kept for Retry
        text = [text, spoken].where((s) => s.isNotEmpty).join(' ');
      }
    }
    if (text.isEmpty) {
      await _micOnIfWanted();
      return null;
    }
    switch (phase) {
      case Phase.explaining:
        _point(text);
        return null;
      case Phase.answering:
        if (!isDontKnow(text) && text.length < 8) {
          error = 'Say a little more before sending.';
          _notify();
          return text;
        }
        await submitAnswer(text);
        return null;
      default:
        return text;
    }
  }

  /// Stops the mic. With [commit], what was said becomes part of the explanation.
  Future<void> _stopMic({required bool commit}) async {
    if (!commit) {
      await rec.cancel();
      return;
    }
    final take = await rec.stop();
    if (take == null) return;
    final text = await _transcribe(take);
    if (text != null && text.isNotEmpty) _addExplanation(text);
  }

  /// The rest of a recording that a round of questions cut off.
  void _addExplanation(String text) {
    transcript.add(TranscriptLine('you', text));
    _lesson(text, mayOpen: false);
  }

  /// A typed note.
  void addTypedExplanation(String text) => _point(text);

  /* --------------------------------------------------------- explaining -- */

  String get _sayMore => switch (language) {
        Lang.en => "Could you explain a bit more first? We don't have enough to ask about yet.",
        Lang.hi => 'थोड़ा और समझाइए ना, अभी पूछने लायक कुछ नहीं है।',
        Lang.hinglish => 'Thoda aur explain karo na, abhi poochne layak kuch nahi hai.',
      };

  /// "Open for questions", by button or by asking the class in any words.
  Future<void> openForQuestions() => _openRound(auto: false);

  bool _opening = false;

  Future<void> _openRound({required bool auto}) async {
    if (phase != Phase.explaining || _opening) return;
    _opening = true;
    try {
      await _round(auto: auto);
    } finally {
      _opening = false;
    }
  }

  Future<void> _round({required bool auto}) async {
    if (rec.recording) await _stopMic(commit: !auto || rec.heardVoice);
    final all = explanation.join('\n\n').trim();
    if (all.length < 40) {
      if (!auto) await _say(students.first.id, _sayMore);
      await _micOnIfWanted();
      return;
    }
    if (!_canSpend()) return;

    phase = Phase.gathering;
    error = null;
    notice = null;
    caption = null;
    _wordsSinceRound = 0;
    _notify();
    try {
      final res = await api.doubts(
        topic: topic,
        level: level,
        language: language,
        transcript: all,
        students: students,
        concepts: concepts,
        asked: doubts.map((d) => d.original).toList(),
        // Interactive rounds stay short: a doubt each at most, two hands in all.
        maxPerStudent: auto ? 1 : 3,
        style: style.name,
        auto: auto,
      );
      _charged(res.charge);
      if (_disposed) return;
      var raised = res.doubts;
      if (auto && raised.length > 2) {
        int sev(Map<String, Object?> d) => (d['severity'] as num?)?.toInt() ?? 1;
        raised = [...raised]..sort((a, b) => sev(b).compareTo(sev(a)));
        raised = raised.take(2).toList();
      }
      if (raised.isEmpty) {
        await _backToExplaining(auto ? null : 'Nobody has a question. Carry on, or end the session.');
        return;
      }

      // Hands go up one student at a time, in the order the class raised them.
      final order = <String>[];
      for (final d in raised) {
        final id = d['studentId'] as String;
        if (!order.contains(id)) order.add(id);
      }
      final now = DateTime.now();
      for (var i = 0; i < order.length; i++) {
        final raisedAt = now.add(Duration(milliseconds: i * 10));
        for (final raw in raised.where((d) => d['studentId'] == order[i])) {
          doubts.add(Doubt.fromJson(raw, raisedAt));
        }
        _notify();
        await Future<void>.delayed(const Duration(milliseconds: 320));
        if (_disposed) return;
      }
      _toHands();
    } on ApiException catch (e) {
      error = _handle(e);
      await _backToExplaining(null);
    }
  }

  /// Hands are up: the next one is taken after a short beat, unless the teacher taps
  /// someone else's hand first. With none left, back to explaining.
  void _toHands() {
    activeId = null;
    phase = Phase.hands;
    _notify();
    _prefetchHands();
    _nextTimer?.cancel();
    _nextTimer = Timer(const Duration(milliseconds: 1200), () {
      if (_disposed || phase != Phase.hands) return;
      final id = nextHand;
      if (id == null) {
        unawaited(_backToExplaining(_allClear));
      } else {
        unawaited(takeNext(id));
      }
    });
  }

  /// The next hand whose doubt hasn't been put off for later.
  String? get nextHand {
    for (final id in handQueue) {
      if (openOf(id).any((d) => d.status == DoubtStatus.open)) return id;
    }
    return null;
  }

  String get _allClear {
    final later = doubts.where((d) => d.status == DoubtStatus.skipped).length;
    return later == 0
        ? 'All clear. Carry on, or end the session.'
        : 'Carry on. $later put off for later: tap a raised hand to take it.';
  }

  Future<void> _backToExplaining(String? message) async {
    _nextTimer?.cancel();
    activeId = null;
    phase = Phase.explaining;
    notice = message;
    _notify();
    await _micOnIfWanted();
  }

  /// Back to explaining with hands still up; they're taken in the next round.
  Future<void> keepExplaining() async {
    if (phase != Phase.hands) return;
    await _backToExplaining(null);
  }

  /// Tapping a raised hand: take that student now, even mid-explanation.
  Future<void> takeHand(String studentId) async {
    if (openOf(studentId).isEmpty) return;
    if (phase == Phase.explaining) {
      if (rec.recording) await _stopMic(commit: rec.heardVoice);
      phase = Phase.hands;
    }
    await takeNext(studentId);
  }

  /* ------------------------------------------------------------- doubts -- */

  Doubt? _topOf(String studentId) {
    final open = openOf(studentId).where((d) => d.status == DoubtStatus.open);
    if (open.isNotEmpty) return open.first;
    final skipped = openOf(studentId).where((d) => d.status == DoubtStatus.skipped);
    return skipped.isNotEmpty ? skipped.first : null;
  }

  /// Takes the next hand, or a specific student's hand.
  Future<void> takeNext([String? studentId]) async {
    if (phase != Phase.hands) return;
    _nextTimer?.cancel();
    final id = studentId ?? nextHand ?? (handQueue.isEmpty ? null : handQueue.first);
    if (id == null) return;
    final d = _topOf(id);
    if (d == null) return;

    activeId = d.id;
    d.status = DoubtStatus.active;
    phase = Phase.asking;
    error = null;
    _notify();
    await _say(id, d.question);
    if (_disposed || activeId != d.id) return;
    _beginAnswer();
  }

  void _beginAnswer() {
    phase = Phase.answering;
    caption = null;
    _notify();
    unawaited(_micOnIfWanted());
  }

  /// "Later": the hand stays up.
  Future<void> skip() async {
    final d = active;
    if (d == null) return;
    await voice.stop();
    await rec.cancel();
    d.status = DoubtStatus.skipped;
    caption = null;
    _toHands();
  }

  String get _noWorries => switch (language) {
        Lang.en => "No worries, that's a good one to look up later.",
        Lang.hi => 'कोई बात नहीं, इसे बाद में देख लेना।',
        Lang.hinglish => 'Koi baat nahi, isko baad mein dekh lena.',
      };

  Future<void> submitAnswer([String? typed]) async {
    final d = active;
    if (d == null || phase != Phase.answering) return;
    final text = (typed ?? '').trim();

    // An honest "I don't know" isn't a wrong answer: no judging, no charge.
    if (isDontKnow(text)) {
      error = null;
      transcript.add(TranscriptLine('you', text));
      d.status = DoubtStatus.toLearn;
      d.gap = 'You said you didn\'t know this yet.';
      phase = Phase.replying;
      _notify();
      final s = student(d.studentId);
      transcript.add(TranscriptLine(s.id, _noWorries));
      caption = (speaker: s.name, text: _noWorries);
      speakingId = s.id;
      _notify();
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (_disposed) return;
      speakingId = null;
      _toHands();
      return;
    }

    if (text.length < 8) {
      error = 'Say a little more before sending.';
      _notify();
      return;
    }
    if (!_canSpend()) return;

    error = null;
    transcript.add(TranscriptLine('you', text));
    caption = (speaker: 'You', text: text);
    phase = Phase.judging;
    thinkingId = d.studentId;
    _notify();

    final others = doubts.where((o) => o.id != d.id && o.status.isOpen).toList();
    final JudgeResult r;
    try {
      r = await api.judge(
        topic: topic,
        level: level,
        language: language,
        student: student(d.studentId),
        students: students,
        doubt: d,
        answer: text,
        open: others,
      );
    } on ApiException catch (e) {
      error = _handle(e);
      thinkingId = null;
      phase = Phase.answering;
      _notify();
      unawaited(_micOnIfWanted());
      return;
    }
    _charged(r.charge);
    thinkingId = null;
    if (_disposed) return;

    final follow = r.followUp;
    if (r.resolved) {
      d.status = DoubtStatus.cleared;
      d.gap = '';
    } else if (follow == null) {
      d.status = DoubtStatus.didntLand;
      d.gap = r.gap;
    }

    final alsoCleared = <Doubt>[];
    for (final a in r.alsoCleared) {
      for (final o in others) {
        if (o.id == a.doubtId && o.status.isOpen) {
          o.status = DoubtStatus.clearedByOther;
          o.alsoLine = a.line;
          o.clearedByStudent = d.studentId;
          alsoCleared.add(o);
        }
      }
    }

    // Start generating every line we're about to need, in parallel.
    if (studentsMode == Mode.voice && app.credits > 0) {
      voice.prefetch(r.reply, student(d.studentId));
      for (final o in alsoCleared) {
        voice.prefetch(o.alsoLine, student(o.studentId));
      }
      if (follow != null) voice.prefetch(follow.question, student(d.studentId));
    }

    phase = Phase.replying;
    _notify();
    await _say(d.studentId, r.reply);
    for (final o in alsoCleared) {
      if (_disposed) return;
      await _say(o.studentId, o.alsoLine);
    }
    if (_disposed) return;

    if (follow != null) {
      // The same doubt narrows; it is still the same hand.
      d.question = follow.question;
      d.lookingFor = follow.lookingFor;
      d.depth += 1;
      d.gap = r.gap;
      phase = Phase.asking;
      _notify();
      await _say(d.studentId, d.question);
      if (_disposed) return;
      _beginAnswer();
      return;
    }

    _toHands();
  }

  /* ---------------------------------------------------------------- end -- */

  Future<ClassResult> end() async {
    _nextTimer?.cancel();
    _roundTimer?.cancel();
    await voice.stop();
    await rec.cancel();
    for (final d in doubts) {
      if (d.status == DoubtStatus.active) d.status = DoubtStatus.open;
    }

    var note = '';
    var focus = '';
    if (doubts.isNotEmpty && app.credits > 0) {
      try {
        final s = await api.summary(
          topic: topic,
          level: level,
          doubts: [
            for (final d in doubts)
              (
                student: student(d.studentId).name,
                question: d.original,
                status: d.status == DoubtStatus.open ? 'Never reached' : d.status.label,
                gap: d.gap,
              ),
          ],
        );
        _charged(s.charge);
        note = s.note;
        focus = s.focus;
      } catch (_) {}
    }

    final seconds = DateTime.now().difference(startedAt).inSeconds;
    final cleared = doubts.where((d) => d.status.isCleared).length;
    app.addRecord(SessionRecord(
      id: sessionId,
      topic: topic,
      level: level,
      language: language,
      at: startedAt,
      cleared: cleared,
      total: doubts.length,
      credits: creditsUsed,
      seconds: seconds,
    ));

    return ClassResult(
      topic: topic,
      level: level,
      language: language,
      students: students,
      doubts: List.of(doubts),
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
    // Topic checks before the next class aren't part of this one.
    if (api.session == sessionId) api.session = '';
    _nextTimer?.cancel();
    _roundTimer?.cancel();
    rec.removeListener(_onRec);
    rec.dispose();
    voice.dispose();
    super.dispose();
  }
}
