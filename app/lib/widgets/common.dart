import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';

/// Pill-shaped segmented control from the design (Language, Difficulty, modes).
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
    this.dense = false,
  });

  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: C.border),
      ),
      child: Row(
        children: [
          for (final v in values)
            Expanded(
              child: Semantics(
                button: true,
                selected: v == selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: EdgeInsets.symmetric(vertical: dense ? 8 : 11),
                    decoration: BoxDecoration(
                      color: v == selected ? C.surface2 : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      label(v),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(
                        size: dense ? 13 : 15,
                        weight: v == selected ? FontWeight.w600 : FontWeight.w400,
                        color: v == selected ? C.text : C.subtle,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Credits counter, e.g. the "450" pill in the home header.
class CreditPill extends StatelessWidget {
  const CreditPill({super.key, required this.text, this.color = C.emeraldLight, this.onTap});
  final String text;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Credits: $text',
      button: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: C.surface2,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: C.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.toll_outlined, size: 16, color: color),
              const SizedBox(width: 6),
              Text(text, style: mono(size: 13, color: color, weight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A student's face, or their initials when there is no portrait.
final _portraits = <String, ImageProvider>{};

/// A student's photo: a bundled asset, or one picked from the gallery (kept on the
/// device as a data URI). Null when they have none.
/// The picture for a call tile: the built-in interviewers have a 16:9 webcam
/// frame next to their square portrait; anyone else uses their own photo.
ImageProvider? tileImage(String portrait) {
  const dir = 'assets/portraits/';
  if (portrait.startsWith(dir) && !portrait.startsWith('${dir}wide/')) {
    return portraitImage('${dir}wide/${portrait.substring(dir.length)}');
  }
  return portraitImage(portrait);
}

ImageProvider? portraitImage(String portrait) {
  if (portrait.isEmpty) return null;
  return _portraits.putIfAbsent(
    portrait,
    () => portrait.startsWith('data:')
        ? MemoryImage(base64Decode(portrait.substring(portrait.indexOf(',') + 1)))
        : AssetImage(portrait),
  );
}

class Portrait extends StatelessWidget {
  const Portrait({super.key, required this.student, this.size = 40, this.square = false});
  final Student student;
  final double size;
  final bool square;

  @override
  Widget build(BuildContext context) {
    final radius = square ? BorderRadius.circular(R.lg) : BorderRadius.circular(size);
    final image = portraitImage(student.portrait);
    final child = image != null
        // Faces sit in the upper part of the photo: keep them in view when cropped.
        ? Image(image: image, fit: BoxFit.cover, alignment: const Alignment(0, -0.45), width: size, height: size, gaplessPlayback: true)
        : Container(
            color: C.surface3,
            alignment: Alignment.center,
            child: Text(
              student.initials,
              style: sans(size: size * 0.36, weight: FontWeight.w600),
            ),
          );
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(width: size, height: size, child: child),
    );
  }
}

/// The Plico logo mark on a small white tile, so its blues stay readable
/// on the dark app.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: Image.asset('assets/brand/mark.png', fit: BoxFit.contain, semanticLabel: 'Plico'),
      );
}

/// Desktop layout from this width up (the web and large tablets).
const wideBreakpoint = 900.0;
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= wideBreakpoint;

/// Centres [child] and caps its width, so phone layouts don't stretch on tablets.
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.width = 600});
  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child),
      );
}

/// A voice-level ring around [child] that pulses with the mic without changing
/// layout: the footprint is fixed and the ring only scales when painted.
class VoiceRing extends StatelessWidget {
  const VoiceRing({
    super.key,
    required this.size,
    required this.level,
    required this.active,
    required this.child,
  });

  final double size;
  final double level;
  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final ring = size + 16;
    return SizedBox(
      width: ring + 16,
      height: ring + 16,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedScale(
            scale: active && !still ? 1 + level.clamp(0.0, 1.0) * 0.14 : 1,
            duration: const Duration(milliseconds: 110),
            child: Container(
              width: ring,
              height: ring,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active ? C.emerald.withValues(alpha: 0.14) : Colors.transparent,
                border: Border.all(color: C.emerald.withValues(alpha: active ? 0.6 : 0.25), width: 2),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// The teacher's own avatar: their Google photo when there is one.
class YouAvatar extends StatelessWidget {
  const YouAvatar({super.key, this.size = 40, this.picture = ''});
  final double size;
  final String picture;

  @override
  Widget build(BuildContext context) {
    if (picture.isNotEmpty) {
      return ClipOval(
        child: Image.network(
          picture,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => YouAvatar(size: size),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [Color(0xFF3B2A12), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(Icons.person_rounded, size: size * 0.55, color: C.amberLight),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(child: Text(text, style: label(size: 13))),
          ?trailing,
        ],
      ),
    );
  }
}

/// Big pill button. [filled] uses the amber accent.
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = true,
    this.color = C.amber,
    this.foreground = const Color(0xFF2A1700),
    this.loading = false,
    this.height = 56,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool filled;
  final Color color;
  final Color foreground;
  final bool loading;
  final double height;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? foreground : C.text;
    final enabled = onPressed != null && !loading;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Opacity(
        opacity: enabled || loading ? 1 : 0.45,
        child: Material(
          color: filled ? color : C.surface1,
          shape: StadiumBorder(side: filled ? BorderSide.none : const BorderSide(color: C.borderStrong)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: enabled ? onPressed : null,
            child: SizedBox(
              height: height,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (loading)
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                    )
                  else if (icon != null)
                    Icon(icon, size: 20, color: fg),
                  if (loading || icon != null) const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(size: 16, weight: FontWeight.w600, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Doubt urgency chip: calm, raised, urgent.
class UrgencyChip extends StatelessWidget {
  const UrgencyChip(this.severity, {super.key});
  final int severity;

  @override
  Widget build(BuildContext context) {
    final (text, color) = switch (severity) {
      >= 3 => ('URGENT', C.coral),
      2 => ('RAISED', C.amber),
      _ => ('CALM', C.emerald),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: severity >= 3 ? Border.all(color: color) : null,
      ),
      child: Text(text, style: label(color: color, size: 10.5)),
    );
  }
}

Color severityColor(int severity) => switch (severity) {
      >= 3 => C.coral,
      2 => C.amber,
      _ => C.emerald,
    };

String timeAgo(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  return '${d.inDays} days ago';
}

String clock(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
