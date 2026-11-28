import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/google_auth.dart';
import '../state/app_state.dart';
import '../state/class_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'policy_links.dart';
import 'get_app.dart';

/// Kept for older call sites: the account sheet holds credits now.
Future<void> showCreditsSheet(BuildContext context) => showAccountSheet(context);

/// The teacher's account: balance, referral code, top-ups, sign out.
Future<void> showAccountSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (ctx) => const _AccountSheet(),
  );
}

class _AccountSheet extends StatefulWidget {
  const _AccountSheet();

  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  final _code = TextEditingController();
  bool _applying = false;
  String? _codeError;

  /// The pack being bought, and how the last purchase went.
  String? _buying;
  String? _buyNote;
  bool _buyOk = false;

  Future<void> _buy(AppState app, Map<String, Object?> pack) async {
    if (_buying != null) return;
    setState(() {
      _buying = pack['id'] as String?;
      _buyNote = null;
    });
    try {
      final added = await app.buy(pack);
      if (!mounted) return;
      setState(() {
        _buyOk = added != null;
        _buyNote = added == null ? null : '${fmtCredits(added)} credits added. Thank you!';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _buyOk = false;
        _buyNote = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _buyOk = false;
        _buyNote = 'Something went wrong. Try again.';
      });
    } finally {
      if (mounted) setState(() => _buying = null);
    }
  }

  /// "~35 min of class": what a pack buys, from the voice-class estimate.
  String _howLong(AppState app, num credits) {
    final per10 = app.creditConfig.estimateVoice;
    if (per10 <= 0) return '';
    final minutes = credits / per10 * 10;
    if (minutes < 90) return '~${(minutes / 5).round() * 5} min of practice';
    return '~${(minutes / 60).round()} hours of practice';
  }

  @override
  void initState() {
    super.initState();
    context.read<AppState>().refreshUser();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _apply(AppState app) async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    setState(() {
      _applying = true;
      _codeError = null;
    });
    try {
      await app.applyReferral(code);
      _code.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Code applied: +${fmtCredits(app.creditConfig.referralNewUser)} credits'),
        ));
      }
    } on ApiException catch (e) {
      setState(() => _codeError = e.message);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final u = app.user;
    final cc = app.creditConfig;
    if (u == null) return const SizedBox(height: 120);
    final invite = app.inviteLink;
    final link = 'Practise a viva, talk or interview out loud on Plico. Use my code ${u.referralCode} '
        'for ${fmtCredits(cc.referralNewUser)} free credits${invite.isEmpty ? '.' : ': $invite'}';

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                YouAvatar(size: 48, picture: u.picture),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(u.name.isEmpty ? u.email : u.name, style: sans(size: 17, weight: FontWeight.w600)),
                      Text(u.email, style: sans(size: 13, color: C.subtle)),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    Navigator.pop(context);
                    await GoogleAuth.signOut().catchError((_) {});
                    await app.signOut();
                  },
                  child: const Text('Sign out'),
                ),
              ],
            ),
            if (kIsWeb) ...[const SizedBox(height: 14), const GetTheApp()],
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(fmtCredits(u.credits), style: mono(size: 34, weight: FontWeight.w600, color: C.emeraldLight)),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('credits left', style: sans(size: 15, color: C.subtle)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Credits pay for your AI audience: their questions, checking your answers, and their voices. '
              'A 10-minute session uses about ${fmtCredits(cc.estimateVoice)} with voices on, '
              '${fmtCredits(cc.estimateText)} in chat only.',
              style: sans(size: 13.5, color: C.subtle, height: 1.45),
            ),
            const SizedBox(height: 22),
            const SectionLabel('Invite friends'),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: C.surface2,
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: C.amber.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You both get ${fmtCredits(cc.referralReferrer)} credits when a friend signs up with your code.',
                    style: sans(size: 14.5, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: C.surface1,
                          borderRadius: BorderRadius.circular(R.md),
                        ),
                        child: Text(u.referralCode,
                            style: mono(size: 22, weight: FontWeight.w600, color: C.amberLight)),
                      ),
                      const SizedBox(width: 10),
                      IconButton.filledTonal(
                        tooltip: 'Copy code',
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: u.referralCode));
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied')));
                        },
                        icon: const Icon(Icons.copy, size: 18),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Copy invite message',
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: link));
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invite message copied')));
                        },
                        icon: const Icon(Icons.share_outlined, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${u.referrals} friend${u.referrals == 1 ? '' : 's'} joined · ${fmtCredits(u.referralEarned)} credits earned',
                    style: sans(size: 13, color: C.subtle),
                  ),
                ],
              ),
            ),
            if (u.canApplyReferral) ...[
              const SizedBox(height: 16),
              Text('Got a friend\'s code?', style: sans(size: 14, weight: FontWeight.w600)),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: C.surface1,
                        borderRadius: BorderRadius.circular(R.md),
                        border: Border.all(color: C.borderStrong),
                      ),
                      child: TextField(
                        controller: _code,
                        textCapitalization: TextCapitalization.characters,
                        style: mono(size: 16),
                        decoration: const InputDecoration(hintText: 'ENTER CODE'),
                        onSubmitted: (_) => _apply(app),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _applying ? null : () => _apply(app),
                    child: Text(_applying ? 'Applying…' : 'Apply'),
                  ),
                ],
              ),
              if (_codeError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_codeError!, style: sans(size: 13, color: C.coral)),
                ),
            ],
            const SizedBox(height: 22),
            const SectionLabel('Top up'),
            for (final p in app.packs)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: C.surface2,
                  borderRadius: BorderRadius.circular(R.md),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(R.md),
                    onTap: app.paymentsEnabled && _buying == null ? () => _buy(app, p) : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${p['credits']} credits', style: sans(size: 15, weight: FontWeight.w600)),
                                if (_howLong(app, p['credits'] as num? ?? 0).isNotEmpty)
                                  Text(_howLong(app, p['credits'] as num? ?? 0), style: sans(size: 12.5, color: C.subtle)),
                              ],
                            ),
                          ),
                          if (_buying == p['id'])
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: C.amber),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              decoration: BoxDecoration(
                                color: app.paymentsEnabled ? C.amber : C.surface3,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '₹${p['price_inr']}',
                                style: sans(
                                  size: 14,
                                  weight: FontWeight.w700,
                                  color: app.paymentsEnabled ? const Color(0xFF2A1700) : C.subtle,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_buyNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: Text(_buyNote!, style: sans(size: 13.5, color: _buyOk ? C.emeraldLight : C.coral)),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                app.paymentsEnabled
                    ? 'Tap a pack to pay with UPI, card or net banking. Payments by Razorpay.'
                    : 'Payments are coming soon.',
                style: sans(size: 12.5, color: C.subtle),
              ),
            ),
            const SizedBox(height: 18),
            Center(child: PolicyLinks(site: app.publicUrl)),
          ],
        ),
      ),
    );
  }
}

/// Everything said in the class, newest last.
Future<void> showTranscriptSheet(
  BuildContext context, {
  required List<TranscriptLine> lines,
  required List<Student> students,
  required DateTime startedAt,
}) {
  Student? find(String id) {
    for (final s in students) {
      if (s.id == id) return s;
    }
    return null;
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.92,
      builder: (ctx, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Text('Transcript', style: sans(size: 20, weight: FontWeight.w600)),
                const Spacer(),
                Text('${lines.length} lines', style: mono(size: 12, color: C.subtle)),
              ],
            ),
          ),
          Expanded(
            child: lines.isEmpty
                ? Center(child: Text('Nothing said yet.', style: sans(color: C.subtle)))
                : ListView.separated(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    itemCount: lines.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (_, i) {
                      final l = lines[i];
                      final s = find(l.speaker);
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          s == null ? const YouAvatar(size: 32) : Portrait(student: s, size: 32),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(s?.name ?? 'You',
                                        style: sans(size: 13, weight: FontWeight.w600, color: s == null ? C.amberLight : C.sky)),
                                    const SizedBox(width: 8),
                                    Text(clock(l.at.difference(startedAt).inSeconds.clamp(0, 359999)),
                                        style: mono(size: 11, color: C.muted)),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(l.text, style: sans(size: 15, height: 1.4)),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}

/// Raised hands, in the order they went up.
Future<void> showHandQueueSheet(BuildContext context, ClassController c) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(
      listenable: c,
      builder: (ctx, _) {
        final queue = c.handQueue;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Raised hands', style: sans(size: 20, weight: FontWeight.w600)),
                const SizedBox(height: 12),
                if (queue.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      c.allClear ? 'Every hand is down.' : 'No hands up right now.',
                      style: sans(color: C.subtle),
                    ),
                  ),
                for (final id in queue)
                  _HandRow(
                    student: c.student(id),
                    doubts: c.openOf(id),
                    canTake: c.phase == Phase.hands || c.phase == Phase.explaining,
                    onTake: () {
                      Navigator.pop(ctx);
                      c.takeHand(id);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _HandRow extends StatelessWidget {
  const _HandRow({required this.student, required this.doubts, required this.canTake, required this.onTake});
  final Student student;
  final List<Doubt> doubts;
  final bool canTake;
  final VoidCallback onTake;

  @override
  Widget build(BuildContext context) {
    final severity = doubts.fold(0, (m, d) => d.severity > m ? d.severity : m);
    final skipped = doubts.every((d) => d.status == DoubtStatus.skipped);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Portrait(student: student, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(student.name, style: sans(size: 15, weight: FontWeight.w600)),
                Text(
                  '${doubts.length} doubt${doubts.length == 1 ? '' : 's'}${skipped ? ' · skipped' : ''}',
                  style: sans(size: 13, color: skipped ? C.rose : C.subtle),
                ),
              ],
            ),
          ),
          UrgencyChip(severity),
          const SizedBox(width: 8),
          TextButton(onPressed: canTake ? onTake : null, child: const Text('Take')),
        ],
      ),
    );
  }
}

/// Call options: who talks how, captions, transcript.
Future<void> showCallOptions(BuildContext context, ClassController c) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(
      listenable: c,
      builder: (ctx, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ModeSwitches(
                you: c.youMode,
                students: c.studentsMode,
                onYou: c.setYouMode,
                onStudents: c.setStudentsMode,
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: c.captionsOn,
                onChanged: (_) => c.toggleCaptions(),
                title: Text('Captions', style: sans(size: 15)),
                subtitle: Text("Show students' words as they speak", style: sans(size: 13, color: C.subtle)),
                activeThumbColor: C.amber,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.subject, color: C.subtle),
                title: Text('Transcript', style: sans(size: 15)),
                onTap: () {
                  Navigator.pop(ctx);
                  showTranscriptSheet(context, lines: c.transcript, students: c.students, startedAt: c.startedAt);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.toll_outlined, color: C.subtle),
                title: Text('${fmtCredits(c.creditsUsed)} credits used this session', style: sans(size: 15)),
                subtitle: Text('${fmtCredits(c.app.credits)} left', style: sans(size: 13, color: C.subtle)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The two independent switches from the brief: how you talk, how they talk.
class ModeSwitches extends StatelessWidget {
  const ModeSwitches({
    super.key,
    required this.you,
    required this.students,
    required this.onYou,
    required this.onStudents,
  });

  final Mode you;
  final Mode students;
  final ValueChanged<Mode> onYou;
  final ValueChanged<Mode> onStudents;

  @override
  Widget build(BuildContext context) {
    Widget row(String title, String hint, Mode value, ValueChanged<Mode> on, String textLabel) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              SizedBox(
                width: 92,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: sans(size: 15, weight: FontWeight.w600)),
                    Text(hint, style: sans(size: 11.5, color: C.muted)),
                  ],
                ),
              ),
              Expanded(
                child: Segmented<Mode>(
                  values: Mode.values,
                  selected: value,
                  dense: true,
                  label: (m) => m == Mode.voice ? 'Voice' : textLabel,
                  onChanged: on,
                ),
              ),
            ],
          ),
        );
    return Column(
      children: [
        row('You', 'how you talk', you, onYou, 'Type'),
        row('Students', 'how they talk', students, onStudents, 'Chat only'),
      ],
    );
  }
}
