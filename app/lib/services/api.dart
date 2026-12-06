import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.kind = 'unknown', this.retryable = true});
  final String message;

  /// e.g. `out_of_credits`, `daily_cap`, `unauthenticated`, `invalid`.
  final String kind;
  final bool retryable;
  @override
  String toString() => message;
}

/// What a metered call cost, and the balance after it.
typedef Charge = ({double credits, double? balance});

class TopicResult {
  TopicResult(this.verdict, this.reason, this.title, this.concepts, this.charge);
  final String verdict;
  final String reason;
  final String title;
  final List<Concept> concepts;
  final Charge charge;
  bool get teachable => verdict == 'TEACHABLE' && concepts.isNotEmpty;
}

class FollowUp {
  FollowUp(this.question, this.lookingFor);
  final String question;
  final String lookingFor;
}

class JudgeResult {
  JudgeResult({
    required this.resolved,
    required this.reply,
    required this.gap,
    required this.followUp,
    required this.alsoCleared,
    required this.charge,
    this.mood = 'neutral',
  });

  /// How the interviewer reacted: satisfied, neutral, confused, wants_clarity,
  /// not_convinced, annoyed or hinting.
  final String mood;
  final bool resolved;
  final String reply;
  final String gap;
  final FollowUp? followUp;
  final List<({String doubtId, String line})> alsoCleared;
  final Charge charge;
}

class ServerConfig {
  ServerConfig(this.credits, this.auth, this.paymentsEnabled, this.packs, {this.publicUrl = ''});
  final CreditConfig credits;
  final AuthConfig auth;
  final bool paymentsEnabled;
  final List<Map<String, Object?>> packs;

  /// Where invite links point, e.g. https://plico.live.
  final String publicUrl;
}

class SignInResult {
  SignInResult(this.token, this.created, this.grants, this.user);
  final String token;
  final bool created;
  final List<({String kind, double credits})> grants;
  final UserProfile user;
}

/// Talks to the Plico API. The Gemini credentials live on the server only.
class Api {
  Api({String? base}) : base = base ?? defaultBase();

  static String defaultBase() {
    const fromEnv = String.fromEnvironment('API_BASE');
    if (fromEnv.isNotEmpty) return fromEnv;
    // Deployed on the web, the API is served from the same origin as the app.
    // Port 8790 is the local static server used during development.
    if (kIsWeb && Uri.base.host != 'localhost' && Uri.base.port != 8790) return Uri.base.origin;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8787'; // the host machine, from the Android emulator
    }
    return 'http://localhost:8787';
  }

  final String base;
  final http.Client _http = http.Client();

  /// Session token from sign-in.
  String token = '';

  /// The current class, so the server can total its real cost.
  String session = '';

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
        if (session.isNotEmpty) 'x-session-id': session,
      };

  Object? _decode(http.Response res) {
    try {
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  Never _fail(http.Response res) {
    final data = _decode(res);
    final map = data is Map ? data : const {};
    throw ApiException(
      (map['error'] as String?) ?? 'Something went wrong (${res.statusCode}).',
      kind: (map['kind'] as String?) ?? (res.statusCode == 401 ? 'unauthenticated' : 'unknown'),
      retryable: map['retryable'] != false,
    );
  }

  Future<Map<String, Object?>> _send(String method, String path, [Map<String, Object?>? body, Duration timeout = const Duration(seconds: 70)]) async {
    final http.Response res;
    try {
      final uri = Uri.parse('$base$path');
      final req = method == 'GET'
          ? _http.get(uri, headers: _headers)
          : _http.post(uri, headers: _headers, body: jsonEncode(body ?? const {}));
      res = await req.timeout(timeout);
    } on TimeoutException {
      throw ApiException('That took too long. Try again.', kind: 'timeout');
    } catch (_) {
      throw ApiException("Can't reach the Plico server. Check your connection.", kind: 'offline');
    }
    if (res.statusCode >= 400) _fail(res);
    final data = _decode(res);
    if (data is! Map<String, Object?>) throw ApiException('The server sent back something unreadable.');
    return data;
  }

  Future<Map<String, Object?>> _post(String path, Map<String, Object?> body) => _send('POST', path, body);

  Charge _charge(Map<String, Object?> j) => (
        credits: (j['credits'] as num?)?.toDouble() ?? 0,
        balance: (j['balance'] as num?)?.toDouble(),
      );

  /* ----------------------------------------------------------- account -- */

  Future<ServerConfig> config() async {
    final res = await _http.get(Uri.parse('$base/api/config')).timeout(const Duration(seconds: 8));
    if (res.statusCode >= 400) _fail(res);
    final j = _decode(res) as Map<String, Object?>;
    final payments = (j['payments'] as Map?)?.cast<String, Object?>() ?? const {};
    return ServerConfig(
      CreditConfig.fromJson((j['credits'] as Map?)?.cast<String, Object?>() ?? const {}),
      AuthConfig.fromJson((j['auth'] as Map?)?.cast<String, Object?>() ?? const {}),
      payments['enabled'] == true,
      ((payments['packs'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, Object?>())
          .toList(),
      publicUrl: j['publicUrl'] as String? ?? '',
    );
  }

  SignInResult _signedIn(Map<String, Object?> j) => SignInResult(
        j['token'] as String,
        j['created'] == true,
        ((j['grants'] as List?) ?? const [])
            .whereType<Map>()
            .map((g) => (kind: g['kind'] as String? ?? '', credits: (g['credits'] as num?)?.toDouble() ?? 0))
            .toList(),
        UserProfile.fromJson((j['user'] as Map).cast<String, Object?>()),
      );

  Future<SignInResult> signInGoogle(String idToken, {String? referralCode}) async => _signedIn(await _post(
        '/api/auth/google',
        {'idToken': idToken, if (referralCode != null && referralCode.isNotEmpty) 'referralCode': referralCode},
      ));

  /// Local testing only; the server refuses it unless DEV_AUTH=true.
  Future<SignInResult> signInPassword(String email, String password) async =>
      _signedIn(await _post('/api/auth/password', {'email': email, 'password': password}));

  Future<String> englishCaption(String text) async {
    final result = await _post('/api/captions/english', {'text': text});
    return result['english'] as String? ?? '';
  }

  Future<SignInResult> signInGuest() async => _signedIn(await _post('/api/auth/guest', {}));

  /// Starts writing the report for a live interview, judged from its recording, in the background.
  /// Returns its status ("pending" or "ready") and the report once it's ready.
  Future<({String status, Map<String, Object?>? report})> startLiveReport(String interviewId) async =>
      _reportState(await _post('/api/live/$interviewId/report', {}));

  Future<({String status, Map<String, Object?>? report})> liveReportStatus(String interviewId) async {
    final j = await _send('GET', '/api/live/$interviewId/report');
    final balance = (j['balance'] as num?)?.toDouble();
    if (balance != null) lastBalance = balance;
    return _reportState(j);
  }

  ({String status, Map<String, Object?>? report}) _reportState(Map<String, Object?> j) =>
      (status: j['status'] as String? ?? 'none', report: j['report'] is Map ? (j['report'] as Map).cast<String, Object?>() : null);

  /// The last balance a report check reported, for the app to pick up.
  double? lastBalance;

  /// Past live interviews, newest first, with each report's status ("ready", "pending", "failed" or "none").
  Future<List<Map<String, Object?>>> interviews() async {
    final j = await _send('GET', '/api/interviews');
    return [for (final a in (j['interviews'] as List? ?? const [])) (a as Map).cast<String, Object?>()];
  }

  /// Checks a manager scheduled for the signed-in trainee.
  Future<({String centre, List<Map<String, Object?>> items})> assignments() async {
    final j = await _send('GET', '/api/assignments');
    return (
      centre: j['centre'] as String? ?? '',
      items: [for (final a in (j['assignments'] as List? ?? const [])) (a as Map).cast<String, Object?>()],
    );
  }

  /// "How real did it feel?" from the end-of-call screen.
  Future<void> liveFeedback(String interviewId, Map<String, Object?> feedback) async {
    try {
      await _post('/api/live/$interviewId/feedback', feedback);
    } catch (_) {}
  }

  /// Links that play the interview's recording, one per part; each works for an hour.
  Future<List<String>> recordingLinks(String interviewId) async {
    final j = await _post('/api/live/$interviewId/recording', {});
    return [for (final p in (j['parts'] as List? ?? const [])) '$base$p'];
  }

  Future<SignInResult> signInDev(String email, String name, {String? referralCode}) async => _signedIn(await _post(
        '/api/auth/dev',
        {
          'email': email,
          'name': name,
          if (referralCode != null && referralCode.isNotEmpty) 'referralCode': referralCode,
        },
      ));

  Future<UserProfile> me() async => UserProfile.fromJson(await _send('GET', '/api/me'));

  Future<UserProfile> applyReferral(String code) async {
    final j = await _post('/api/referral/apply', {'code': code});
    return UserProfile.fromJson((j['user'] as Map).cast<String, Object?>());
  }

  /* ------------------------------------------------------------- class -- */

  Future<TopicResult> topic(String topic, Level level, Lang language, {Prep prep = Prep.empty, Round round = Round.general}) async {
    final j = await _post('/api/topic', {
      'topic': topic,
      'level': level.api,
      'language': language.api,
      'material': prep.toApi(),
      'round': round.api,
    });
    return TopicResult(
      j['verdict'] as String? ?? 'UNINTELLIGIBLE',
      j['reason'] as String? ?? '',
      j['title'] as String? ?? '',
      ((j['concepts'] as List?) ?? const [])
          .map((c) => Concept.fromJson((c as Map).cast<String, Object?>()))
          .toList(),
      _charge(j),
    );
  }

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
    bool opening = false,
    Prep prep = Prep.empty,
    Round round = Round.general,
  }) async {
    final j = await _post('/api/doubts', {
      'round': round.api,
      if (style.isNotEmpty) 'style': style,
      'auto': auto,
      'opening': opening,
      'material': prep.toApi(),
      'topic': topic,
      'level': level.api,
      'language': language.api,
      'transcript': transcript,
      'students': students.map((s) => s.toApi()).toList(),
      'concepts': concepts.map((c) => c.toJson()).toList(),
      'asked': asked,
      'maxPerStudent': maxPerStudent,
    });
    return (
      doubts: ((j['doubts'] as List?) ?? const [])
          .map((d) => (d as Map).cast<String, Object?>())
          .toList(),
      charge: _charge(j),
    );
  }

  Future<JudgeResult> judge({
    required String topic,
    required Level level,
    required Lang language,
    required Student student,
    required List<Student> students,
    required Doubt doubt,
    required String answer,
    required List<Doubt> open,
    Prep prep = Prep.empty,
    Map<String, Object?>? workspace,
    bool mayHint = false,
    Round round = Round.general,
  }) async {
    final j = await _post('/api/judge', {
      'round': round.api,
      'material': prep.toApi(),
      'mayHint': mayHint,
      if (workspace != null)
        'workspace': {
          for (final e in workspace.entries)
            e.key: e.value is Uint8List ? base64Encode(e.value! as Uint8List) : e.value,
        },
      'topic': topic,
      'level': level.api,
      'language': language.api,
      'student': student.toApi(),
      'students': students.map((s) => s.toApi()).toList(),
      'question': doubt.question,
      'lookingFor': doubt.lookingFor.isEmpty ? doubt.question : doubt.lookingFor,
      'depth': doubt.depth,
      'answer': answer,
      'open': open
          .map((d) => {
                'id': d.id,
                'studentId': d.studentId,
                'question': d.question,
                'lookingFor': d.lookingFor,
              })
          .toList(),
    });
    final f = j['followUp'];
    return JudgeResult(
      resolved: j['resolved'] == true,
      mood: j['mood'] as String? ?? 'neutral',
      reply: j['reply'] as String? ?? '',
      gap: j['gap'] as String? ?? '',
      followUp: f is Map ? FollowUp(f['question'] as String? ?? '', f['lookingFor'] as String? ?? '') : null,
      alsoCleared: ((j['alsoCleared'] as List?) ?? const [])
          .whereType<Map>()
          .map((a) => (doubtId: a['doubtId'] as String? ?? '', line: a['line'] as String? ?? ''))
          .toList(),
      charge: _charge(j),
    );
  }

  Future<({String note, String focus, Charge charge})> summary({
    required String topic,
    required Level level,
    required List<({String student, String question, String status, String gap})> doubts,
  }) async {
    final j = await _post('/api/summary', {
      'topic': topic,
      'level': level.api,
      'doubts': doubts
          .map((d) => {'student': d.student, 'question': d.question, 'status': d.status, 'gap': d.gap})
          .toList(),
    });
    return (note: j['note'] as String? ?? '', focus: j['focus'] as String? ?? '', charge: _charge(j));
  }

  /// What a short phrase from the teacher was for: "small_talk" (with a student's reply),
  /// "questions" (hands up), or "lesson". The server decides, in any wording.
  Future<({String intent, String studentId, String reply, Charge charge})> chat({
    required String topic,
    required Lang language,
    required String teacherName,
    required String utterance,
    required List<Student> students,
  }) async {
    final j = await _post('/api/chat', {
      'topic': topic,
      'language': language.api,
      'teacherName': teacherName,
      'utterance': utterance,
      'students': students.map((s) => s.toApi()).toList(),
    });
    return (
      intent: j['intent'] as String? ?? 'lesson',
      studentId: j['studentId'] as String? ?? '',
      reply: j['reply'] as String? ?? '',
      charge: _charge(j),
    );
  }

  /* ---------------------------------------------------------- payments -- */

  /// A Razorpay order for one credit pack.
  Future<({String orderId, int amountPaise, String keyId, int credits, String name, String email})> createOrder(
    String packId,
  ) async {
    final j = await _post('/api/payments/order', {'packId': packId});
    return (
      orderId: j['orderId'] as String,
      amountPaise: (j['amount'] as num).toInt(),
      keyId: j['keyId'] as String,
      credits: (j['credits'] as num).toInt(),
      name: j['name'] as String? ?? '',
      email: j['email'] as String? ?? '',
    );
  }

  /// Checkout's result, confirmed by the server with Razorpay before credits are added.
  Future<({double credited, double balance})> verifyPayment({
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    final j = await _post('/api/payments/verify', {'orderId': orderId, 'paymentId': paymentId, 'signature': signature});
    return (credited: (j['credited'] as num?)?.toDouble() ?? 0, balance: (j['balance'] as num?)?.toDouble() ?? 0);
  }

  /// A recording of the teacher, turned into text in the class language.
  Future<({String text, Charge charge})> transcribe({
    required Uint8List audio,
    required String mime,
    required Lang language,
    required String topic,
  }) async {
    final j = await _post('/api/transcribe', {
      'audio': base64Encode(audio),
      'mime': mime,
      'language': language.api,
      'topic': topic,
    });
    return (text: j['text'] as String? ?? '', charge: _charge(j));
  }

  /// A CV, job description or notes file turned into text. Text and Word files are
  /// free; PDFs and images are read by the AI and charged like any call.
  Future<({String text, bool truncated, Charge charge})> readMaterial({
    required String kind,
    required String name,
    required String mime,
    required Uint8List bytes,
  }) async {
    final j = await _post('/api/material', {
      'kind': kind,
      'name': name,
      'mime': mime,
      'data': base64Encode(bytes),
    });
    return (text: j['text'] as String? ?? '', truncated: j['truncated'] == true, charge: _charge(j));
  }

  /// One spoken line as WAV bytes, with what it cost.
  Future<({Uint8List bytes, Charge charge})> tts(String text, Student s) async {
    // The text goes in the body, never the address, so it stays out of request logs.
    final res = await _http
        .post(Uri.parse('$base/api/tts'), headers: _headers, body: jsonEncode({'text': text, 'voice': s.voice}))
        .timeout(const Duration(seconds: 60));
    if (res.statusCode >= 400) _fail(res);
    return (
      bytes: res.bodyBytes,
      charge: (
        credits: double.tryParse(res.headers['x-credits'] ?? '') ?? 0,
        balance: double.tryParse(res.headers['x-balance'] ?? ''),
      ),
    );
  }
}
