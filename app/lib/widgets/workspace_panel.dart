import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/board_frame.dart';
import '../state/workspace.dart';
import '../theme.dart';

const _languages = ['Python', 'JavaScript', 'TypeScript', 'Java', 'C++', 'C', 'Go', 'SQL', 'Kotlin', 'Pseudocode'];

/// The shared workspace: a sketch pad, a code editor and notes. Whoever is
/// writing holds the board; the other side waits until they're done.
class WorkspacePanel extends StatelessWidget {
  const WorkspacePanel({super.key, required this.ws, this.onClose});
  final Workspace ws;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ws,
      builder: (context, _) => ColoredBox(
        color: C.surface1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: SegmentedButton<BoardTab>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        selectedBackgroundColor: C.surface3,
                        selectedForegroundColor: C.text,
                        foregroundColor: C.subtle,
                        side: const BorderSide(color: C.border),
                        textStyle: sans(size: 13.5, weight: FontWeight.w600),
                      ),
                      segments: const [
                        ButtonSegment(value: BoardTab.sketch, icon: Icon(Icons.draw_outlined, size: 18), label: Text('Sketch')),
                        ButtonSegment(value: BoardTab.code, icon: Icon(Icons.code, size: 18), label: Text('Code')),
                        ButtonSegment(value: BoardTab.notes, icon: Icon(Icons.notes, size: 18), label: Text('Notes')),
                      ],
                      selected: {ws.tab},
                      onSelectionChanged: (s) => ws.show(s.first),
                    ),
                  ),
                  if (onClose != null)
                    IconButton(
                      tooltip: 'Hide the workspace',
                      onPressed: onClose,
                      icon: const Icon(Icons.close, color: C.subtle),
                    ),
                ],
              ),
            ),
            _LockBar(ws: ws),
            Expanded(
              child: IndexedStack(
                // All three stay mounted, so a drawing in Excalidraw or draw.io survives switching tabs.
                index: switch (ws.tab) { BoardTab.sketch => 0, BoardTab.code => 1, BoardTab.notes => 2 },
                children: [_Sketch(ws: ws), _Editor(ws: ws, code: true), _Editor(ws: ws, code: false)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who holds the board right now, and the way to hand it back.
class _LockBar extends StatelessWidget {
  const _LockBar({required this.ws});
  final Workspace ws;

  @override
  Widget build(BuildContext context) {
    final (text, color, done) = switch (ws.owner) {
      BoardOwner.panel => ('${ws.writer} is writing on the board. It unlocks when they finish.', C.amber, false),
      BoardOwner.you => ('The panel sees your board as you work.', C.emeraldLight, true),
      BoardOwner.none => ('The panel sees whatever you put here.', C.muted, false),
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: ws.owner == BoardOwner.none ? C.border : color.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(
            ws.owner == BoardOwner.panel ? Icons.lock_outline : (done ? Icons.edit : Icons.lock_open_outlined),
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: sans(size: 13, color: ws.owner == BoardOwner.none ? C.subtle : C.text))),

        ],
      ),
    );
  }
}

class _Editor extends StatelessWidget {
  const _Editor({required this.ws, required this.code});
  final Workspace ws;
  final bool code;

  @override
  Widget build(BuildContext context) {
    final controller = code ? ws.code : ws.notes;
    final style = code ? mono(size: 14, color: C.text) : sans(size: 15, height: 1.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (code)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Row(
              children: [
                Text('Language', style: label()),
                const SizedBox(width: 10),
                DropdownButton<String>(
                  value: ws.language,
                  dropdownColor: C.surface2,
                  style: sans(size: 13.5),
                  underline: const SizedBox.shrink(),
                  items: [for (final l in _languages) DropdownMenuItem(value: l, child: Text(l))],
                  onChanged: ws.candidateLocked
                      ? null
                      : (v) {
                          if (v == null) return;
                          ws.language = v;
                          ws.claim();
                        },
                ),
              ],
            ),
          ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: C.background,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: C.border),
            ),
            child: Shortcuts(
              shortcuts: code ? {const SingleActivator(LogicalKeyboardKey.tab): const _IndentIntent()} : const {},
              child: Actions(
                actions: {
                  _IndentIntent: CallbackAction<_IndentIntent>(onInvoke: (_) {
                    final sel = controller.selection;
                    if (!sel.isValid) return null;
                    final t = controller.text;
                    controller.value = TextEditingValue(
                      text: t.replaceRange(sel.start, sel.end, '    '),
                      selection: TextSelection.collapsed(offset: sel.start + 4),
                    );
                    return null;
                  }),
                },
                child: TextField(
                  controller: controller,
                  readOnly: ws.candidateLocked,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  autocorrect: !code,
                  enableSuggestions: !code,
                  style: style,
                  onChanged: (_) => ws.claim(),
                  onTap: ws.claim,
                  decoration: InputDecoration(
                    hintText: code ? 'Write code here. The panel reads it with your answer.' : 'Notes, a plan, a rough answer…',
                    hintStyle: (code ? mono(size: 14, color: C.muted) : sans(size: 15, color: C.muted)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _IndentIntent extends Intent {
  const _IndentIntent();
}

class _Sketch extends StatelessWidget {
  const _Sketch({required this.ws});
  final Workspace ws;

  static const _pens = [C.cream, C.amber, C.brand, C.emeraldLight, C.sky];

  static const _tools = {'pad': 'Plico pad', 'excalidraw': 'Excalidraw', 'drawio': 'draw.io'};

  Widget _toolPicker() => DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: ws.sketchTool,
          isDense: true,
          borderRadius: BorderRadius.circular(R.md),
          dropdownColor: C.surface2,
          style: sans(size: 13.5, color: C.text),
          items: [for (final e in _tools.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: ws.candidateLocked ? null : (t) => ws.setSketchTool(t ?? 'pad'),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (ws.sketchTool != 'pad' && BoardFrame.supported) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 6), child: Row(children: [_toolPicker()])),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.md), border: Border.all(color: C.border)),
              child: BoardFrame.view(ws.sketchTool),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Row(
            children: [
              if (BoardFrame.supported) ...[_toolPicker(), const SizedBox(width: 10)],
              for (final c in _pens)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: 'Pen',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: ws.candidateLocked
                          ? null
                          : () {
                              ws.pen = c;
                              ws.erasing = false;
                              ws.show(BoardTab.sketch);
                            },
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(color: !ws.erasing && ws.pen == c ? C.text : C.border, width: 2),
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Eraser',
                isSelected: ws.erasing,
                onPressed: ws.candidateLocked
                    ? null
                    : () {
                        ws.erasing = !ws.erasing;
                        ws.show(BoardTab.sketch);
                      },
                icon: Icon(Icons.auto_fix_normal, color: ws.erasing ? C.amber : C.subtle),
              ),
              const Spacer(),
              TextButton(onPressed: ws.candidateLocked ? null : ws.clearSketch, child: const Text('Clear')),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            decoration: BoxDecoration(
              color: C.surface1,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: C.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, box) {
                Offset norm(Offset p) => Offset(p.dx / box.maxWidth, p.dy / box.maxHeight);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: ws.candidateLocked ? null : (d) => ws.startStroke(norm(d.localPosition)),
                  onPanUpdate: ws.candidateLocked ? null : (d) => ws.extendStroke(norm(d.localPosition)),
                  child: MouseRegion(
                    cursor: ws.candidateLocked ? SystemMouseCursors.forbidden : SystemMouseCursors.precise,
                    child: CustomPaint(
                      size: Size(box.maxWidth, box.maxHeight),
                      painter: _StrokesPainter(ws.strokes, ws.strokes.fold(0, (n, s) => n + s.points.length)),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _StrokesPainter extends CustomPainter {
  _StrokesPainter(this.strokes, this.count);
  final List<Stroke> strokes;
  final int count;

  @override
  void paint(Canvas canvas, Size size) => paintStrokes(canvas, size, strokes);

  @override
  bool shouldRepaint(_StrokesPainter old) => old.count != count || old.strokes.length != strokes.length;
}
