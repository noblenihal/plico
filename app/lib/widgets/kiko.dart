import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Kiko, Plico's origami parrot. A supporting character: small, occasional,
/// never in the way.
///
/// On the sign-in page he watches the pointer anywhere on the page: his eye
/// follows it and he leans toward it, easing after it rather than snapping.
/// When the pointer comes close he perks up. A click makes him hop, flap and
/// say a line, and he keeps cheering while the pointer stays on him. Left
/// alone he bobs and blinks. Under reduced motion only the eye moves.
enum KikoPose {
  talk('assets/mascot/kiko_talk.png', 406 / 400),
  think('assets/mascot/kiko_think.png', 378 / 506),
  cheer('assets/mascot/kiko_cheer.png', 542 / 489);

  const KikoPose(this.asset, this.aspect);
  final String asset;
  final double aspect;
}

/// The interactive Kiko for the sign-in page.
class Kiko extends StatefulWidget {
  const Kiko({super.key, this.height = 120, this.lines = _lines});

  final double height;

  /// What he says when clicked, in turn.
  final List<String> lines;

  static const _lines = [
    'Ready when you are.',
    'Deep breath. Tell them about yourself.',
    'Practise here, shine there.',
    'The panel is friendlier than it looks.',
  ];

  @override
  State<Kiko> createState() => _KikoState();
}

class _KikoState extends State<Kiko> with TickerProviderStateMixin {
  // Where the eye sits on the standing pose, as fractions of the image.
  static const _eye = Offset(0.733, 0.120);
  static const _eyeR = 0.0189;
  // The neck fold the head turns on.
  static const _neck = Offset(0.670, 0.315);

  late final AnimationController _bob =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 3200))..repeat(reverse: true);
  late final AnimationController _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final Ticker _ease = createTicker(_follow);

  final _key = GlobalKey();

  /// Where he's looking (-1..1 each axis), easing toward [_target].
  Offset _look = Offset.zero;
  Offset _target = Offset.zero;

  /// 0..1: how close the pointer is (1 = right on him). He perks up as it rises.
  double _near = 0;
  double _nearTarget = 0;

  bool _blink = false;
  bool _hovered = false;
  bool _cheering = false;
  String? _line;
  int _next = 0;
  Timer? _blinkTimer;
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    _ease.start();
    _scheduleBlink();
  }

  void _scheduleBlink() {
    _blinkTimer = Timer(Duration(milliseconds: 2800 + math.Random().nextInt(2600)), () async {
      if (!mounted) return;
      setState(() => _blink = true);
      await Future<void>.delayed(const Duration(milliseconds: 130));
      if (!mounted) return;
      setState(() => _blink = false);
      _scheduleBlink();
    });
  }

  /// Every pointer event on the page, wherever it is.
  void _onPointer(PointerEvent e) {
    if (e is! PointerHoverEvent && e is! PointerMoveEvent && e is! PointerDownEvent) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final eye = box.localToGlobal(Offset(_eye.dx * box.size.width, _eye.dy * box.size.height));
    final d = e.position - eye;
    final len = d.distance;
    // Look direction, saturating at ~200 px away.
    _target = len < 1 ? Offset.zero : d / math.max(len, 200) * math.min(1, len / 40);
    // Closeness: 1 within 30 px of him, 0 beyond 220 px.
    final centre = box.localToGlobal(box.size.center(Offset.zero));
    final dist = (e.position - centre).distance - box.size.shortestSide / 2;
    _nearTarget = (1 - (dist - 30) / 190).clamp(0.0, 1.0);
  }

  /// Eases the look and the closeness toward their targets, every frame.
  void _follow(Duration _) {
    final look = Offset.lerp(_look, _target, 0.12)!;
    final near = _near + (_nearTarget - _near) * 0.1;
    if ((look - _look).distance > 0.002 || (near - _near).abs() > 0.002) {
      setState(() {
        _look = look;
        _near = near;
      });
    }
  }

  void _poke() {
    final reduce = MediaQuery.of(context).disableAnimations;
    setState(() {
      _cheering = true;
      _line = widget.lines[_next % widget.lines.length];
      _next++;
    });
    if (!reduce) unawaited(_hop.forward(from: 0));
    _settleTimer?.cancel();
    // With a mouse he cheers until the pointer leaves; on touch, for a moment.
    if (!_hovered) _settleLater(const Duration(milliseconds: 2400));
  }

  void _settleLater(Duration after) {
    _settleTimer?.cancel();
    _settleTimer = Timer(after, () {
      if (mounted && !_hovered) {
        setState(() {
          _cheering = false;
          _line = null;
        });
      }
    });
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _ease.dispose();
    _blinkTimer?.cancel();
    _settleTimer?.cancel();
    _bob.dispose();
    _hop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.of(context).disableAnimations;
    final h = widget.height;
    final w = h * KikoPose.talk.aspect;
    final pose = _cheering ? KikoPose.cheer : KikoPose.talk;

    // The head turns on the neck fold: up to 6° toward the pointer, beak up when
    // it's above him. The eye turns with the head.
    final nod = reduce ? 0.0 : (_look.dy * 0.105 + _look.dx * 0.02).clamp(-0.105, 0.105);
    final bird = SizedBox(
      key: _key,
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: _cheering
            ? [Positioned.fill(child: Image.asset(pose.asset, fit: BoxFit.contain, alignment: Alignment.bottomCenter))]
            : [
                Positioned.fill(child: Image.asset('assets/mascot/kiko_talk_body.png', fit: BoxFit.fill)),
                Positioned.fill(
                  child: Transform(
                    alignment: Alignment.topLeft,
                    origin: Offset(_neck.dx * w, _neck.dy * h),
                    transform: Matrix4.rotationZ(nod),
                    child: Stack(
                      children: [
                        Positioned.fill(child: Image.asset('assets/mascot/kiko_talk_head.png', fit: BoxFit.fill)),
                        Positioned.fill(child: CustomPaint(painter: _EyePainter(_look, _blink))),
                      ],
                    ),
                  ),
                ),
              ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        AnimatedOpacity(
          opacity: _line == null ? 0 : 1,
          duration: const Duration(milliseconds: 180),
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: C.surface2,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: C.border),
            ),
            child: Text(_line ?? ' ', style: sans(size: 13, color: C.text)),
          ),
        ),
        Semantics(
          button: true,
          label: 'Kiko, the Plico parrot',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) {
              _hovered = true;
              _settleTimer?.cancel();
            },
            onExit: (_) {
              _hovered = false;
              if (_cheering) _settleLater(const Duration(milliseconds: 600));
            },
            child: GestureDetector(
              onTap: _poke,
              child: AnimatedBuilder(
                animation: Listenable.merge([_bob, _hop]),
                builder: (_, child) {
                  if (reduce) return child!;
                  final bob = (Curves.easeInOut.transform(_bob.value) - 0.5) * 3 * (1 - _near);
                  final hop = -math.sin(_hop.value * math.pi) * 14;
                  final perk = -_near * 5; // rises a little as the pointer comes close
                  final lean = _look.dx * 0.07; // leans toward the pointer
                  return Transform.translate(
                    offset: Offset(0, bob + hop + perk),
                    child: Transform.rotate(
                      angle: lean,
                      alignment: Alignment.bottomCenter,
                      child: Transform.scale(scale: 1 + _near * 0.04, alignment: Alignment.bottomCenter, child: child),
                    ),
                  );
                },
                child: bird,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Paints a pupil over the art's eye that moves toward the pointer, and blinks.
class _EyePainter extends CustomPainter {
  _EyePainter(this.look, this.blink);
  final Offset look;
  final bool blink;

  static const _head = Color(0xFFFB724E);
  static const _pupil = Color(0xFF12203B);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(_KikoState._eye.dx * size.width, _KikoState._eye.dy * size.height);
    final r = _KikoState._eyeR * size.width;
    // Cover the painted eye, then draw the moving one.
    canvas.drawCircle(c, r * 1.25, Paint()..color = _head);
    final p = c + Offset(look.dx * r * 0.5, look.dy * r * 0.5);
    if (blink) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: r * 2.1, height: r * 0.35), Radius.circular(r)),
        Paint()..color = _pupil,
      );
    } else {
      canvas.drawCircle(p, r, Paint()..color = _pupil);
      canvas.drawCircle(p + Offset(-r * 0.35, -r * 0.35), r * 0.28, Paint()..color = C.cream);
    }
  }

  @override
  bool shouldRepaint(_EyePainter old) => old.look != look || old.blink != blink;
}

/// Kiko thinking: keeps a loading state company. Still under reduced motion.
class KikoThinking extends StatefulWidget {
  const KikoThinking({super.key, this.height = 56});
  final double height;

  @override
  State<KikoThinking> createState() => _KikoThinkingState();
}

class _KikoThinkingState extends State<KikoThinking> with SingleTickerProviderStateMixin {
  late final AnimationController _tilt =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);

  @override
  void dispose() {
    _tilt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.of(context).disableAnimations;
    final img = Image.asset(
      KikoPose.think.asset,
      height: widget.height,
      width: widget.height * KikoPose.think.aspect,
      semanticLabel: 'Kiko is thinking',
    );
    if (reduce) return img;
    return AnimatedBuilder(
      animation: _tilt,
      builder: (_, child) => Transform.rotate(
        angle: (Curves.easeInOut.transform(_tilt.value) - 0.5) * 0.12,
        alignment: Alignment.bottomCenter,
        child: child,
      ),
      child: img,
    );
  }
}

/// Kiko cheering, small, for the report's good moments.
class KikoCheer extends StatelessWidget {
  const KikoCheer({super.key, this.height = 64});
  final double height;

  @override
  Widget build(BuildContext context) => Image.asset(
        KikoPose.cheer.asset,
        height: height,
        width: height * KikoPose.cheer.aspect,
        semanticLabel: 'Kiko cheering',
      );
}
