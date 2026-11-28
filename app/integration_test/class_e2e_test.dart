import 'package:classclass/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A whole class against the real API server, in Hindi, with the teacher
/// typing (no mic in automation) and the students speaking aloud.
///
/// Run with the API on localhost:8787:
///   flutter drive --driver=test_driver/integration_test.dart \
///     --target=integration_test/class_e2e_test.dart -d DEVICE_ID
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> waitFor(WidgetTester t, Finder f, {int seconds = 60}) async {
    for (var i = 0; i < seconds * 4; i++) {
      await t.pump(const Duration(milliseconds: 250));
      if (f.evaluate().isNotEmpty) return;
    }
    throw TestFailure('Timed out waiting for $f');
  }

  Future<void> shot(WidgetTester t, String name) async {
    await t.pump(const Duration(milliseconds: 600));
    await binding.takeScreenshot(name);
  }

  testWidgets('teach a class in Hindi end to end', (t) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString('language', 'hi');
    await prefs.setString('level', 'basic');
    await prefs.setString('youMode', 'text');
    await prefs.setString('studentsMode', 'voice');
    await prefs.setString('classStyle', 'presentation');

    app.main();
    await waitFor(t, find.text('Start class'));
    await t.enterText(find.byType(TextField).first, 'कपड़े क्यों सूखते हैं');
    await shot(t, '01_home');

    await t.tap(find.text('Start class'));
    await waitFor(t, find.text('Join now'));
    await shot(t, '02_green_room');

    await t.tap(find.text('Join now'));
    await waitFor(t, find.text('Open for questions'));
    await t.pump(const Duration(seconds: 1));
    await t.enterText(
      find.byType(TextField).last,
      'कपड़े इसलिए सूखते हैं क्योंकि धूप पानी को गर्म करती है और पानी भाप बनकर हवा में उड़ जाता है। '
      'इसीलिए धूप वाले दिन कपड़े जल्दी सूखते हैं।',
    );
    await t.tap(find.text('Send'));
    await t.pump(const Duration(milliseconds: 500));
    await shot(t, '03_call_explained');

    await t.tap(find.text('Open for questions'));
    await waitFor(t, find.textContaining('is next'), seconds: 90);
    await shot(t, '04_hands_up');

    // The first hand is taken by itself. Answer it properly, in Hindi.
    await waitFor(t, find.text('Answer later'), seconds: 90);
    await shot(t, '05_doubt_asked');
    await t.enterText(
      find.byType(TextField).last,
      'पानी के छोटे-छोटे कण हमेशा हिलते रहते हैं, ठंड में भी। कपड़े की सतह से सबसे तेज़ कण हवा में निकल जाते हैं — '
      'इसे वाष्पीकरण कहते हैं। इसके लिए पानी को उबलना नहीं पड़ता, इसलिए रात में या छाँव में भी कपड़े सूखते हैं। '
      'धूप और हवा बस इसे तेज़ कर देते हैं।',
    );
    await t.tap(find.text('Send'));
    await waitFor(t, find.textContaining('making sense of your answer'), seconds: 20);
    await shot(t, '06_judging');

    // Wait for the reply (and any "that also clears my doubt") to finish.
    await waitFor(
      t,
      find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data?.contains('is next') == true ||
              w.data == 'Answer later' ||
              w.data?.startsWith('All clear') == true ||
              w.data?.startsWith('Carry on') == true)),
      seconds: 120,
    );
    await shot(t, '07_after_answer');

    // End the class with whatever is still open.
    await t.tap(find.byTooltip('End class'));
    await t.pump(const Duration(seconds: 1));
    final confirm = find.widgetWithText(TextButton, 'End class');
    if (confirm.evaluate().isNotEmpty) await t.tap(confirm);
    await waitFor(t, find.text('Class summary'), seconds: 90);
    await shot(t, '08_report_top');
    await t.drag(find.byType(ListView).first, const Offset(0, -700));
    await t.pump(const Duration(seconds: 1));
    await shot(t, '09_report_breakdown');
  });
}
