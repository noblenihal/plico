import 'package:classclass/cast.dart';
import 'package:classclass/models.dart';
import 'package:classclass/screens/live_call_screen.dart';
import 'package:classclass/services/api.dart';
import 'package:classclass/state/app_state.dart';
import 'package:classclass/state/live_controller.dart';
import 'package:classclass/state/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

ClassSetup _setup() => ClassSetup(
      topic: 'Retail sales associate',
      concepts: const [],
      level: Level.values.first,
      language: Lang.hinglish,
      cohort: Cohort.values.first,
      students: defaultCast,
    );

Widget _host(AppState app, LiveController c) => ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(home: LiveCallScreen(controller: c)),
    );

class _CaptionApi extends Api {
  int calls = 0;

  @override
  Future<String> englishCaption(String text) async {
    calls++;
    return 'Both payments went through.';
  }
}

void main() {
  testWidgets('English translation appears beneath the original only when enabled', (tester) async {
    final api = _CaptionApi();
    final app = AppState(api);
    final c = LiveController(app: app, setup: _setup(), micReady: Future.value('ok'));
    await tester.pumpWidget(_host(app, c));
    c.captionWho = 'riya';
    c.captionText = 'दोनों पेमेंट सफल हैं।';
    c.notifyListeners();
    await tester.pump();
    expect(api.calls, 0);
    await tester.tap(find.byTooltip('Translate captions to English'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.textContaining(c.captionText, findRichText: true), findsOneWidget);
    expect(find.text('Both payments went through.'), findsOneWidget);
    await tester.tap(find.byTooltip('Turn off English translation'));
    await tester.pump();
    expect(find.text('Both payments went through.'), findsNothing);
    expect(api.calls, 1);
  });

  testWidgets('voice only: the live call has no text input, record or send controls', (tester) async {
    final app = AppState(Api(base: 'http://localhost:0'));
    final c = LiveController(app: app, setup: _setup(), micReady: Future.value('ok'));
    await tester.pumpWidget(_host(app, c));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Send'), findsNothing);
    expect(find.byTooltip('Record'), findsNothing);
    // The panel is there from the first frame.
    for (final s in defaultCast) {
      expect(find.text(s.name), findsWidgets);
    }
  });

  testWidgets('a blocked mic shows how to allow it, and nothing to type into', (tester) async {
    final app = AppState(Api(base: 'http://localhost:0'));
    final c = LiveController(app: app, setup: _setup(), micReady: Future.value('denied'));
    await tester.pumpWidget(_host(app, c));
    await tester.pump();
    await tester.pump();
    expect(find.text('Plico needs your microphone'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('the question card shows the open question and clears on skip', (tester) async {
    final app = AppState(Api(base: 'http://localhost:0'));
    final c = LiveController(app: app, setup: _setup(), micReady: Future.value('ok'));
    await tester.pumpWidget(_host(app, c));
    c.question = LiveQuestion({'id': 'q1', 'panelistId': 'tanmay', 'text': 'Why retail?', 'index': 2, 'total': 7});
    c.notifyListeners();
    await tester.pump();
    expect(find.text('Why retail?'), findsOneWidget);
    await tester.tap(find.text('Skip question'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(c.question, isNull);
    expect(find.text('Why retail?'), findsNothing);
  });
}
