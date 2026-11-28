/// Plain data for the class. No Flutter imports, so it stays easy to test.
library;

enum Lang {
  en('en', 'English'),
  hi('hi', 'Hindi'),
  hinglish('hinglish', 'Hinglish');

  const Lang(this.api, this.label);
  final String api;
  final String label;

  /// Speech-recognition locale. Hinglish is transcribed in Roman script.
  String get locale => this == Lang.hi ? 'hi_IN' : 'en_IN';
}

enum Level {
  basic('BASIC', 'Basic', 'Foundational doubts'),
  medium('MEDIUM', 'Medium', 'Exam-level doubts'),
  advanced('ADVANCED', 'Advanced', 'Expert-level doubts');

  const Level(this.api, this.label, this.hint);
  final String api;
  final String label;
  final String hint;
}

enum Mode { voice, text }

/// How the class runs, chosen before joining.
enum ClassStyle {
  interactive(
    'Interactive',
    'Your audience asks as you go. Send a point or two, answer their questions, carry on.',
  ),
  presentation(
    'Presentation',
    'Your audience waits till you finish. Tap “Open for questions” or ask “any questions?” when you’re done.',
  );

  const ClassStyle(this.label, this.blurb);
  final String label;
  final String blurb;
}

enum Style {
  jargon('jargon', 'Jargon', 'Asks what undefined terms mean'),
  edge('edge', 'Edge case', 'Finds where your explanation breaks'),
  real('real', 'Real use', 'Asks where it is used in real life'),
  step('step', 'Skipped step', 'Catches the step you jumped over'),
  trap('trap', 'Trap', 'Repeats it back with one mistake planted'),
  custom('custom', 'Custom', 'Your own description');

  const Style(this.api, this.label, this.blurb);
  final String api;
  final String label;
  final String blurb;
}

enum Strictness {
  easy('easy', 'Easy-going'),
  normal('normal', 'Normal'),
  tough('tough', 'Tough');

  const Strictness(this.api, this.label);
  final String api;
  final String label;
}

enum Tone {
  warm('warm', 'Warm'),
  blunt('blunt', 'Blunt'),
  playful('playful', 'Playful');

  const Tone(this.api, this.label);
  final String api;
  final String label;
}

T _byName<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.firstWhere((v) => v.name == name, orElse: () => fallback);

class Student {
  const Student({
    required this.id,
    required this.name,
    required this.background,
    required this.voice,
    required this.style,
    this.portrait = '',
    this.customStyle = '',
    this.strictness = Strictness.normal,
    this.persistence = 2,
    this.tone = Tone.warm,
    this.language,
  });

  final String id;
  final String name;
  final String background;
  final String voice;
  final Style style;
  final String portrait;
  final String customStyle;
  final Strictness strictness;
  final int persistence;
  final Tone tone;

  /// Null means "same as the class".
  final Lang? language;

  String get initials {
    final parts = name.replaceAll('.', ' ').split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    final last = parts.length > 1 ? parts.last : '';
    return (parts.first[0] + (last.isNotEmpty ? last[0] : '')).toUpperCase();
  }

  Map<String, Object?> toApi() => {
        'id': id,
        'name': name,
        'background': background,
        'style': style.api,
        if (style == Style.custom && customStyle.trim().isNotEmpty) 'customStyle': customStyle.trim(),
        'strictness': strictness.api,
        'persistence': persistence,
        'tone': tone.api,
        if (language != null) 'language': language!.api,
      };

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'background': background,
        'voice': voice,
        'style': style.name,
        'portrait': portrait,
        'customStyle': customStyle,
        'strictness': strictness.name,
        'persistence': persistence,
        'tone': tone.name,
        'language': language?.name,
      };

  factory Student.fromJson(Map<String, Object?> j) => Student(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Student',
        background: j['background'] as String? ?? '',
        voice: j['voice'] as String? ?? 'Puck',
        style: _byName(Style.values, j['style'], Style.step),
        portrait: j['portrait'] as String? ?? '',
        customStyle: j['customStyle'] as String? ?? '',
        strictness: _byName(Strictness.values, j['strictness'], Strictness.normal),
        persistence: (j['persistence'] as num?)?.toInt().clamp(0, 2) ?? 2,
        tone: _byName(Tone.values, j['tone'], Tone.warm),
        language: j['language'] == null ? null : _byName(Lang.values, j['language'], Lang.en),
      );

  Student copyWith({
    String? name,
    String? background,
    String? voice,
    Style? style,
    String? customStyle,
    Strictness? strictness,
    int? persistence,
    Tone? tone,
    Lang? language,
    bool clearLanguage = false,
    String? portrait,
  }) =>
      Student(
        id: id,
        name: name ?? this.name,
        background: background ?? this.background,
        voice: voice ?? this.voice,
        style: style ?? this.style,
        portrait: portrait ?? this.portrait,
        customStyle: customStyle ?? this.customStyle,
        strictness: strictness ?? this.strictness,
        persistence: persistence ?? this.persistence,
        tone: tone ?? this.tone,
        language: clearLanguage ? null : (language ?? this.language),
      );
}

class Concept {
  const Concept({required this.id, required this.name, required this.gist});
  final String id;
  final String name;
  final String gist;

  factory Concept.fromJson(Map<String, Object?> j) => Concept(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        gist: j['gist'] as String? ?? '',
      );
  Map<String, Object?> toJson() => {'id': id, 'name': name, 'gist': gist};
}

enum DoubtStatus {
  /// Hand is up, waiting to be taken.
  open,

  /// Being asked or answered right now.
  active,

  /// The teacher said "Later": the hand stays up.
  skipped,
  cleared,

  /// Cleared by the teacher's answer to someone else's doubt.
  clearedByOther,

  /// Pressed as far as the student's persistence allows, still unanswered.
  didntLand,

  /// The teacher said honestly that they don't know. Not charged, not judged.
  toLearn;

  bool get isOpen => this == open || this == active || this == skipped;
  bool get isCleared => this == cleared || this == clearedByOther;

  String get label => switch (this) {
        open => 'Waiting',
        active => 'Asking',
        skipped => 'Skipped',
        cleared => 'Cleared',
        clearedByOther => 'Cleared indirectly',
        didntLand => "Didn't land",
        toLearn => 'To learn',
      };
}

class Doubt {
  Doubt({
    required this.id,
    required this.studentId,
    required this.question,
    required this.lookingFor,
    required this.conceptId,
    required this.severity,
    required this.raisedAt,
  }) : original = question;

  final String id;
  final String studentId;
  final String conceptId;
  final int severity;
  final DateTime raisedAt;

  /// The first version of the question, kept for the report.
  final String original;

  /// The current question, which narrows with each follow-up.
  String question;
  String lookingFor;
  int depth = 0;
  DoubtStatus status = DoubtStatus.open;
  String gap = '';
  String alsoLine = '';
  String clearedByStudent = '';

  factory Doubt.fromJson(Map<String, Object?> j, DateTime raisedAt) => Doubt(
        id: j['id'] as String,
        studentId: j['studentId'] as String,
        question: j['question'] as String,
        lookingFor: j['lookingFor'] as String? ?? '',
        conceptId: j['conceptId'] as String? ?? '',
        severity: (j['severity'] as num?)?.toInt().clamp(1, 3) ?? 1,
        raisedAt: raisedAt,
      );
}

class TranscriptLine {
  TranscriptLine(this.speaker, this.text, {this.voiced = false}) : at = DateTime.now();

  /// A student line that was spoken aloud (its text is a caption).
  final bool voiced;

  /// 'you' or a student id.
  final String speaker;
  final String text;
  final DateTime at;
}

class SessionRecord {
  const SessionRecord({
    required this.id,
    required this.topic,
    required this.level,
    required this.language,
    required this.at,
    required this.cleared,
    required this.total,
    required this.credits,
    required this.seconds,
  });

  final String id;
  final String topic;
  final Level level;
  final Lang language;
  final DateTime at;
  final int cleared;
  final int total;
  final double credits;
  final int seconds;

  bool get passed => total > 0 && cleared == total;

  Map<String, Object?> toJson() => {
        'id': id,
        'topic': topic,
        'level': level.name,
        'language': language.name,
        'at': at.toIso8601String(),
        'cleared': cleared,
        'total': total,
        'credits': credits,
        'seconds': seconds,
      };

  factory SessionRecord.fromJson(Map<String, Object?> j) => SessionRecord(
        id: j['id'] as String,
        topic: j['topic'] as String,
        level: _byName(Level.values, j['level'], Level.medium),
        language: _byName(Lang.values, j['language'], Lang.en),
        at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
        cleared: (j['cleared'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        credits: (j['credits'] as num?)?.toDouble() ?? 0,
        seconds: (j['seconds'] as num?)?.toInt() ?? 0,
      );
}

/// Credit rules, read from the server's /api/config. Credits are metered:
/// each Gemini call costs its real price divided by [usdPerCredit].
class CreditConfig {
  const CreditConfig({
    this.usdPerCredit = 0.005,
    this.lowBalance = 3,
    this.estimateVoice = 14,
    this.estimateText = 4.4,
    this.signupBonus = 10,
    this.signupBonusLeft = 0,
    this.referralReferrer = 10,
    this.referralNewUser = 10,
  });

  final double usdPerCredit;
  final double lowBalance;
  final double estimateVoice;
  final double estimateText;
  final double signupBonus;
  final int signupBonusLeft;
  final double referralReferrer;
  final double referralNewUser;

  double estimate({required bool studentVoices}) => studentVoices ? estimateVoice : estimateText;

  factory CreditConfig.fromJson(Map<String, Object?> j) {
    double d(String k, double f) => (j[k] as num?)?.toDouble() ?? f;
    return CreditConfig(
      usdPerCredit: d('usdPerCredit', 0.005),
      lowBalance: d('lowBalance', 3),
      estimateVoice: d('estimateVoice', 14),
      estimateText: d('estimateText', 4.4),
      signupBonus: d('signupBonus', 10),
      signupBonusLeft: (j['signupBonusLeft'] as num?)?.toInt() ?? 0,
      referralReferrer: d('referralReferrer', 10),
      referralNewUser: d('referralNewUser', 10),
    );
  }
}

class AuthConfig {
  const AuthConfig({
    this.google = false,
    this.webClientId = '',
    this.iosClientId = '',
    this.dev = false,
    this.password = false,
  });
  final bool google;
  final String webClientId;
  final String iosClientId;
  final bool dev;

  /// Email + password sign-in, for the reviewer account only.
  final bool password;

  factory AuthConfig.fromJson(Map<String, Object?> j) => AuthConfig(
        google: j['google'] == true,
        webClientId: j['googleWebClientId'] as String? ?? '',
        iosClientId: j['googleIosClientId'] as String? ?? '',
        dev: j['dev'] == true,
        password: j['password'] == true,
      );
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.name,
    required this.picture,
    required this.credits,
    required this.referralCode,
    required this.referred,
    required this.canApplyReferral,
    required this.referrals,
    required this.referralEarned,
  });

  final String id;
  final String email;
  final String name;
  final String picture;
  final double credits;
  final String referralCode;
  final bool referred;
  final bool canApplyReferral;
  final int referrals;
  final double referralEarned;

  String get firstName => name.trim().isEmpty ? email.split('@').first : name.trim().split(' ').first;

  factory UserProfile.fromJson(Map<String, Object?> j) => UserProfile(
        id: j['id'] as String,
        email: j['email'] as String? ?? '',
        name: j['name'] as String? ?? '',
        picture: j['picture'] as String? ?? '',
        credits: (j['credits'] as num?)?.toDouble() ?? 0,
        referralCode: j['referralCode'] as String? ?? '',
        referred: j['referred'] == true,
        canApplyReferral: j['canApplyReferral'] == true,
        referrals: (j['referrals'] as num?)?.toInt() ?? 0,
        referralEarned: (j['referralEarned'] as num?)?.toDouble() ?? 0,
      );

  UserProfile withCredits(double c) => UserProfile(
        id: id,
        email: email,
        name: name,
        picture: picture,
        credits: c,
        referralCode: referralCode,
        referred: referred,
        canApplyReferral: canApplyReferral,
        referrals: referrals,
        referralEarned: referralEarned,
      );
}

/// Whether an answer is just an honest "I don't know", in English, Hinglish or Hindi.
/// Only short answers count: "I don't know why, but it's heat" is a real answer.
bool isDontKnow(String answer) {
  final t = answer
      .toLowerCase()
      .replaceAll(RegExp(r"[’']"), '')
      .replaceAll(RegExp(r'[^\p{L}\p{M}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (t.isEmpty || t.length > 40) return false;
  const phrases = [
    'i dont know', 'dont know', 'i do not know', 'idk', 'no idea', 'not sure', 'im not sure',
    'i am not sure', 'no clue', 'i have no idea', 'dunno',
    'pata nahi', 'pata nahin', 'nahi pata', 'nahin pata', 'mujhe nahi pata', 'mujhe pata nahi',
    'maloom nahi', 'malum nahi', 'nahi maloom', 'nahi malum', 'pta nhi', 'pata nhi', 'nhi pata',
    'पता नहीं', 'नहीं पता', 'मुझे नहीं पता', 'मुझे पता नहीं', 'मालूम नहीं', 'नहीं मालूम',
  ];
  return phrases.any((p) => t == p || t.startsWith('$p ') || t.endsWith(' $p') || t.contains(' $p '));
}

/// Words in a phrase, for "is this short enough to check?".
int wordCount(String text) => text.trim().isEmpty ? 0 : text.trim().split(RegExp(r'\s+')).length;

/// 12 → "12", 9.67 → "9.7", 0.33 → "0.3".
String fmtCredits(num c) {
  final rounded = (c * 10).round() / 10;
  return rounded == rounded.roundToDouble() ? rounded.round().toString() : rounded.toStringAsFixed(1);
}
