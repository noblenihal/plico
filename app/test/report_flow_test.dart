import 'package:classclass/cast.dart';
import 'package:classclass/models.dart';
import 'package:classclass/screens/live_end_screen.dart';
import 'package:classclass/screens/live_report_screen.dart';
import 'package:classclass/services/api.dart';
import 'package:classclass/state/app_state.dart';
import 'package:classclass/state/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// The server says the report has started; nothing is ready yet.
class _FakeApi extends Api {
  _FakeApi() : super(base: 'http://localhost:0');
  int started = 0;

  @override
  Future<({String status, Map<String, Object?>? report})> startLiveReport(String interviewId) async {
    started++;
    return (status: 'pending', report: null);
  }

  /// Becomes ready on the first background check.
  @override
  Future<({String status, Map<String, Object?>? report})> liveReportStatus(String interviewId) async =>
      (status: 'ready', report: const <String, Object?>{'overall': <String, Object?>{'score': 72}});

  @override
  Future<List<Map<String, Object?>>> interviews() async => const [];
}

ClassSetup _setup() => ClassSetup(
      topic: 'Retail sales associate',
      concepts: const [],
      level: Level.values.first,
      language: Lang.hinglish,
      cohort: Cohort.values.first,
      students: defaultCast,
    );

void main() {
  testWidgets('getting the report never waits on a spinner: it says the report goes to Reports', (tester) async {
    final api = _FakeApi();
    final app = AppState(api);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        home: LiveEndScreen(interviewId: 'i1', setup: _setup(), duration: const Duration(minutes: 5), questions: 4, panelEnded: true),
      ),
    ));
    await tester.tap(find.text('Get interview feedback'));
    await tester.pump();
    await tester.pump();

    expect(api.started, 1);
    expect(find.text('Writing your report'), findsOneWidget);
    expect(find.textContaining('in Reports'), findsOneWidget);
    expect(find.text('Go to Reports'), findsOneWidget);
    // Still on the end screen: no report screen, no spinner to wait on.
    expect(find.byType(LiveReportScreen), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Going to Reports asks the shell for the Reports tab.
    await tester.tap(find.text('Go to Reports'));
    await tester.pump();
    expect(app.tabRequest.value, 2);

    // In the background, the report finishes and the candidate is told, wherever they are.
    final done = <String>[];
    app.onReportDone = (id, role, ok) => done.add('$id $ok');
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(done, ['i1 true']);
  });
}
