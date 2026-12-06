import 'models.dart';

/// The default interview panel. The first panelist leads and asks the opening
/// question. Names, voices, portraits and how each one interviews are all editable.
const customerCast = <Student>[
  Student(id: 'customer', name: 'Customer', background: 'Flinkit shopper calling about an order',
    voice: 'Sadachbia', style: Style.custom, portrait: 'assets/portraits/mature-customer.jpg',
    customStyle: 'A customer calling support. Respond naturally to the support agent.'),
];

const defaultCast = <Student>[
  Student(
    id: 'riya',
    name: 'Riya',
    background: 'HR partner',
    voice: 'Achernar',
    style: Style.hr,
    portrait: 'assets/portraits/riya.jpg',
  ),
  Student(
    id: 'tanmay',
    name: 'Tanmay',
    background: 'the hiring manager',
    voice: 'Sadachbia',
    style: Style.real,
    portrait: 'assets/portraits/tanmay.jpg',
  ),
  Student(
    id: 'iyer',
    name: 'Dr. Iyer',
    background: 'a senior domain expert',
    voice: 'Charon',
    style: Style.edge,
    portrait: 'assets/portraits/iyer.jpg',
    strictness: Strictness.tough,
    tone: Tone.blunt,
  ),
  Student(
    id: 'kiara',
    name: 'Kiara',
    background: 'a senior teammate who plays sceptic',
    voice: 'Sulafat',
    style: Style.trap,
    portrait: 'assets/portraits/kiara.jpg',
    tone: Tone.blunt,
  ),
];

enum Cohort {
  study('Friendly panel'),
  panel('Tough panel');

  const Cohort(this.label);
  final String label;

  String describe(List<Student> roster) {
    final n = pick(roster).length;
    return switch (this) {
      Cohort.study => '$n ${n == 1 ? 'interviewer' : 'interviewers'}, fair and friendly',
      Cohort.panel => '$n ${n == 1 ? 'interviewer' : 'interviewers'}, all of them tough',
    };
  }

  /// The students in the room for this cohort.
  List<Student> pick(List<Student> roster) => switch (this) {
        Cohort.study => roster,
        Cohort.panel => roster
            .map((s) => s.copyWith(strictness: Strictness.tough))
            .toList(),
      };
}

/// Most panelists in one interview (the server takes up to 8).
const maxStudents = 8;

/// A fresh student for the roster: a voice and a questioning style nobody has yet.
Student newStudent(List<Student> roster) {
  final usedVoices = roster.map((s) => s.voice).toSet();
  final usedStyles = roster.map((s) => s.style).toSet();
  return Student(
    id: 's${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
    name: 'New member',
    background: '',
    voice: voices.firstWhere((v) => !usedVoices.contains(v), orElse: () => voices.first),
    style: Style.values.firstWhere((st) => st != Style.custom && !usedStyles.contains(st), orElse: () => Style.step),
  );
}

/// A ready-made panel: interviewer personalities to practise with, picked on the
/// Panel tab. Using one replaces the current panel; every member stays editable.
class PanelPreset {
  const PanelPreset(this.id, this.name, this.blurb, this.members);
  final String id;
  final String name;
  final String blurb;
  final List<Student> members;
}

const _riya = Student(id: 'riya', name: 'Riya', background: 'HR partner', voice: 'Achernar', style: Style.hr, portrait: 'assets/portraits/riya.jpg');
const _tanmay = Student(id: 'tanmay', name: 'Tanmay', background: 'the hiring manager', voice: 'Sadachbia', style: Style.real, portrait: 'assets/portraits/tanmay.jpg');
const _iyer = Student(id: 'iyer', name: 'Dr. Iyer', background: 'a senior domain expert', voice: 'Charon', style: Style.edge, portrait: 'assets/portraits/iyer.jpg', strictness: Strictness.tough, tone: Tone.blunt);
const _kiara = Student(id: 'kiara', name: 'Kiara', background: 'a senior teammate who plays sceptic', voice: 'Sulafat', style: Style.trap, portrait: 'assets/portraits/kiara.jpg', tone: Tone.blunt);

const panelPresets = <PanelPreset>[
  PanelPreset('full', 'Full panel', 'HR, the hiring manager, a domain expert and a sceptic', defaultCast),
  PanelPreset('hr', 'Friendly HR round', 'Your story, your motivation, and what you owned', [_riya, _tanmay]),
  PanelPreset('one-hr', 'One-on-one with HR', 'Just Riya: a calm conversation about you', [_riya]),
  PanelPreset('one-manager', 'One-on-one with the hiring manager', 'Just Tanmay: your work, your impact', [_tanmay]),
  PanelPreset('one-expert', 'One-on-one with an expert', 'Just Dr. Iyer: depth on the skills the role needs', [_iyer]),
  PanelPreset('technical', 'Technical round', 'Depth, trade-offs, and a sceptic who pushes back', [
    _iyer,
    Student(id: 'tanmay', name: 'Tanmay', background: 'a senior engineer', voice: 'Sadachbia', style: Style.step, portrait: 'assets/portraits/tanmay.jpg'),
    _kiara,
  ]),
  PanelPreset('psu', 'Government or PSU board', 'A formal Indian interview board: background, awareness, ethics', [
    Student(
      id: 'raghavan', name: 'Mr. Raghavan', background: 'chairperson of a government interview board',
      voice: 'Sadachbia', style: Style.custom, portrait: 'assets/portraits/raghavan.jpg', tone: Tone.blunt,
      customStyle: 'A formal Indian interview board chair. Asks about your background, your home state and education, '
          'current affairs relevant to the role, why public service, and situational and ethical judgement.',
    ),
    Student(id: 'kulkarni', name: 'Mrs. Kulkarni', background: 'HR and administration member of the board', voice: 'Sulafat', style: Style.hr, portrait: 'assets/portraits/kulkarni.jpg'),
    _iyer,
  ]),
  PanelPreset('it', 'IT services campus round', 'Fundamentals, your final-year project, and HR', [
    Student(
      id: 'dsouza', name: "Mr. D'Souza", background: 'technical lead at a large Indian IT services company',
      voice: 'Charon', style: Style.custom, portrait: 'assets/portraits/dsouza.jpg',
      customStyle: 'A campus recruiter for an IT services company. Asks about programming fundamentals, OOP, DBMS and '
          'SQL, a walk-through of your final-year project, and how you learn new technologies.',
    ),
    _riya,
  ]),
  PanelPreset('startup', 'Startup founder', 'An Indian founder who hires for ownership and speed', [
    Student(
      id: 'arjun', name: 'Arjun', background: 'founder of a Bengaluru startup',
      voice: 'Sadachbia', style: Style.custom, portrait: 'assets/portraits/arjun.jpg', tone: Tone.playful,
      customStyle: 'A startup founder. Wants ownership, bias for action and scrappiness: what you built end to end, '
          'a time you shipped fast with little help, why a startup and why now, and how you handle ambiguity.',
    ),
    _kiara,
  ]),
  PanelPreset('consulting', 'Consulting case interview', 'A British partner who wants structure and numbers', [
    Student(
      id: 'eleanor', name: 'Eleanor', background: 'partner at a London consulting firm',
      voice: 'Sulafat', style: Style.custom, portrait: 'assets/portraits/eleanor.jpg',
      customStyle: 'A management consulting partner running a case interview. Gives a short business problem, '
          'asks you to structure it, make a quick estimate, state a hypothesis and give a recommendation. Polite, '
          'precise, and probes any number you state.',
    ),
    _tanmay,
  ]),
  PanelPreset('bigtech', 'US big-tech loop', 'An American hiring manager and a bar raiser', [
    Student(
      id: 'jordan', name: 'Jordan', background: 'hiring manager at a US tech company',
      voice: 'Charon', style: Style.real, portrait: 'assets/portraits/jordan.jpg',
    ),
    Student(
      id: 'sam', name: 'Sam', background: 'bar raiser at a US tech company',
      voice: 'Achernar', style: Style.custom, portrait: 'assets/portraits/sam.jpg', strictness: Strictness.tough,
      customStyle: 'The bar raiser. Asks "tell me about a time" questions about leadership, disagreement and '
          'failure, and keeps asking for the data: what you measured, what changed, what you would do differently.',
    ),
  ]),
];

/// The bundled photo a default student started with, if any.
String? originalPortrait(String id) {
  for (final s in [...defaultCast, for (final p in panelPresets) ...p.members]) {
    if (s.id == id) return s.portrait;
  }
  return null;
}

const voices = ['Achernar', 'Sulafat', 'Charon', 'Sadachbia', 'Puck', 'Kore', 'Fenrir', 'Aoede', 'Leda', 'Orus', 'Zephyr', 'Laomedeia', 'Despina', 'Achird', 'Alnilam', 'Algieba'];

const suggestedTopics = ['Software engineer', 'Product manager', 'Data analyst', 'Final-year project viva'];
