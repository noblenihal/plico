import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'screens/shell.dart';
import 'services/api.dart';
import 'state/app_state.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppState(Api())..load();
  runApp(
    ChangeNotifierProvider.value(value: app, child: const PlicoApp()),
  );
}

class PlicoApp extends StatelessWidget {
  const PlicoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Plico',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      builder: (context, child) {
        // Phones are portrait-only: the call grid and green room are designed
        // for it. Tablets and the web keep rotating and get the wide layout.
        final phone = MediaQuery.sizeOf(context).shortestSide < 600;
        SystemChrome.setPreferredOrientations(
          phone ? const [DeviceOrientation.portraitUp] : const [],
        );
        return child!;
      },
      home: const Shell(),
    );
  }
}
