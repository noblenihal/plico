import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';
import 'common.dart';

/// A camera-off participant tile: portrait, name plate, hand badge.
class StudentTile extends StatelessWidget {
  const StudentTile({
    super.key,
    required this.student,
    required this.speaking,
    required this.thinking,
    required this.active,
    required this.handCount,
    required this.severity,
    required this.onlySkipped,
    required this.satisfied,
    required this.textMode,
    required this.onTap,
    this.mood,
    this.upNext = false,
    this.takingNotes = false,
  });

  /// This interviewer asks next.
  final bool upNext;

  /// The candidate is answering someone else: this one is listening and noting.
  final bool takingNotes;

  /// How this interviewer just reacted (shown for a few seconds), or null.
  final String? mood;

  final Student student;
  final bool speaking;
  final bool thinking;
  final bool active;
  final int handCount;
  final int severity;
  final bool onlySkipped;
  final bool satisfied;
  final bool textMode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final state = speaking
        ? 'speaking'
        : thinking
            ? 'thinking'
            : handCount > 0
                ? '$handCount question${handCount == 1 ? '' : 's'} waiting${onlySkipped ? ', put off for later' : ''}'
                : satisfied
                    ? 'satisfied'
                    : 'listening';
    return Semantics(
      label: '${student.name}, $state',
      button: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          decoration: BoxDecoration(
            color: C.surface1,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(
              color: speaking
                  ? C.amber
                  : active
                      ? C.amber.withValues(alpha: 0.45)
                      : C.border,
              width: 2, // constant, so the tile never shifts when it lights up
            ),
            boxShadow: speaking
                ? [BoxShadow(color: C.amber.withValues(alpha: 0.35), blurRadius: 16)]
                : const [],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(R.lg - 1),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (tileImage(student.portrait) case final image?) ...[
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Image(image: image, fit: BoxFit.cover, gaplessPlayback: true),
                  ),
                  const ColoredBox(color: Color(0x40000000)),
                  Image(image: image, fit: BoxFit.contain, gaplessPlayback: true),
                ]
                else
                  Center(child: Portrait(student: student, size: 72)),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x33000000), Color(0x00000000), Color(0x99000000)],
                      stops: [0, 0.45, 1],
                    ),
                  ),
                ),
                if (speaking)
                  const Positioned(top: 8, left: 8, child: _Wave())
                else if (thinking)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: _Chip(
                      icon: Icons.more_horiz,
                      text: textMode ? 'typing…' : 'thinking…',
                      color: C.sky,
                    ),
                  ),
                if (!speaking && !thinking && moodLabel(mood) == null && upNext)
                  const Positioned(top: 8, left: 8, child: _Chip(icon: Icons.arrow_forward, text: 'up next', color: C.amberLight))
                else if (!speaking && !thinking && moodLabel(mood) == null && takingNotes)
                  const Positioned(top: 8, left: 8, child: _Chip(icon: Icons.edit_note, text: 'taking notes', color: C.subtle)),
                if (!speaking && !thinking && moodLabel(mood) != null)
                  Positioned(top: 8, left: 8, child: _Chip(icon: moodIcon(mood!), text: moodLabel(mood)!, color: moodColor(mood))),
                if (handCount > 0)
                  Positioned(top: 8, right: 8, child: _HandBadge(count: handCount, severity: severity, skipped: onlySkipped))
                else if (satisfied)
                  const Positioned(
                    top: 8,
                    right: 8,
                    child: _Chip(icon: Icons.check, text: 'got it', color: C.emeraldLight),
                  ),
                Positioned(
                  left: 8,
                  bottom: 8,
                  right: 8,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _NamePlate(name: student.name, speaking: speaking),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The teacher's own tile. Muted is unmistakable: red, with a crossed-out mic.
class YouTile extends StatelessWidget {
  const YouTile({
    super.key,
    required this.listening,
    required this.level,
    required this.textMode,
    required this.muted,
    this.picture = '',
    this.displayName = 'You',
  });
  final bool listening;
  final double level;
  final bool textMode;
  final bool muted;
  final String picture;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final off = muted && !textMode && !listening;
    final state = textMode ? 'typing' : off ? 'muted' : listening ? 'recording' : 'mic paused';
    return Semantics(
      label: '$displayName, $state',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: C.surface2,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(
            color: off ? C.coral.withValues(alpha: 0.7) : listening ? C.emerald : C.border,
            width: 2,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final size = (math.min(box.maxWidth, box.maxHeight) * 0.45).clamp(32.0, 68.0);
            final name = off ? 'Muted' : displayName;
            return Stack(
              children: [
                Center(
                  child: VoiceRing(
                    size: size,
                    level: level,
                    active: listening,
                    child: YouAvatar(size: size, picture: picture),
                  ),
                ),
                if (off)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: const BoxDecoration(color: C.coral, shape: BoxShape.circle),
                      child: const Icon(Icons.mic_off, size: 14, color: C.text),
                    ),
                  ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(color: const Color(0xB3090D16), borderRadius: BorderRadius.circular(8)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            textMode
                                ? Icons.keyboard_outlined
                                : off
                                    ? Icons.mic_off
                                    : listening
                                        ? Icons.mic
                                        : Icons.mic_none,
                            size: 15,
                            color: off ? C.coral : listening ? C.emeraldLight : C.subtle,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              name,
                              overflow: TextOverflow.ellipsis,
                              style: sans(size: 13, weight: FontWeight.w500, color: off ? C.coral : C.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _NamePlate extends StatelessWidget {
  const _NamePlate({required this.name, required this.speaking});
  final String name;
  final bool speaking;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(color: const Color(0xB3090D16), borderRadius: BorderRadius.circular(8)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(speaking ? Icons.mic : Icons.mic_off, size: 15, color: speaking ? C.amberLight : C.subtle),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(size: 13, weight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
}

class _HandBadge extends StatelessWidget {
  const _HandBadge({required this.count, required this.severity, required this.skipped});
  final int count;
  final int severity;
  final bool skipped;

  @override
  Widget build(BuildContext context) {
    final color = skipped ? C.rose : severityColor(severity);
    final fg = skipped || severity < 3 ? const Color(0xFF1A1200) : C.text;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 6)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(skipped ? Icons.schedule : Icons.chat_bubble_outline, size: 14, color: fg),
          const SizedBox(width: 4),
          Text(
            skipped ? 'later' : count > 1 ? '$count questions' : 'has a question',
            style: sans(size: 12.5, weight: FontWeight.w700, color: fg),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xB3090D16), borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(text, style: sans(size: 12, weight: FontWeight.w500, color: color)),
          ],
        ),
      );
}

/// Animated speaking bars. Static when the system asks for reduced motion.
class _Wave extends StatefulWidget {
  const _Wave();

  @override
  State<_Wave> createState() => _WaveState();
}

class _WaveState extends State<_Wave> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      decoration: BoxDecoration(color: const Color(0xB3090D16), borderRadius: BorderRadius.circular(999)),
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                width: 3,
                height: 6 + 8 * (0.5 + 0.5 * math.sin((_c.value * 2 * math.pi) + i * 1.3)).abs(),
                decoration: BoxDecoration(color: C.amberLight, borderRadius: BorderRadius.circular(2)),
              ),
          ],
        ),
      ),
    );
  }
}


/// A few words for an interviewer's reaction, shown on their tile.
String? moodLabel(String? mood) => switch (mood) {
      'satisfied' => 'satisfied',
      'confused' => 'confused',
      'wants_clarity' => 'wants clarity',
      'not_convinced' => 'not convinced',
      'annoyed' => 'annoyed',
      'hinting' => 'giving a hint',
      _ => null,
    };

IconData moodIcon(String mood) => switch (mood) {
      'satisfied' => Icons.check,
      'confused' => Icons.help_outline,
      'wants_clarity' => Icons.search,
      'not_convinced' => Icons.thumb_down_alt_outlined,
      'annoyed' => Icons.priority_high,
      _ => Icons.lightbulb_outline,
    };

Color moodColor(String? mood) => switch (mood) {
      'satisfied' => C.emeraldLight,
      'annoyed' || 'not_convinced' => C.coral,
      'hinting' => C.amberLight,
      _ => C.sky,
    };
