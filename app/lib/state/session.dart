import '../cast.dart';
import '../models.dart';

/// What an interview is set up with: the role, the panel, the language and the round.
class ClassSetup {
  const ClassSetup({
    required this.topic,
    required this.concepts,
    required this.level,
    required this.language,
    required this.cohort,
    required this.students,
    this.prep = Prep.empty,
    this.round = Round.general,
    this.assignmentId,
    this.assignmentTitle,
    this.customerComplaint,
    this.practical,
  }) : kind = customerComplaint == null ? PracticeKind.interview : PracticeKind.customerCall;

  const ClassSetup.customerCall({
    required this.topic,
    required this.customerComplaint,
    required this.language,
    required this.level,
    this.assignmentId,
    this.assignmentTitle,
  }) : kind = PracticeKind.customerCall,
       students = customerCast,
       concepts = const [],
       cohort = Cohort.study,
       practical = 100,
       round = Round.general,
       prep = Prep.empty;

  final PracticeKind kind;
  bool get isCustomerCall => kind == PracticeKind.customerCall;
  bool get canReplay => !isCustomerCall || customerComplaint?.trim().isNotEmpty == true;
  String get title => assignmentTitle ?? topic;

  /// How much of the interview is practical (doing) rather than theory (knowing), 0 to 100. Null: the panel picks.
  final int? practical;

  /// A check a manager scheduled: its questions, material and pass bar apply.
  final String? assignmentId;
  final String? assignmentTitle;
  final String? customerComplaint;

  final String topic;
  final List<Concept> concepts;
  final Level level;
  final Lang language;
  final Cohort cohort;
  final List<Student> students;

  /// The CV, job description and notes the panel prepares from.
  final Prep prep;

  /// The kind of round.
  final Round round;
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
