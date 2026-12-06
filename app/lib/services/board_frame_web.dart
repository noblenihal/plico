import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

@JS('plicoBoard')
external _Board? get _board;

extension type _Board._(JSObject _) implements JSObject {
  external JSObject frameFor(String tool);
  external int get version;
  external JSPromise<JSString> exportPng();
}

/// Bridge to `web/board_tools.js`: the iframe for a tool, whether its drawing
/// changed, and a PNG of it for the panel.
class BoardFrame {
  static bool get supported => _board != null;
  static final _registered = <String>{};

  static Widget view(String tool) {
    final type = 'plico-board-$tool';
    if (_registered.add(type)) {
      ui_web.platformViewRegistry.registerViewFactory(type, (int id) => _board!.frameFor(tool));
    }
    return HtmlElementView(viewType: type);
  }

  static int get version => _board?.version ?? 0;

  static Future<String> exportPng() async {
    final b = _board;
    if (b == null) return '';
    return (await b.exportPng().toDart).toDart;
  }
}
