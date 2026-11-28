import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../cast.dart';
import '../models.dart';
import '../services/voice.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class StudentsTab extends StatelessWidget {
  const StudentsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.fromLTRB(isWide(context) ? 40 : 16, isWide(context) ? 28 : 16, isWide(context) ? 40 : 16, 32),
        children: [
          Row(
            children: [
              Text('Your audience', style: sans(size: isWide(context) ? 30 : 24, weight: FontWeight.w600)),
              const SizedBox(width: 10),
              Text('${app.roster.length} of $maxStudents', style: sans(size: 14, color: C.subtle)),
              const Spacer(),
              TextButton.icon(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Reset your audience?'),
                      content: const Text('Every name, photo, voice and personality goes back to the default cast.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset')),
                      ],
                    ),
                  );
                  if (ok == true) app.resetRoster();
                },
                icon: const Icon(Icons.restart_alt, size: 18),
                label: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Each person catches a different way an answer can fall short. Tap one to change who they are, '
            'how they sound or their photo.',
            style: sans(size: 14, color: C.subtle),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
          for (final s in app.roster)
            SizedBox(
              width: isWide(context) ? 420 : double.infinity,
              child: Material(
                color: C.surface1,
                borderRadius: BorderRadius.circular(R.lg),
                child: InkWell(
                  borderRadius: BorderRadius.circular(R.lg),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => StudentEditor(student: s)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Portrait(student: s, size: 56, square: true),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.name, style: sans(size: 16, weight: FontWeight.w600)),
                              Text(s.background, style: sans(size: 13, color: C.subtle)),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  _Tag(s.style.label, C.amberLight),
                                  _Tag(s.strictness.label, C.subtle),
                                  _Tag(s.voice, C.sky),
                                ],
                              ),
                            ],
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Options for ${s.name}',
                          icon: const Icon(Icons.more_vert, color: C.subtle),
                          onSelected: (v) {
                            if (v == 'edit') {
                              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StudentEditor(student: s)));
                            } else {
                              confirmRemoveStudent(context, s);
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(
                              value: 'remove',
                              enabled: app.roster.length > 1,
                              child: const Text('Remove from audience'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
              if (app.roster.length < maxStudents)
                SizedBox(
                  width: isWide(context) ? 420 : double.infinity,
                  child: _AddCard(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => StudentEditor(student: newStudent(app.roster), isNew: true),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Asks first, then takes a student out of the class.
Future<bool> confirmRemoveStudent(BuildContext context, Student s) async {
  final app = context.read<AppState>();
  if (app.roster.length <= 1) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Remove ${s.name} from your audience?'),
      content: const Text('You can add people back any time, or reset to the default audience.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
      ],
    ),
  );
  if (ok != true) return false;
  app.removeStudent(s.id);
  return true;
}

class _AddCard extends StatelessWidget {
  const _AddCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.lg),
          onTap: onTap,
          child: Container(
            height: 84,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: C.borderStrong, width: 1.5),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.person_add_alt_1_outlined, color: C.amber),
                const SizedBox(width: 10),
                Text('Add someone', style: sans(size: 15, weight: FontWeight.w600, color: C.amber)),
              ],
            ),
          ),
        ),
      );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(text, style: sans(size: 12, weight: FontWeight.w500, color: color)),
      );
}

class StudentEditor extends StatefulWidget {
  const StudentEditor({super.key, required this.student, this.isNew = false});
  final Student student;

  /// Not in the class yet: Save adds them.
  final bool isNew;

  @override
  State<StudentEditor> createState() => _StudentEditorState();
}

class _StudentEditorState extends State<StudentEditor> {
  late Student _s = widget.student;
  late final _name = TextEditingController(text: _s.name);
  late final _background = TextEditingController(text: _s.background);
  late final _custom = TextEditingController(text: _s.customStyle);
  Voice? _voice;
  bool _previewing = false;

  @override
  void dispose() {
    _name.dispose();
    _background.dispose();
    _custom.dispose();
    _voice?.dispose();
    super.dispose();
  }

  Student get _current => _s.copyWith(
        name: _name.text.trim().isEmpty ? widget.student.name : _name.text.trim(),
        background: _background.text.trim(),
        customStyle: _custom.text.trim(),
      );

  /// A photo from the gallery, shrunk and kept on this device only.
  Future<void> _pickPhoto() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 480,
        maxHeight: 480,
        imageQuality: 82,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 700 * 1024) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That photo is too large. Try another one.')),
        );
        return;
      }
      final mime = file.mimeType ?? (file.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
      setState(() => _s = _s.copyWith(portrait: 'data:$mime;base64,${base64Encode(bytes)}'));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't open your photos.")));
    }
  }

  void _resetPhoto() => setState(() => _s = _s.copyWith(portrait: originalPortrait(_s.id) ?? ''));

  Future<void> _preview(AppState app) async {
    if (app.credits <= 0) return;
    final s = _current;
    setState(() => _previewing = true);
    final voice = _voice ??= Voice(app.api, (c) => app.setBalance(c.balance));
    final ok = await voice.speak("Hi, I'm ${s.name}. I'll be in your audience today.", s);
    if (!mounted) return;
    setState(() => _previewing = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't play the voice preview.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: C.background,
        title: Text(
          widget.isNew ? 'New audience member' : 'Edit ${widget.student.name}',
          style: sans(size: 18, weight: FontWeight.w600),
        ),
        actions: [
          TextButton(
            onPressed: () {
              widget.isNew ? app.addStudent(_current) : app.updateStudent(_current);
              Navigator.pop(context);
            },
            child: Text(widget.isNew ? 'Add' : 'Save'),
          ),
        ],
      ),
      body: ListView(
        // Bottom padding clears the phone's navigation bar, so nothing hides behind it.
        padding: EdgeInsets.fromLTRB(
          isWide(context) ? (MediaQuery.sizeOf(context).width - 720) / 2 : 16,
          8,
          isWide(context) ? (MediaQuery.sizeOf(context).width - 720) / 2 : 16,
          MediaQuery.viewPaddingOf(context).bottom + 32,
        ),
        children: [
          Center(
            child: Semantics(
              button: true,
              label: 'Change photo',
              child: GestureDetector(
                onTap: _pickPhoto,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Portrait(student: _s, size: 108),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: C.amber,
                          shape: BoxShape.circle,
                          border: Border.all(color: C.background, width: 3),
                        ),
                        child: const Icon(Icons.photo_camera_outlined, size: 18, color: Color(0xFF2A1700)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: _pickPhoto,
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Choose from gallery'),
                ),
                if (_s.portrait != (originalPortrait(_s.id) ?? ''))
                  TextButton(
                    onPressed: _resetPhoto,
                    child: Text(originalPortrait(_s.id) != null ? 'Use original photo' : 'Remove photo'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _Field(label: 'Name', controller: _name),
          _Field(label: 'Who they are', controller: _background, hint: 'e.g. a Class 8 student, an interviewer, a senior engineer'),
          const SizedBox(height: 8),
          SectionLabel(
            'Voice',
            trailing: TextButton.icon(
              onPressed: _previewing ? null : () => _preview(app),
              icon: _previewing
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_circle_outline, size: 18),
              label: const Text('Preview'),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final v in voices)
                ChoiceChip(
                  label: Text(v),
                  selected: _s.voice == v,
                  onSelected: (_) => setState(() => _s = _s.copyWith(voice: v)),
                ),
            ],
          ),
          const SizedBox(height: 24),
          const SectionLabel('Questioning style'),
          RadioGroup<Style>(
            groupValue: _s.style,
            onChanged: (v) => setState(() => _s = _s.copyWith(style: v)),
            child: Column(
              children: [
                for (final st in Style.values)
                  RadioListTile<Style>(
                    contentPadding: EdgeInsets.zero,
                    value: st,
                    activeColor: C.amber,
                    title: Text(st.label, style: sans(size: 15, weight: FontWeight.w600)),
                    subtitle: Text(st.blurb, style: sans(size: 13, color: C.subtle)),
                  ),
              ],
            ),
          ),
          if (_s.style == Style.custom)
            _Field(
              label: 'Describe how they question',
              controller: _custom,
              hint: 'e.g. a nervous first-year who is scared of maths',
              maxLines: 3,
            ),
          const SizedBox(height: 16),
          const SectionLabel('Strictness'),
          Segmented<Strictness>(
            values: Strictness.values,
            selected: _s.strictness,
            label: (v) => v.label,
            onChanged: (v) => setState(() => _s = _s.copyWith(strictness: v)),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Follow-ups before giving up'),
          Segmented<int>(
            values: const [0, 1, 2],
            selected: _s.persistence,
            label: (v) => '$v',
            onChanged: (v) => setState(() => _s = _s.copyWith(persistence: v)),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Tone'),
          Segmented<Tone>(
            values: Tone.values,
            selected: _s.tone,
            label: (v) => v.label,
            onChanged: (v) => setState(() => _s = _s.copyWith(tone: v)),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Language'),
          Segmented<Lang?>(
            values: const [null, ...Lang.values],
            selected: _s.language,
            label: (v) => v?.label ?? 'Class',
            dense: true,
            onChanged: (v) => setState(
              () => _s = v == null ? _s.copyWith(clearLanguage: true) : _s.copyWith(language: v),
            ),
          ),
          if (!widget.isNew && context.watch<AppState>().roster.length > 1) ...[
            const SizedBox(height: 28),
            OutlinedButton.icon(
              onPressed: () async {
                if (await confirmRemoveStudent(context, widget.student) && context.mounted) {
                  Navigator.pop(context);
                }
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: C.coral,
                side: BorderSide(color: C.coral.withValues(alpha: 0.6)),
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.person_remove_outlined),
              label: Text('Remove ${widget.student.name} from the audience'),
            ),
          ],
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.controller, this.hint, this.maxLines = 1});
  final String label;
  final TextEditingController controller;
  final String? hint;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: label_(context)),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(
              color: C.surface1,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: C.borderStrong),
            ),
            child: TextField(
              controller: controller,
              maxLines: maxLines,
              style: sans(size: 16),
              decoration: InputDecoration(hintText: hint),
            ),
          ),
        ],
      ),
    );
  }

  // `label` is shadowed by the field above.
  TextStyle label_(BuildContext _) => sans(size: 12, weight: FontWeight.w600, color: C.subtle, spacing: 1.2);
}
