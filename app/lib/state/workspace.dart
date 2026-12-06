import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Who holds the shared board. Only one side writes at a time.
enum BoardOwner { none, panel, you }

enum BoardTab { sketch, code, notes }

/// One pen stroke on the sketch pad, in the pad's own coordinates (0..1).
class Stroke {
  Stroke(this.color, this.width, {this.erase = false});
  final Color color;
  final double width;
  final bool erase;
  final List<Offset> points = [];
}

/// The interview's shared workspace: a sketch pad, a code editor and notes,
/// shared by the candidate and the panel. While one side writes, the other waits.
class Workspace extends ChangeNotifier {
  final code = TextEditingController();
  final notes = TextEditingController();
  String language = 'Python';
  final List<Stroke> strokes = [];

  BoardOwner owner = BoardOwner.none;

  /// The sketch tool: the Plico pad, Excalidraw or draw.io.
  String sketchTool = 'pad';

  void setSketchTool(String tool) {
    sketchTool = tool;
    notifyListeners();
  }

  /// Who on the panel is writing, while [owner] is the panel.
  String writer = '';
  BoardTab tab = BoardTab.code;

  /// Whether anything is on the board.
  bool get isEmpty => code.text.trim().isEmpty && notes.text.trim().isEmpty && strokes.isEmpty;

  /// The candidate can write unless the panel holds the board.
  bool get candidateLocked => owner == BoardOwner.panel;

  void show(BoardTab t) {
    tab = t;
    notifyListeners();
  }

  /// The candidate started writing: the panel waits until they're done.
  void claim() {
    if (owner == BoardOwner.panel) return;
    if (owner != BoardOwner.you) {
      owner = BoardOwner.you;
      notifyListeners();
    }
  }

  /// The candidate is done for now; the board is free.
  void release() {
    if (owner == BoardOwner.you) {
      owner = BoardOwner.none;
      notifyListeners();
    }
  }

  /// A panelist writes onto the board (a problem, starter code, a case prompt),
  /// typed out so it reads like someone writing. The candidate is locked meanwhile.
  Future<void> panelWrites({required String who, required bool asCode, required String text}) async {
    owner = BoardOwner.panel;
    writer = who;
    tab = asCode ? BoardTab.code : BoardTab.notes;
    final target = asCode ? code : notes;
    final start = target.text.trim().isEmpty ? '' : '${target.text.trimRight()}\n\n';
    target.text = start;
    notifyListeners();
    const chunk = 6;
    for (var i = 0; i < text.length; i += chunk) {
      target.text = start + text.substring(0, (i + chunk).clamp(0, text.length));
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    owner = BoardOwner.none;
    writer = '';
    notifyListeners();
  }

  /// Changes whenever anything on the board changes: text, language or the sketch.
  String get signature {
    var points = 0;
    for (final st in strokes) {
      points += st.points.length;
    }
    return '${code.text.hashCode}:${notes.text.hashCode}:$language:${strokes.length}:$points';
  }

  /// Changes only when the sketch changes, so its image is sent only then.
  String get sketchSignature {
    var points = 0;
    for (final st in strokes) {
      points += st.points.length;
    }
    return '${strokes.length}:$points';
  }

  /// A question was skipped: whatever was on the board for it goes too.
  void clearAll() {
    code.clear();
    notes.clear();
    strokes.clear();
    owner = BoardOwner.none;
    writer = '';
    notifyListeners();
  }

  /* ------------------------------------------------------------ sketch -- */

  Color pen = C.cream;
  bool erasing = false;

  void startStroke(Offset p) {
    claim();
    strokes.add(Stroke(erasing ? C.surface1 : pen, erasing ? 0.04 : 0.006, erase: erasing)..points.add(p));
    notifyListeners();
  }

  void extendStroke(Offset p) {
    if (strokes.isEmpty) return;
    strokes.last.points.add(p);
    notifyListeners();
  }

  void clearSketch() {
    if (candidateLocked) return;
    strokes.clear();
    notifyListeners();
  }

  /// The sketch as a PNG, for the panel to look at. Null when there's nothing drawn.
  Future<Uint8List?> sketchPng({double width = 900, double height = 600}) async {
    if (strokes.every((s) => s.erase)) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width, height));
    canvas.drawRect(Rect.fromLTWH(0, 0, width, height), Paint()..color = C.surface1);
    paintStrokes(canvas, Size(width, height), strokes);
    final image = await recorder.endRecording().toImage(width.toInt(), height.toInt());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  /// What goes to the panel with an answer.
  Future<Map<String, Object?>?> snapshot() async {
    if (isEmpty) return null;
    final png = await sketchPng();
    String cap(String s) => s.length > 8000 ? s.substring(0, 8000) : s;
    return {
      if (code.text.trim().isNotEmpty) 'code': cap(code.text),
      if (code.text.trim().isNotEmpty) 'language': language,
      if (notes.text.trim().isNotEmpty) 'notes': cap(notes.text),
      if (png != null) 'sketch': png,
    };
  }

  @override
  void dispose() {
    code.dispose();
    notes.dispose();
    super.dispose();
  }
}

/// Draws strokes stored in 0..1 coordinates onto a canvas of [size].
void paintStrokes(Canvas canvas, Size size, List<Stroke> strokes) {
  for (final s in strokes) {
    final paint = Paint()
      ..color = s.color
      ..strokeWidth = s.width * size.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final pts = [for (final p in s.points) Offset(p.dx * size.width, p.dy * size.height)];
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, paint.strokeWidth / 2, paint..style = PaintingStyle.fill);
      continue;
    }
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final mid = Offset((pts[i - 1].dx + pts[i].dx) / 2, (pts[i - 1].dy + pts[i].dy) / 2);
      path.quadraticBezierTo(pts[i - 1].dx, pts[i - 1].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    canvas.drawPath(path, paint);
  }
}
