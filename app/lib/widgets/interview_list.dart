import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../cast.dart';
import '../models.dart';
import '../screens/live_report_screen.dart';
import '../services/api.dart';
import '../state/app_state.dart';
import '../state/session.dart';
import '../theme.dart';
import 'common.dart';

/// The language the panel ended in, back to the start picker's choice.
Lang langOf(Object? spoken) => switch (spoken) {
      'Hindi' => Lang.hi,
      'Tamil' || 'Tanglish' => Lang.ta,
      'English' => Lang.en,
      _ => Lang.hinglish,
    };

/// A row in Reports was tapped. Ready: open it. Not asked for, or failed: start it in the
/// background (2 to 5 credits) and say it'll appear here. Being written: say so. Never a wait screen.
Future<void> onInterviewTap(BuildContext context, Map<String, Object?> item) async {
  final status = item['report'] as String? ?? 'none';
  if (status == 'ready') return openInterviewReport(context, item);
  final app = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, width: isWide(context) ? 460 : null));
  }

  if (status == 'pending') {
    say('Still writing this one. About a minute.');
    return;
  }
  try {
    final ready = await app.requestReport(item['id'] as String);
    if (!context.mounted) return;
    if (ready) {
      await openInterviewReport(context, item);
    } else {
      say('Writing your report. Ready in about a minute.');
    }
  } on ApiException catch (e) {
    say(e.message);
  } catch (_) {
    say("Couldn't start the report. Check your connection and try again.");
  }
}

/// Opens a report that's ready.
Future<void> openInterviewReport(BuildContext context, Map<String, Object?> item) async {
  final app = context.read<AppState>();
  final customer = PracticeKind.fromHistory(item) == PracticeKind.customerCall;
  final topic = item['role'] as String? ?? '';
  final language = langOf(item['lang']);
  final setup = customer ? ClassSetup.customerCall(
    topic: topic,
    customerComplaint: item['customerComplaint'] as String?,
    level: app.level,
    language: language,
  ) : ClassSetup(
    topic: topic,
    concepts: const [],
    level: app.level,
    language: language,
    cohort: app.cohort,
    students: app.classroom.isEmpty ? defaultCast : app.classroom,
    prep: app.prep,
    practical: app.practical,
  );
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => LiveReportScreen(interviewId: item['id'] as String, setup: setup),
  ));
  await app.loadInterviews();
}

/// Past live interviews, each with its report: ready (with the score), being written, or not asked for.
class InterviewList extends StatelessWidget {
  const InterviewList({super.key, required this.items});
  final List<Map<String, Object?>> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: C.border),
      ),
      child: Column(
        children: [
          for (final (i, it) in items.indexed) ...[
            if (i > 0) const Divider(height: 1, color: C.border),
            _Row(item: it),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.item});
  final Map<String, Object?> item;

  @override
  Widget build(BuildContext context) {
    final status = item['report'] as String? ?? 'none';
    final score = (item['score'] as num?)?.toInt();
    final at = DateTime.tryParse(item['startedAt'] as String? ?? '')?.toLocal();
    final mins = ((item['seconds'] as num?) ?? 0) / 60;
    final q = (item['questions'] as num?)?.toInt() ?? 0;
    final kind = PracticeKind.fromHistory(item);
    final meta = [
      kind.label,
      if (at != null) timeAgo(at),
      mins >= 1 ? '${mins.round()} min' : 'under a minute',
      if (kind == PracticeKind.interview) '$q question${q == 1 ? '' : 's'}',
    ].join(', ');

    final (Widget lead, String action, Color actionColor) = switch (status) {
      'ready' => (
          _Circle(
            color: (score ?? 0) >= 70 ? C.emerald : C.amber,
            child: Text('${score ?? '–'}', style: sans(size: 15, weight: FontWeight.w700, color: (score ?? 0) >= 70 ? C.emeraldLight : C.amberLight)),
          ),
          'Open report',
          C.amber,
        ),
      'pending' => (
          const _Circle(
            color: C.sky,
            child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: C.sky)),
          ),
          'Writing…',
          C.subtle,
        ),
      'failed' => (
          const _Circle(color: C.coral, child: Icon(Icons.error_outline, color: C.coral, size: 22)),
          'Try again',
          C.amber,
        ),
      _ => (
          const _Circle(color: C.muted, child: Icon(Icons.insights, color: C.subtle, size: 22)),
          'Get report',
          C.amber,
        ),
    };

    final compact = MediaQuery.sizeOf(context).width < 600;
    final actionLabel = Text(action, style: sans(size: 14, weight: FontWeight.w600, color: actionColor));
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      onTap: () => onInterviewTap(context, item),
      leading: lead,
      title: Text(item['role'] as String? ?? kind.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: sans(size: 16, weight: FontWeight.w600)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(
        status == 'none' ? '$meta. Report about 2 to 5 credits' : meta,
        style: sans(size: 13, color: C.subtle),
      ),
      if (compact) actionLabel,
      ]),
      trailing: compact ? null : actionLabel,
    );
  }
}

class _Circle extends StatelessWidget {
  const _Circle({required this.color, required this.child});
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.15)),
        child: child,
      );
}
