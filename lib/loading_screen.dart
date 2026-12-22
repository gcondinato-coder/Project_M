import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_assets.dart';
import 'app_theme.dart' as app;
import 'home_screen.dart';
import 'log_in.dart';
import 'services/auth_session.dart';
import 'services/terms_acceptance.dart';
import 'terms_and_conditions_screen.dart';

const _startupLoadingDuration = Duration(seconds: 6);
const _transitionLoadingDuration = Duration(seconds: 2);

class AppStartupScreen extends StatefulWidget {
  const AppStartupScreen({super.key});

  @override
  State<AppStartupScreen> createState() => _AppStartupScreenState();
}

class _AppStartupScreenState extends State<AppStartupScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(_openApp());
  }

  Future<void> _openApp() async {
    final rememberedUser = AuthSession.loadUser();
    await Future<void>.delayed(_startupLoadingDuration);
    final user = await rememberedUser;
    final hasAcceptedTerms =
        user != null && await TermsAcceptance.hasAccepted(user);

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) {
          if (user == null) return const LoginScreen();
          if (!hasAcceptedTerms) return TermsAcceptanceGate(user: user);
          return HomeScreen(user: user);
        },
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return const _OpeningLoadingView(
      message: 'Preparing your field workspace...',
    );
  }
}

class AppLoadingScreen extends StatefulWidget {
  const AppLoadingScreen({
    super.key,
    required this.destinationBuilder,
    required this.message,
    this.replaceAll = false,
    this.waitFor,
  });

  final WidgetBuilder destinationBuilder;
  final String message;
  final bool replaceAll;
  final Future<void>? waitFor;

  @override
  State<AppLoadingScreen> createState() => _AppLoadingScreenState();
}

class _AppLoadingScreenState extends State<AppLoadingScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      _transitionLoadingDuration,
      () => unawaited(_openDestination()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _openDestination() async {
    if (widget.waitFor != null) await widget.waitFor;
    if (!mounted) return;

    final route = MaterialPageRoute<void>(builder: widget.destinationBuilder);
    if (widget.replaceAll) {
      Navigator.of(context).pushAndRemoveUntil(route, (_) => false);
    } else {
      Navigator.of(context).pushReplacement(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _DotLoadingView(message: widget.message);
  }
}

class _OpeningLoadingView extends StatefulWidget {
  const _OpeningLoadingView({required this.message});

  final String message;

  @override
  State<_OpeningLoadingView> createState() => _OpeningLoadingViewState();
}

class _OpeningLoadingViewState extends State<_OpeningLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: app.themedColor(context, app.appPaper),
      body: SafeArea(
        child: Center(
          child: Semantics(
            label: widget.message,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1.04).animate(
                    CurvedAnimation(
                      parent: _controller,
                      curve: Curves.easeInOut,
                    ),
                  ),
                  child: Container(
                    width: 106,
                    height: 106,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: app.themedColor(context, app.appWhite),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: app.themedColor(context, app.appSage),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: app
                              .themedColor(context, app.appLeaf)
                              .withValues(alpha: 0.16),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        AppAssets.logoBadge,
                        fit: BoxFit.contain,
                        cacheWidth: AppImageCache.logoBadge,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.eco_rounded,
                          color: app.themedColor(context, app.appLeaf),
                          size: 48,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 24),
                Text(
                  'PROJECT M.A.N.G.R.O.V.E',
                  style: TextStyle(
                    color: app.themedColor(context, app.appBark),
                    fontFamily: app.appFontSerif,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.3,
                  ),
                ),
                SizedBox(height: 10),
                Text(
                  widget.message,
                  style: TextStyle(
                    color: app.themedColor(context, app.appMutedOlive),
                    fontFamily: app.appFontSans,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 20),
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DotLoadingView extends StatefulWidget {
  const _DotLoadingView({required this.message});

  final String message;

  @override
  State<_DotLoadingView> createState() => _DotLoadingViewState();
}

class _DotLoadingViewState extends State<_DotLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: app.themedColor(context, app.appPaper),
      body: SafeArea(
        child: Center(
          child: Semantics(
            label: widget.message,
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(4, (index) {
                        final progress = (_controller.value + index * 0.14) % 1;
                        final wave = (math.sin(progress * math.pi * 2) + 1) / 2;
                        return Transform.translate(
                          offset: Offset(0, -5 * wave),
                          child: Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: app
                                  .themedColor(context, app.appLeaf)
                                  .withValues(alpha: 0.35 + (0.65 * wave)),
                              shape: BoxShape.circle,
                            ),
                          ),
                        );
                      }),
                    );
                  },
                ),
                SizedBox(height: 18),
                Text(
                  widget.message,
                  style: TextStyle(
                    color: app.themedColor(context, app.appMutedOlive),
                    fontFamily: app.appFontSans,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
