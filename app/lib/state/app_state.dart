import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cast.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/checkout.dart';

/// Everything that outlives a single class: the signed-in teacher, their
/// credit balance (held by the server), the roster, history and preferences.
class AppState extends ChangeNotifier {
  AppState(this.api);

  final Api api;
  SharedPreferences? _prefs;

  CreditConfig creditConfig = const CreditConfig();
  AuthConfig auth = const AuthConfig();
  bool paymentsEnabled = false;
  List<Map<String, Object?>> packs = const [];
  String publicUrl = '';
  bool serverReachable = true;

  /// The teacher's invite link; opening it pre-fills their referral code.
  String get inviteLink {
    final code = user?.referralCode ?? '';
    if (publicUrl.isEmpty || code.isEmpty) return '';
    return '${publicUrl.replaceAll(RegExp(r'/+$'), '')}/?ref=$code';
  }

  UserProfile? user;
  bool get signedIn => user != null;
  double get credits => user?.credits ?? 0;
  bool get lowBalance => credits <= creditConfig.lowBalance;

  List<Student> roster = List.of(defaultCast);

  /// The CV, job description and notes for the next interview. Kept on this device only.
  Prep prep = Prep.empty;

  /// The kind of round to practise.
  Round round = Round.general;
  void setRound(Round v) => _set(() => round = v, 'round', v.name);

  /// How much of the interview is practical rather than theory, 0 to 100. Null: the panel picks for the role.
  int? practical;
  void setPractical(int? v) {
    practical = v;
    if (v == null) {
      _prefs?.remove('practical');
    } else {
      _prefs?.setInt('practical', v);
    }
    notifyListeners();
  }

  void setPrep(Prep v) {
    prep = v;
    _prefs?.setString('prep', jsonEncode(v.toJson()));
    notifyListeners();
  }
  List<SessionRecord> history = [];

  Lang language = Lang.hi;
  Level level = Level.basic;
  Cohort cohort = Cohort.study;
  Mode youMode = Mode.voice;
  Mode studentsMode = Mode.voice;
  ClassStyle classStyle = ClassStyle.interactive;

  /// Students' words as captions while they speak.
  bool captions = false;

  bool loaded = false;

  Future<void> load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    await _loadConfig();

    language = _enum(Lang.values, p.getString('language'), Lang.hi);
    level = _enum(Level.values, p.getString('level'), Level.basic);
    cohort = _enum(Cohort.values, p.getString('cohort'), Cohort.study);
    youMode = _enum(Mode.values, p.getString('youMode'), Mode.voice);
    studentsMode = _enum(Mode.values, p.getString('studentsMode'), Mode.voice);
    classStyle = _enum(ClassStyle.values, p.getString('classStyle'), ClassStyle.interactive);
    captions = p.getBool('captions') ?? false;

    round = _enum(Round.values, p.getString('round'), Round.general);
    practical = p.getInt('practical');
    final prepJson = p.getString('prep');
    if (prepJson != null) {
      try {
        prep = Prep.fromJson((jsonDecode(prepJson) as Map).cast<String, Object?>());
      } catch (_) {}
    }

    final rosterJson = p.getString('roster');
    if (rosterJson != null) {
      try {
        final saved = (jsonDecode(rosterJson) as List)
            .map((j) => Student.fromJson((j as Map).cast<String, Object?>()))
            .toList();
        // The owner's voice picks (2026-12-01): Riya Achernar, Kiara Sulafat, Tanmay Sadachbia, Dr. Iyer Charon.
        if (saved.isNotEmpty) {
          roster = [
            for (final s in saved)
              s.id == 'riya' && s.voice == 'Aoede'
                  ? s.copyWith(voice: 'Achernar')
                  : s.id == 'kiara' && s.voice == 'Leda'
                      ? s.copyWith(voice: 'Sulafat')
                      : s.id == 'tanmay' && s.voice == 'Orus'
                          ? s.copyWith(voice: 'Sadachbia')
                          : s,
          ];
        }
      } catch (_) {}
    }

    final token = p.getString('token');
    if (token != null && token.isNotEmpty) {
      api.token = token;
      try {
        user = await api.me();
        _loadHistory();
      } on ApiException catch (e) {
        if (e.kind == 'unauthenticated') await _forget();
      } catch (_) {}
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _loadConfig() async {
    try {
      final cfg = await api.config();
      creditConfig = cfg.credits;
      auth = cfg.auth;
      paymentsEnabled = cfg.paymentsEnabled;
      packs = cfg.packs;
      publicUrl = cfg.publicUrl;
      serverReachable = true;
    } catch (_) {
      serverReachable = false;
    }
  }

  Future<void> retryServer() async {
    await _loadConfig();
    if (serverReachable && api.token.isNotEmpty && user == null) {
      try {
        user = await api.me();
        _loadHistory();
      } catch (_) {}
    }
    notifyListeners();
  }

  T _enum<T extends Enum>(List<T> values, String? name, T fallback) =>
      values.firstWhere((v) => v.name == name, orElse: () => fallback);

  /* ----------------------------------------------------------- sign-in -- */

  Future<SignInResult> signInWithGoogle(String idToken, {String? referralCode}) async =>
      _signedIn(await api.signInGoogle(idToken, referralCode: referralCode));

  Future<SignInResult> signInPassword(String email, String password) async =>
      _signedIn(await api.signInPassword(email, password));

  Future<SignInResult> signInGuest() async => _signedIn(await api.signInGuest());

  Future<SignInResult> signInDev(String email, String name, {String? referralCode}) async =>
      _signedIn(await api.signInDev(email, name, referralCode: referralCode));

  SignInResult _signedIn(SignInResult r) {
    api.token = r.token;
    _prefs?.setString('token', r.token);
    user = r.user;
    _loadHistory();
    notifyListeners();
    return r;
  }

  Future<void> signOut() async {
    await _forget();
    notifyListeners();
  }

  Future<void> _forget() async {
    api.token = '';
    user = null;
    history = [];
    interviews = const [];
    _writing.clear();
    _heldNotices.clear();
    await _prefs?.remove('token');
  }

  Future<void> refreshUser() async {
    if (!signedIn) return;
    try {
      user = await api.me();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> applyReferral(String code) async {
    user = await api.applyReferral(code);
    notifyListeners();
  }

  /* ----------------------------------------------------------- credits -- */

  /// The server is the source of truth: take whatever balance it reports.
  void setBalance(double? balance) {
    final u = user;
    if (u == null || balance == null) return;
    user = u.withCredits(balance);
    notifyListeners();
  }

  /* ------------------------------------------------------- preferences -- */

  void setLanguage(Lang v) => _set(() => language = v, 'language', v.name);
  void setLevel(Level v) => _set(() => level = v, 'level', v.name);
  void setCohort(Cohort v) => _set(() => cohort = v, 'cohort', v.name);
  void setYouMode(Mode v) => _set(() => youMode = v, 'youMode', v.name);
  void setStudentsMode(Mode v) => _set(() => studentsMode = v, 'studentsMode', v.name);
  void setClassStyle(ClassStyle v) => _set(() => classStyle = v, 'classStyle', v.name);

  /// Buys a credit pack through Razorpay. Returns the credits added, or null when
  /// Checkout was closed without paying. Throws [ApiException] with a message to show.
  Future<double?> buy(Map<String, Object?> pack) async {
    final o = await api.createOrder(pack['id'] as String);
    final site = publicUrl.isEmpty ? 'https://plico.live' : publicUrl.replaceAll(RegExp(r'/+$'), '');
    final r = await payWithRazorpay(CheckoutRequest(
      keyId: o.keyId,
      orderId: o.orderId,
      amountPaise: o.amountPaise,
      description: '${o.credits} credits',
      name: o.name,
      email: o.email,
      image: '$site/icons/Icon-192.png',
    ));
    switch (r) {
      case CheckoutCancelled():
        return null;
      case CheckoutFailed(:final message):
        throw ApiException(message);
      case CheckoutPaid(:final orderId, :final paymentId, :final signature):
        try {
          final v = await api.verifyPayment(orderId: orderId, paymentId: paymentId, signature: signature);
          setBalance(v.balance);
          return v.credited;
        } on ApiException {
          // Razorpay's webhook still adds the credits; pick them up shortly.
          unawaited(Future<void>.delayed(const Duration(seconds: 8), refreshUser));
          rethrow;
        }
    }
  }

  /// The one-time "we save your classes" notice.
  bool get classLogNoticeSeen => _prefs?.getBool('notice:classLog:v1') ?? false;
  void markClassLogNoticeSeen() => _prefs?.setBool('notice:classLog:v1', true);

  void setCaptions(bool v) {
    captions = v;
    _prefs?.setBool('captions', v);
    notifyListeners();
  }

  void _set(VoidCallback apply, String key, String value) {
    apply();
    _prefs?.setString(key, value);
    notifyListeners();
  }

  /* ------------------------------------------------------------ roster -- */

  List<Student> get classroom => cohort.pick(roster);

  /// Replaces the panel with a ready-made one. Returns the old panel, for undo.
  List<Student> usePreset(PanelPreset preset) {
    final before = roster;
    roster = List.of(preset.members);
    _saveRoster();
    notifyListeners();
    return before;
  }

  void restoreRoster(List<Student> before) {
    roster = List.of(before);
    _saveRoster();
    notifyListeners();
  }

  void _saveRoster() => _prefs?.setString('roster', jsonEncode(roster.map((r) => r.toJson()).toList()));

  void updateStudent(Student s) {
    roster = [for (final r in roster) r.id == s.id ? s : r];
    _saveRoster();
    notifyListeners();
  }

  void addStudent(Student s) {
    if (roster.length >= maxStudents) return;
    roster = [...roster, s];
    _saveRoster();
    notifyListeners();
  }

  /// A class needs at least one student.
  void removeStudent(String id) {
    if (roster.length <= 1) return;
    roster = [for (final r in roster) if (r.id != id) r];
    _saveRoster();
    notifyListeners();
  }

  void resetRoster() {
    roster = List.of(defaultCast);
    _prefs?.remove('roster');
    notifyListeners();
  }

  /* ----------------------------------------------------------- history -- */

  String get _historyKey => 'history:${user?.id ?? ''}';

  /// Live interviews from the server, newest first: Recent interviews and the Reports tab.
  List<Map<String, Object?>> interviews = const [];

  Future<void> loadInterviews() async {
    if (user == null) return;
    try {
      interviews = await api.interviews();
      // Reports still being written (also after a reload) are watched until they're done.
      for (final x in interviews) {
        if (x['report'] == 'pending') _watchReport(x['id'] as String);
      }
      notifyListeners();
    } catch (_) {
      // Offline or an old server: keep what's shown.
    }
  }

  /* ------------------------------------------------- background reports -- */

  /// Reports being written on the server. Checked every few seconds until ready or failed.
  final Set<String> _writing = {};
  Timer? _reportPoll;

  /// Shows "your report is ready" wherever the candidate is (set by the shell).
  void Function(String id, String role, bool ok)? onReportDone;

  /// Asks the shell to switch tab (2 is Reports).
  final tabRequest = ValueNotifier<int?>(null);

  /// A live call is on screen: notices wait until it's over, so the room stays quiet.
  bool _inCall = false;
  final List<(String, String, bool)> _heldNotices = [];
  set inCall(bool v) {
    _inCall = v;
    if (!v && _heldNotices.isNotEmpty) {
      final held = List.of(_heldNotices);
      _heldNotices.clear();
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        for (final (id, role, ok) in held) {
          onReportDone?.call(id, role, ok);
        }
      });
    }
  }

  /// Starts writing a report in the background. Returns true if it's already ready.
  /// Throws [ApiException] (for example, out of credits).
  Future<bool> requestReport(String interviewId) async {
    final r = await api.startLiveReport(interviewId);
    if (r.status != 'ready') _watchReport(interviewId);
    unawaited(loadInterviews());
    return r.status == 'ready';
  }

  void _watchReport(String id) {
    if (!_writing.add(id)) return;
    _reportPoll ??= Timer.periodic(const Duration(seconds: 6), (_) => _checkReports());
  }

  Future<void> _checkReports() async {
    for (final id in _writing.toList()) {
      try {
        final r = await api.liveReportStatus(id);
        if (r.status != 'ready' && r.status != 'failed') continue;
        _writing.remove(id);
        setBalance(api.lastBalance);
        await loadInterviews();
        final item = interviews.firstWhere((x) => x['id'] == id, orElse: () => const {});
        final role = (item['role'] as String?) ?? 'your interview';
        final ok = r.status == 'ready';
        if (_inCall) {
          _heldNotices.add((id, role, ok));
        } else {
          onReportDone?.call(id, role, ok);
        }
      } catch (_) {
        // A blip: the next check tries again.
      }
    }
    if (_writing.isEmpty) {
      _reportPoll?.cancel();
      _reportPoll = null;
    }
  }

  void _loadHistory() {
    history = [];
    interviews = const [];
    unawaited(loadInterviews());
    final raw = _prefs?.getString(_historyKey);
    if (raw == null) return;
    try {
      history = (jsonDecode(raw) as List)
          .map((j) => SessionRecord.fromJson((j as Map).cast<String, Object?>()))
          .toList();
    } catch (_) {}
  }

  void addRecord(SessionRecord r) {
    history = [r, ...history].take(100).toList();
    _prefs?.setString(_historyKey, jsonEncode(history.map((h) => h.toJson()).toList()));
    notifyListeners();
  }
}
