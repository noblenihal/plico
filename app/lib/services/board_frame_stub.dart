import 'package:flutter/widgets.dart';

class BoardFrame {
  static bool get supported => false;
  static Widget view(String tool) => const SizedBox.shrink();
  static int get version => 0;
  static Future<String> exportPng() async => '';
}
