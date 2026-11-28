import 'models.dart';

/// The default room. Names, voices and portraits are all editable.
const defaultCast = <Student>[
  Student(
    id: 'kiara',
    name: 'Kiara',
    background: 'a confident classmate',
    voice: 'Leda',
    style: Style.trap,
    portrait: 'assets/portraits/kiara.jpg',
    tone: Tone.playful,
  ),
  Student(
    id: 'iyer',
    name: 'Dr. Iyer',
    background: 'a retired professor',
    voice: 'Charon',
    style: Style.edge,
    portrait: 'assets/portraits/iyer.jpg',
    strictness: Strictness.tough,
    tone: Tone.blunt,
  ),
  Student(
    id: 'aarav',
    name: 'Aarav',
    background: 'a 15-year-old school student',
    voice: 'Puck',
    style: Style.jargon,
    portrait: 'assets/portraits/aarav.jpg',
  ),
  Student(
    id: 'tanmay',
    name: 'Tanmay',
    background: 'a careful note-taker',
    voice: 'Orus',
    style: Style.step,
    portrait: 'assets/portraits/tanmay.jpg',
  ),
  Student(
    id: 'riya',
    name: 'Riya',
    background: 'someone who works in industry',
    voice: 'Aoede',
    style: Style.real,
    portrait: 'assets/portraits/riya.jpg',
    tone: Tone.blunt,
  ),
];

enum Cohort {
  study('Friendly room'),
  panel('Tough panel');

  const Cohort(this.label);
  final String label;

  String describe(List<Student> roster) {
    final n = pick(roster).length;
    return switch (this) {
      Cohort.study => '$n ${n == 1 ? 'person' : 'people'} · curious mix',
      Cohort.panel => '$n tough critic${n == 1 ? '' : 's'}',
    };
  }

  /// The students in the room for this cohort.
  List<Student> pick(List<Student> roster) => switch (this) {
        Cohort.study => roster,
        Cohort.panel => roster
            .where((s) => s.id != 'aarav')
            .map((s) => s.copyWith(strictness: Strictness.tough))
            .toList(),
      };
}

/// Most students in one class (the server takes up to 8).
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

/// The bundled photo a default student started with, if any.
String? originalPortrait(String id) {
  for (final s in defaultCast) {
    if (s.id == id) return s.portrait;
  }
  return null;
}

const voices = ['Puck', 'Charon', 'Kore', 'Fenrir', 'Aoede', 'Leda', 'Orus', 'Zephyr'];

const suggestedTopics = ['Why clothes dry', 'Gravity', 'Photosynthesis', 'Recursion'];
