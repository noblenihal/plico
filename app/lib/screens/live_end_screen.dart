import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/api.dart';
import '../state/app_state.dart';
import '../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'live_call_screen.dart';
import 'live_report_screen.dart';

/// After the call, like a video call's "you left the meeting" screen: the call is
/// clearly over, and the candidate decides whether to get the report.
class LiveEndScreen extends StatefulWidget {
  const LiveEndScreen({
    super.key,
    required this.interviewId,
    required this.setup,
    required this.duration,
    required this.questions,
    required this.panelEnded,
    this.customerHungUp = false,
  });

  final String? interviewId;
  final ClassSetup setup;
  final Duration duration;
  final int questions;

  /// The panel finished the interview, rather than the candidate leaving.
  final bool panelEnded;
  final bool customerHungUp;

  @override
  State<LiveEndScreen> createState() => _LiveEndScreenState();
}

class _LiveEndScreenState extends State<LiveEndScreen> {
  String? _felt;

  /// The report: null (not asked), 'starting', 'writing', 'ready', or an error message.
  String? _report;

  /// Starts the report on the server and lets the candidate go: it lands in Reports.
  Future<void> _getReport() async {
    setState(() => _report = 'starting');
    try {
      final ready = await context.read<AppState>().requestReport(widget.interviewId!);
      if (mounted) setState(() => _report = ready ? 'ready' : 'writing');
    } on ApiException catch (e) {
      if (mounted) setState(() => _report = e.message);
    } catch (_) {
      if (mounted) setState(() => _report = "Couldn't start the report. Check your connection and try again.");
    }
  }

  void _toReports() {
    context.read<AppState>().tabRequest.value = 2;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  void _rate(String felt) {
    setState(() => _felt = felt);
    final id = widget.interviewId;
    if (id != null) context.read<AppState>().api.liveFeedback(id, {'felt': felt});
  }

  @override
  Widget build(BuildContext context) {
    final customer = widget.setup.isCustomerCall;
    final m = widget.duration.inMinutes;
    final s = widget.duration.inSeconds % 60;
    final length = m > 0 ? '$m min ${s.toString().padLeft(2, '0')} s' : '$s s';
    final canReport = widget.interviewId != null && widget.questions > 0;
    return Scaffold(
      backgroundColor: C.canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: MaxWidth(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: const BoxDecoration(color: C.surface2, shape: BoxShape.circle),
                    child: const Icon(Icons.call_end, color: C.coral, size: 30),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    customer
                        ? (widget.customerHungUp ? 'The customer hung up' : 'Your customer call has ended')
                        : (widget.panelEnded ? 'Your interview is complete' : 'Your interview has ended'),
                    textAlign: TextAlign.center,
                    style: sans(size: 26, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [widget.setup.title, length, if (!customer) '${widget.questions} question${widget.questions == 1 ? '' : 's'}'].join('  ·  '),
                    textAlign: TextAlign.center,
                    style: sans(size: 14.5, color: C.subtle),
                  ),
                  const SizedBox(height: 28),
                  if (canReport && (_report == null || _report == 'starting')) ...[
                    PillButton(
                      label: _report == 'starting' ? 'Starting…' : customer ? 'Get call feedback' : 'Get interview feedback',
                      icon: Icons.insights,
                      color: C.amberLight,
                      onPressed: _report == 'starting' ? null : _getReport,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      customer
                          ? 'Review how you handled the complaint and what you could say next time. 2 to 5 credits.'
                          : 'Review your answers and how you came across to the panel. 2 to 5 credits.',
                      textAlign: TextAlign.center,
                      style: sans(size: 13, color: C.subtle, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                  ] else if (canReport && (_report == 'writing' || _report == 'ready')) ...[
                    _ReportNote(
                      ready: _report == 'ready',
                      onOpen: () => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
                        builder: (_) => LiveReportScreen(interviewId: widget.interviewId!, setup: widget.setup),
                      )),
                      onReports: _toReports,
                    ),
                    const SizedBox(height: 18),
                  ] else if (canReport) ...[
                    Text(_report!, textAlign: TextAlign.center, style: sans(size: 14, color: C.coral, height: 1.4)),
                    const SizedBox(height: 10),
                    PillButton(label: 'Try again', icon: Icons.insights, color: C.amberLight, onPressed: _getReport),
                    const SizedBox(height: 18),
                  ],
                  if (widget.setup.assignmentId == null) PillButton(
                    label: 'Practise again',
                    icon: Icons.replay,
                    filled: false,
                    onPressed: () => startLiveInterview(context, context.read<AppState>(), widget.setup, replace: true),
                  ),
                  const SizedBox(height: 10),
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(widget.setup.assignmentId == null ? 'Back' : 'Back to assigned practice')),
                  const SizedBox(height: 26),
                  Text('How real did it feel?', style: sans(size: 14, color: C.subtle)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final (key, text) in const [('real', 'Like a real conversation'), ('okay', 'Partly'), ('fake', 'Felt like AI')])
                        ChoiceChip(
                          label: Text(text),
                          selected: _felt == key,
                          onSelected: (_) => _rate(key),
                        ),
                    ],
                  ),
                  if (_felt != null) ...[
                    const SizedBox(height: 8),
                    Text('Thanks. It helps us fix what felt off.', style: sans(size: 12.5, color: C.subtle)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The report is on its way: no waiting here. It shows up in Reports, and a note says when it's ready.
class _ReportNote extends StatelessWidget {
  const _ReportNote({required this.ready, required this.onOpen, required this.onReports});
  final bool ready;
  final VoidCallback onOpen;
  final VoidCallback onReports;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.emerald.withValues(alpha: 0.5)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.check_circle, color: C.emeraldLight, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  ready ? 'Your report is ready' : 'Writing your report',
                  style: sans(size: 16, weight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            ready
                ? 'It\'s also saved in Reports.'
                : 'Ready in about a minute, in Reports.',
            textAlign: TextAlign.center,
            style: sans(size: 13.5, color: C.subtle, height: 1.4),
          ),
          const SizedBox(height: 12),
          PillButton(
            label: ready ? 'Open report' : 'Go to Reports',
            icon: Icons.insights,
            color: C.amberLight,
            onPressed: ready ? onOpen : onReports,
          ),
        ],
      ),
    );
  }
}
