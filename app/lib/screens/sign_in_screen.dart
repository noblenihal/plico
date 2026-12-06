import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../cast.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/google_auth.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kiko.dart';
import '../widgets/policy_links.dart';
import '../widgets/get_app.dart';
import '../widgets/google/google_button.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _referral = TextEditingController(text: _codeFromLink());
  final _devEmail = TextEditingController();
  final _devName = TextEditingController();
  final _pwEmail = TextEditingController();
  final _pwPassword = TextEditingController();
  bool _showPassword = false;
  bool _showReferral = _codeFromLink().isNotEmpty;
  bool _busy = false;
  bool _googleReady = false;
  String? _error;
  StreamSubscription<String>? _webSub;

  /// A shared link like https://…/?ref=AB12CD pre-fills the code on the web.
  static String _codeFromLink() =>
      kIsWeb ? (Uri.base.queryParameters['ref'] ?? '') : '';

  @override
  void initState() {
    super.initState();
    _initGoogle();
  }

  Future<void> _initGoogle() async {
    final app = context.read<AppState>();
    try {
      final ok = await GoogleAuth.init(app.auth);
      if (!mounted) return;
      setState(() => _googleReady = ok);
      if (ok && kIsWeb) _webSub = GoogleAuth.webSignIns.listen(_finishGoogle);
    } catch (e) {
      if (mounted) setState(() => _error = "Google sign-in couldn't start: $e");
    }
  }

  @override
  void dispose() {
    _webSub?.cancel();
    _referral.dispose();
    _devEmail.dispose();
    _devName.dispose();
    _pwEmail.dispose();
    _pwPassword.dispose();
    super.dispose();
  }

  Future<void> _google() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await GoogleAuth.authenticate();
      await _finishGoogle(token);
    } catch (e) {
      if (mounted)
        setState(() => _error = 'Google sign-in was cancelled or failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishGoogle(String idToken) => _run(
    () => context.read<AppState>().signInWithGoogle(
      idToken,
      referralCode: _referral.text.trim(),
    ),
  );

  Future<void> _dev() {
    final email = _devEmail.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter an email address.');
      return Future.value();
    }
    return _run(
      () => context.read<AppState>().signInDev(
        email,
        _devName.text.trim(),
        referralCode: _referral.text.trim(),
      ),
    );
  }

  Future<void> _password() {
    final email = _pwEmail.text.trim();
    if (!email.contains('@') || _pwPassword.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return Future.value();
    }
    return _run(
      () => context.read<AppState>().signInPassword(email, _pwPassword.text),
    );
  }

  Future<void> _guest() => _run(() => context.read<AppState>().signInGuest());

  Future<void> _run(Future<SignInResult> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await action();
      final total = r.grants.fold<double>(0, (n, g) => n + g.credits);
      if (r.created) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              total > 0
                  ? 'Welcome to Plico! You got ${fmtCredits(total)} free credits.'
                  : 'Welcome to Plico!',
            ),
          ),
        );
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final card = _SignInCard(
      app: app,
      busy: _busy,
      error: _error,
      googleReady: _googleReady,
      referral: _referral,
      showReferral: _showReferral,
      onShowReferral: () => setState(() => _showReferral = true),
      devEmail: _devEmail,
      devName: _devName,
      onGoogle: _google,
      onDev: _dev,
      pwEmail: _pwEmail,
      pwPassword: _pwPassword,
      showPassword: _showPassword,
      onShowPassword: () => setState(() => _showPassword = true),
      onPassword: _password,
      onGuest: _guest,
    );

    return Scaffold(
      backgroundColor: C.canvas,
      body: SafeArea(
        child: isWide(context)
            ? Row(
                children: [
                  const Expanded(flex: 6, child: _Hero(wide: true)),
                  Expanded(
                    flex: 5,
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(32),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          // Kiko stands on the top edge of the sign-in card.
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Padding(padding: const EdgeInsets.only(top: 142), child: card),
                              const Positioned(right: 36, top: 0, child: Kiko(height: 110)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                child: MaxWidth(
                  width: 460,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _Hero(wide: false),
                      const SizedBox(height: 28),
                      card,
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      'Face the panel\nbefore the real one.',
      style: sans(size: wide ? 48 : 34, weight: FontWeight.w700, height: 1.08),
    );
    final blurb = Text(
'Rehearse your exact interview: the questions, the follow-ups, the pressure.',
      style: sans(size: wide ? 18 : 16, color: C.subtle, height: 1.5),
    );
    final brand = Row(
      children: [
        const BrandMark(size: 36),
        const SizedBox(width: 10),
        Text('Plico', style: wordmark(size: 24)),
      ],
    );

    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          brand,
          const SizedBox(height: 28),
          title,
          const SizedBox(height: 12),
          blurb,
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: Stack(
                    children: [
                      for (final (i, s) in defaultCast.indexed)
                        Positioned(
                          left: i * 40.0,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: C.canvas, width: 3),
                            ),
                            child: Portrait(student: s, size: 52),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const Kiko(height: 72),
            ],
          ),
        ],
      );
    }

    // Wide: the class itself, waiting for you.
    return Container(
      padding: const EdgeInsets.all(48),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F172A), C.canvas],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          brand,
          const Spacer(),
          title,
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: blurb,
          ),
          const SizedBox(height: 36),
          SizedBox(
            height: 260,
            child: Row(
              children: [
                for (final (i, s) in defaultCast.take(4).indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(R.lg),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.asset(s.portrait, fit: BoxFit.cover),
                          Positioned(
                            left: 8,
                            bottom: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xB3090D16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                s.name,
                                style: sans(size: 13, weight: FontWeight.w500),
                              ),
                            ),
                          ),
                          if (i == 1)
                            Positioned(
                              top: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: const BoxDecoration(
                                  color: C.amber,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.front_hand,
                                  size: 16,
                                  color: Color(0xFF1A1200),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }
}

class _SignInCard extends StatelessWidget {
  const _SignInCard({
    required this.app,
    required this.busy,
    required this.error,
    required this.googleReady,
    required this.referral,
    required this.showReferral,
    required this.onShowReferral,
    required this.devEmail,
    required this.devName,
    required this.onGoogle,
    required this.onDev,
    required this.pwEmail,
    required this.pwPassword,
    required this.showPassword,
    required this.onShowPassword,
    required this.onPassword,
    required this.onGuest,
  });

  final AppState app;
  final bool busy;
  final String? error;
  final bool googleReady;
  final TextEditingController referral;
  final bool showReferral;
  final VoidCallback onShowReferral;
  final TextEditingController devEmail;
  final TextEditingController devName;
  final VoidCallback onGoogle;
  final VoidCallback onDev;
  final TextEditingController pwEmail;
  final TextEditingController pwPassword;
  final bool showPassword;
  final VoidCallback onShowPassword;
  final VoidCallback onPassword;
  final VoidCallback onGuest;

  @override
  Widget build(BuildContext context) {
    final cc = app.creditConfig;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: C.surface1,
        borderRadius: BorderRadius.circular(R.xl),
        border: Border.all(color: C.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Sign in to start practising',
            style: sans(size: 20, weight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          if (cc.signupBonusLeft > 0 && cc.signupBonus > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: C.emerald.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(R.md),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.card_giftcard,
                    size: 18,
                    color: C.emeraldLight,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Early users get ${fmtCredits(cc.signupBonus)} free credits · '
                      '${cc.signupBonusLeft} spots left',
                      style: sans(size: 13.5, color: C.emeraldLight),
                    ),
                  ),
                ],
              ),
            ),
          if (!app.serverReachable) ...[
            const SizedBox(height: 12),
            Text(
              "Can't reach the Plico server.",
              style: sans(size: 14, color: C.coral),
            ),
            TextButton(onPressed: app.retryServer, child: const Text('Retry')),
          ],
          const SizedBox(height: 20),
          if (app.auth.google && googleReady)
            kIsWeb
                ? Center(child: googleWebButton())
                : PillButton(
                    label: 'Continue with Google',
                    icon: Icons.account_circle_outlined,
                    color: C.text,
                    foreground: C.canvas,
                    loading: busy,
                    onPressed: GoogleAuth.canAuthenticate ? onGoogle : null,
                  )
          else if (app.serverReachable && !app.auth.dev)
            Text(
              "Google sign-in isn't available right now.",
              style: sans(size: 14, color: C.subtle),
            ),
          if (app.auth.guest && app.serverReachable) ...[
            const SizedBox(height: 12),
            PillButton(
              label: 'Continue as guest',
              icon: Icons.person_outline,
              filled: false,
              height: 46,
              loading: busy,
              onPressed: onGuest,
            ),
            const SizedBox(height: 6),
            Center(
              child: Text(
                '${fmtCredits(app.auth.guestCredits)} free credits. No sign-up.',
                style: sans(size: 13, color: C.subtle),
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (showReferral)
            _Input(
              controller: referral,
              hint: 'Referral code (optional)',
              icon: Icons.redeem_outlined,
              caps: true,
            )
          else
            Center(
              child: TextButton(
                onPressed: onShowReferral,
                child: Text(
                  'Have a referral code? It adds ${fmtCredits(cc.referralNewUser)} credits',
                  style: sans(size: 14, color: C.amberLight),
                ),
              ),
            ),
          if (app.auth.password) ...[
            if (showPassword) ...[
              const SizedBox(height: 10),
              _Input(
                controller: pwEmail,
                hint: 'Email',
                icon: Icons.alternate_email,
                email: true,
              ),
              const SizedBox(height: 8),
              _Input(
                controller: pwPassword,
                hint: 'Password',
                icon: Icons.lock_outline,
                obscure: true,
                onSubmit: onPassword,
              ),
              const SizedBox(height: 10),
              PillButton(
                label: 'Sign in',
                filled: false,
                height: 46,
                loading: busy,
                onPressed: onPassword,
              ),
            ] else
              Center(
                child: TextButton(
                  onPressed: onShowPassword,
                  child: Text(
                    'Sign in with email',
                    style: sans(size: 13.5, color: C.subtle),
                  ),
                ),
              ),
          ],
          if (error != null) ...[
            const SizedBox(height: 10),
            Text(error!, style: sans(size: 14, color: C.coral)),
          ],
          if (app.auth.dev) ...[
            const SizedBox(height: 18),
            const Divider(color: C.border),
            const SizedBox(height: 10),
            Text('Developer sign-in', style: label(size: 12, color: C.muted)),
            const SizedBox(height: 8),
            _Input(
              controller: devEmail,
              hint: 'Email',
              icon: Icons.alternate_email,
            ),
            const SizedBox(height: 8),
            _Input(
              controller: devName,
              hint: 'Name',
              icon: Icons.person_outline,
            ),
            const SizedBox(height: 10),
            PillButton(
              label: 'Sign in (dev)',
              filled: false,
              height: 46,
              loading: busy,
              onPressed: onDev,
            ),
          ],
          const SizedBox(height: 16),
          const GetTheApp(),
          const SizedBox(height: 14),
          Text(
            'Credits pay for your interviews and reports. '
            'Your interviews are saved as text to improve Plico.',
            textAlign: TextAlign.center,
            style: sans(size: 12.5, color: C.muted),
          ),
          const SizedBox(height: 10),
          PolicyLinks(site: app.publicUrl),
        ],
      ),
    );
  }
}

class _Input extends StatelessWidget {
  const _Input({
    required this.controller,
    required this.hint,
    required this.icon,
    this.caps = false,
    this.obscure = false,
    this.email = false,
    this.onSubmit,
  });
  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final bool caps;
  final bool obscure;
  final bool email;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: C.surface2,
      borderRadius: BorderRadius.circular(R.md),
      border: Border.all(color: C.borderStrong),
    ),
    child: Row(
      children: [
        Icon(icon, size: 18, color: C.subtle),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: controller,
            obscureText: obscure,
            autocorrect: !obscure && !email,
            enableSuggestions: !obscure && !email,
            keyboardType: email ? TextInputType.emailAddress : null,
            onSubmitted: onSubmit == null ? null : (_) => onSubmit!(),
            textCapitalization: caps
                ? TextCapitalization.characters
                : TextCapitalization.none,
            style: sans(size: 15),
            decoration: InputDecoration(hintText: hint),
          ),
        ),
      ],
    ),
  );
}
