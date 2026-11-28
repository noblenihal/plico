import 'package:classclass/cast.dart';
import 'package:classclass/models.dart';
import 'package:classclass/services/api.dart';
import 'package:classclass/state/app_state.dart';
import 'package:classclass/state/class_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A server stand-in with scripted answers and a balance it charges against.
class FakeApi extends Api {
  FakeApi() : super(base: 'http://fake');

  final judgements = <JudgeResult>[];
  final judged = <String>[];
  List<String> lastAsked = [];
  double balance = 20;

  Charge charge(double credits) {
    balance -= credits;
    return (credits: credits, balance: balance);
  }

  UserProfile get profile => UserProfile(
        id: 'dev:t@test',
        email: 't@test',
        name: 'Test Teacher',
        picture: '',
        credits: balance,
        referralCode: 'ABC234',
        referred: false,
        canApplyReferral: true,
        referrals: 0,
        referralEarned: 0,
      );

  @override
  Future<ServerConfig> config() async =>
      ServerConfig(const CreditConfig(), const AuthConfig(dev: true), false, const []);

  @override
  Future<SignInResult> signInDev(String email, String name, {String? referralCode}) async =>
      SignInResult('token', true, const [(kind: 'signup_bonus', credits: 10.0)], profile);

  @override
  Future<UserProfile> me() async => profile;

  final chatted = <String>[];

  /// Stands in for the model: the real wording is the server's job, this tests the flow.
  @override
  Future<({String intent, String studentId, String reply, Charge charge})> chat({
    required String topic,
    required Lang language,
    required String teacherName,
    required String utterance,
    required List<Student> students,
  }) async {
    chatted.add(utterance);
    final u = utterance.toLowerCase();
    if (u.contains('audible')) {
      return (intent: 'small_talk', studentId: 'riya', reply: 'Yes, loud and clear! Shall we start?', charge: charge(0.05));
    }
    if (u.contains('doubt') || u.contains('ask')) {
      return (intent: 'questions', studentId: '', reply: '', charge: charge(0.05));
    }
    return (intent: 'lesson', studentId: '', reply: '', charge: charge(0.05));
  }

  @override
  Future<({List<Map<String, Object?>> doubts, Charge charge})> doubts({
    required String topic,
    required Level level,
    required Lang language,
    required String transcript,
    required List<Student> students,
    required List<Concept> concepts,
    required List<String> asked,
    int maxPerStudent = 3,
    String style = '',
    bool auto = false,
  }) async {
    if (balance <= 0) throw ApiException("You're out of credits.", kind: 'out_of_credits');
    lastAsked = asked;
    Map<String, Object?> d(String id, String student, String q, int sev) =>
        {'id': id, 'studentId': student, 'question': q, 'lookingFor': 'x', 'conceptId': 'c1', 'severity': sev};
    return (
      doubts: [
        d('k1', 'kiara', 'So the sun boils the water, right?', 3),
        d('i1', 'iyer', 'How do clothes dry at night?', 2),
        d('i2', 'iyer', 'Does it work in a closed room?', 1),
      ],
      charge: charge(0.6),
    );
  }

  @override
  Future<JudgeResult> judge({
    required String topic,
    required Level level,
    required Lang language,
    required Student student,
    required List<Student> students,
    required Doubt doubt,
    required String answer,
    required List<Doubt> open,
  }) async {
    judged.add(doubt.id);
    final j = judgements.removeAt(0);
    return JudgeResult(
      resolved: j.resolved,
      reply: j.reply,
      gap: j.gap,
      followUp: j.followUp,
      alsoCleared: j.alsoCleared,
      charge: charge(0.3),
    );
  }

  @override
  Future<({String note, String focus, Charge charge})> summary({
    required String topic,
    required Level level,
    required List<({String student, String question, String status, String gap})> doubts,
  }) async =>
      (note: 'Good class.', focus: 'Boiling vs evaporation.', charge: charge(0.2));
}

JudgeResult verdict({
  bool resolved = false,
  FollowUp? followUp,
  List<({String doubtId, String line})> also = const [],
}) =>
    JudgeResult(
      resolved: resolved,
      reply: resolved ? 'Got it!' : 'Still confused.',
      gap: resolved ? '' : 'Missing the key idea.',
      followUp: followUp,
      alsoCleared: also,
      charge: (credits: 0, balance: null),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('models', () {
    test('credits show to one decimal, whole numbers without one', () {
      expect(fmtCredits(10), '10');
      expect(fmtCredits(19.67), '19.7');
      expect(fmtCredits(0.33), '0.3');
      expect(fmtCredits(0.04), '0');
      const cc = CreditConfig();
      expect(cc.estimate(studentVoices: true), greaterThan(cc.estimate(studentVoices: false)));
    });

    test('students survive a save and load', () {
      final s = defaultCast.first.copyWith(strictness: Strictness.tough, language: Lang.hi);
      final back = Student.fromJson(s.toJson());
      expect(back.name, s.name);
      expect(back.strictness, Strictness.tough);
      expect(back.language, Lang.hi);
      expect(back.toApi()['language'], 'hi');
      expect(defaultCast.first.copyWith(clearLanguage: true).toApi().containsKey('language'), isFalse);
    });

    test('Hinglish is heard in Roman script, Hindi in Devanagari', () {
      expect(Lang.hinglish.locale, 'en_IN');
      expect(Lang.hi.locale, 'hi_IN');
    });
  });

  group('a class', () {
    late FakeApi api;
    late AppState app;
    late ClassController c;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      api = FakeApi();
      app = AppState(api);
      await app.load();
      await app.signInDev('t@test', 'Test Teacher');
      c = ClassController(
        app: app,
        topic: 'Why clothes dry',
        concepts: const [Concept(id: 'c1', name: 'Evaporation', gist: '')],
        level: Level.basic,
        language: Lang.en,
        students: defaultCast,
        youMode: Mode.text,
        studentsMode: Mode.text,
        style: ClassStyle.presentation,
      );
    });

    tearDown(() => c.dispose());

    test('a too-short explanation gets "say more", not hands', () async {
      c.addTypedExplanation('It dries.');
      await pumpEventQueue();
      expect(c.explanation, ['It dries.'], reason: 'a short phrase that is lesson stays lesson');
      await c.openForQuestions();
      expect(c.phase, Phase.explaining);
      expect(c.doubts, isEmpty);
      expect(app.credits, closeTo(19.95, 1e-9), reason: 'only the quick phrase check was charged');
    });

    test('small talk gets one student\'s reply and is not part of the explanation', () async {
      c.addTypedExplanation('Am I audible? How is everyone?');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(c.explanation, isEmpty);
      expect(c.phase, Phase.explaining);
      expect(c.transcript.map((l) => l.speaker), ['you', 'riya']);
      expect(c.transcript.last.text, 'Yes, loud and clear! Shall we start?');
      expect(c.caption?.text, 'Yes, loud and clear! Shall we start?', reason: 'the reply shows as text');
    });

    test('a student shows as thinking before their words appear', () async {
      c.addTypedExplanation('Am I audible? How is everyone?');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.thinkingId, 'riya');
      expect(c.transcript.where((l) => l.speaker == 'riya'), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(c.thinkingId, isNull);
      expect(c.transcript.last.speaker, 'riya');
    });

    test('every note you send stacks as its own point', () async {
      expect(await c.send('Clothes dry because the sun heats the water in them and it goes into the air.'), isNull);
      expect(await c.send('Wind carries the damp air away, so dry air can take more water from the cloth.'), isNull);
      expect(c.explanation.length, 2);
      expect(c.transcript.where((l) => l.speaker == 'you').length, 2);
      expect(c.phase, Phase.explaining, reason: 'a presentation waits to be opened for questions');
    });

    test('interactive: after a point or two the class asks by itself, briefly', () async {
      final ic = ClassController(
        app: app,
        topic: 'Why clothes dry',
        concepts: const [Concept(id: 'c1', name: 'Evaporation', gist: '')],
        level: Level.basic,
        language: Lang.en,
        students: defaultCast,
        youMode: Mode.text,
        studentsMode: Mode.text,
        style: ClassStyle.interactive,
      );
      addTearDown(ic.dispose);
      await ic.send('Clothes dry because the sun heats the water in them, and warm water turns into vapour '
          'that goes into the air around the cloth.');
      expect(ic.phase, Phase.explaining);
      await ic.send('Wind helps too: it carries the damp air away, so the air next to the cloth stays dry '
          'and can keep taking water from it.');
      for (var i = 0; i < 40 && ic.doubts.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(ic.doubts, isNotEmpty);
      expect(ic.doubts.length, lessThanOrEqualTo(2), reason: 'interactive rounds stay short');
    });

    test('a too-short answer goes back in the box instead of being sent', () async {
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      await c.openForQuestions();
      await c.takeNext('iyer');
      expect(c.phase, Phase.answering);
      expect(await c.send('Haan'), 'Haan');
      expect(c.phase, Phase.answering);
      expect(c.error, isNotNull);
    });

    test('asking for questions in any words raises hands, like the button', () async {
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      expect(api.chatted, isEmpty, reason: 'long explanation is never checked');
      c.addTypedExplanation('Koi doubt?');
      for (var i = 0; i < 60 && c.phase != Phase.hands; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(c.phase, Phase.hands);
      expect(c.explanation.join(' '), isNot(contains('doubt')));
      expect(c.doubts, isNotEmpty);
    });

    test('runs end to end: hands, cross-clearing, follow-ups, report', () async {
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      await c.openForQuestions();

      expect(c.phase, Phase.hands);
      expect(c.doubts.length, 3);
      expect(c.handQueue, ['kiara', 'iyer']); // order the hands went up
      expect(c.openOf('iyer').length, 2); // Dr. Iyer holds a queue of two
      expect(c.creditsUsed, closeTo(0.6, 1e-9));
      expect(app.credits, closeTo(19.4, 1e-9)); // the server's balance, not a local guess

      // Kiara's answer also clears Dr. Iyer's second doubt.
      api.judgements.add(verdict(resolved: true, also: [(doubtId: 'i2', line: 'That also clears my doubt.')]));
      await c.takeNext();
      expect(c.phase, Phase.answering);
      await c.submitAnswer('No, nothing boils: water evaporates at the surface at any temperature.');
      expect(c.doubts.firstWhere((d) => d.id == 'k1').status, DoubtStatus.cleared);
      final i2 = c.doubts.firstWhere((d) => d.id == 'i2');
      expect(i2.status, DoubtStatus.clearedByOther);
      expect(i2.clearedByStudent, 'kiara');
      expect(c.openOf('iyer').length, 1);
      expect(c.phase, Phase.hands);

      // Dr. Iyer presses once, then gives up.
      api.judgements
        ..add(verdict(followUp: FollowUp('But with no sun at all?', 'Evaporation needs no sun.')))
        ..add(verdict());
      await c.takeNext();
      await c.submitAnswer('Because of the wind blowing on them.');
      final i1 = c.doubts.firstWhere((d) => d.id == 'i1');
      expect(i1.depth, 1);
      expect(i1.question, 'But with no sun at all?');
      expect(i1.original, 'How do clothes dry at night?');
      expect(c.phase, Phase.answering); // the same hand, asking again
      await c.submitAnswer('It just does, honestly.');
      expect(i1.status, DoubtStatus.didntLand);
      expect(c.handQueue, isEmpty);
      expect(c.allClear, isTrue);
      expect(c.creditsUsed, closeTo(0.6 + 0.3 * 3, 1e-9));

      final r = await c.end();
      expect(r.cleared, 2);
      expect(r.doubts.length, 3);
      expect(r.passed, isFalse, reason: 'a doubt that never landed is not a pass');
      expect(r.focus, isNotEmpty);
      expect(r.credits, closeTo(0.6 + 0.3 * 3 + 0.2, 1e-9));
      expect(app.credits, closeTo(20 - r.credits, 1e-9));
      expect(app.history.single.cleared, 2);
    });

    test('"Later" keeps the hand up and it counts as open at the end', () async {
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      await c.openForQuestions();
      await c.takeNext('iyer');
      await c.skip();
      expect(c.doubts.firstWhere((d) => d.id == 'i1').status, DoubtStatus.skipped);
      expect(c.handQueue.last, 'iyer', reason: 'skipped hands go to the back');
      expect(c.openCount, 3);
      final r = await c.end();
      expect(r.passed, isFalse);
    });

    test('asking again never repeats earlier doubts', () async {
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      await c.openForQuestions();
      await c.keepExplaining();
      c.addTypedExplanation('Also, wind carries the damp air away from the cloth.');
      await pumpEventQueue();
      await c.openForQuestions();
      expect(api.lastAsked, containsAll(['So the sun boils the water, right?', 'How do clothes dry at night?']));
    });

    test('"I don\'t know" is honest, free, and listed as To learn', () async {
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      await c.openForQuestions();
      final before = c.creditsUsed;
      await c.takeNext('iyer');
      await c.submitAnswer("Honestly, I don't know");
      final d = c.doubts.firstWhere((x) => x.id == 'i1');
      expect(d.status, DoubtStatus.toLearn);
      expect(api.judged, isEmpty, reason: 'no judge call');
      expect(c.creditsUsed, before, reason: 'no charge');
      expect(c.phase, Phase.hands);
    });

    test('recognises "I don\'t know" in English, Hinglish and Hindi only when that is the answer', () {
      for (final s in ["I don't know", 'idk', 'not sure.', 'Pata nahi', 'mujhe nahi pata yaar', 'मुझे नहीं पता', 'no idea!']) {
        expect(isDontKnow(s), isTrue, reason: s);
      }
      for (final s in ['maybe', "I don't know why, but heat makes water molecules move faster and escape", 'the sun heats it']) {
        expect(isDontKnow(s), isFalse, reason: s);
      }
    });

    test('out of credits pauses instead of calling the server', () async {
      api.balance = 0;
      app.setBalance(0);
      c.addTypedExplanation('Clothes dry because the sun heats the water and it goes into the air.');
      await c.openForQuestions();
      expect(c.outOfCredits, isTrue);
      expect(c.phase, Phase.explaining);
    });
  });
}
