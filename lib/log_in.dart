import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart' as app;
import 'core/input_validators.dart';
import 'services/app_notifications.dart';
import 'services/auth_api.dart';
import 'services/auth_session.dart';
import 'terms_and_conditions_screen.dart';
import 'widgets/project_branding.dart';
import 'widgets/three_dot_loading.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _authApi = AuthApi();

  bool _obscurePassword = true;
  bool _isSigningIn = false;
  bool _rememberMe = true;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreRememberedEmail());
  }

  Future<void> _restoreRememberedEmail() async {
    final user = await AuthSession.loadUser();
    if (!mounted || _isSigningIn || _emailController.text.isNotEmpty) return;
    if (user != null) _emailController.text = user.email;
  }

  @override
  void dispose() {
    _authApi.close();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _backToLanding() {
    if (_isSigningIn) return;

    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  Future<void> _signIn() async {
    if (_isSigningIn || !(_formKey.currentState?.validate() ?? false)) return;

    FocusScope.of(context).unfocus();
    setState(() => _isSigningIn = true);
    // Let the button feedback paint even when offline sign-in is instant.
    final animationFinished = Future<void>.delayed(
      const Duration(milliseconds: 600),
    );

    final result = await _authApi.login(
      email: _emailController.text.trim(),
      password: _passwordController.text,
    );
    await animationFinished;

    if (!mounted) return;

    if (result.isSuccess) {
      try {
        if (_rememberMe) {
          await AuthSession.saveUser(result.user!);
        } else {
          await AuthSession.clear();
        }
        await AuthSession.saveSyncToken(
          result.user!,
          result.accessToken,
          remember: _rememberMe,
        );
      } on Object {
        if (mounted) {
          AppNotifications.show(
            context,
            message: 'Signed in, but this device could not save your session.',
          );
        }
      }
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => TermsAcceptanceGate(user: result.user!),
        ),
        (_) => false,
      );
      return;
    }

    setState(() => _isSigningIn = false);
    AppNotifications.show(
      context,
      message: result.message ?? 'Login failed.',
      owner: this,
      shouldShow: () => mounted,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFFF4F8F3),
                Color(0xFFFAFBF7),
                app.themedColor(context, app.appPaper),
              ],
              stops: [0, 0.38, 1],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                if (Navigator.of(context).canPop())
                  Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 430),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                        child: Row(
                          children: [
                            const Spacer(),
                            IconButton.filledTonal(
                              tooltip: 'Back',
                              onPressed: _isSigningIn ? null : _backToLanding,
                              style: IconButton.styleFrom(
                                backgroundColor: app.themedColor(
                                  context,
                                  app.appSage,
                                ),
                                foregroundColor: app.themedColor(
                                  context,
                                  app.appBark,
                                ),
                                fixedSize: const Size(40, 40),
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: Icon(Icons.arrow_back_rounded, size: 18),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: Align(
                            alignment: const Alignment(0, -0.24),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 430),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  16,
                                  20,
                                  20,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 390,
                                      ),
                                      child: Transform.translate(
                                        offset: const Offset(0, -12),
                                        child: const ProjectIntroduction(
                                          subtitle:
                                              'Sign in with your administrator-approved account.',
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: 12),
                                    _LoginCard(
                                      formKey: _formKey,
                                      emailController: _emailController,
                                      passwordController: _passwordController,
                                      obscurePassword: _obscurePassword,
                                      isSigningIn: _isSigningIn,
                                      rememberMe: _rememberMe,
                                      validateEmail: InputValidators.email,
                                      validatePassword:
                                          InputValidators.password,
                                      onTogglePassword: () {
                                        setState(
                                          () => _obscurePassword =
                                              !_obscurePassword,
                                        );
                                      },
                                      onRememberChanged: (value) {
                                        setState(() => _rememberMe = value);
                                      },
                                      onSignIn: _signIn,
                                    ),
                                    SizedBox(height: 12),
                                    const _SecurityNote(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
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

class _LoginCard extends StatelessWidget {
  const _LoginCard({
    required this.formKey,
    required this.emailController,
    required this.passwordController,
    required this.obscurePassword,
    required this.isSigningIn,
    required this.rememberMe,
    required this.validateEmail,
    required this.validatePassword,
    required this.onTogglePassword,
    required this.onRememberChanged,
    required this.onSignIn,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool obscurePassword;
  final bool isSigningIn;
  final bool rememberMe;
  final FormFieldValidator<String> validateEmail;
  final FormFieldValidator<String> validatePassword;
  final VoidCallback onTogglePassword;
  final ValueChanged<bool> onRememberChanged;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appPaper).withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: app.themedColor(context, app.appSage).withValues(alpha: 0.82),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.10),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: AutofillGroup(
          child: Form(
            key: formKey,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: emailController,
                  autofillHints: const [
                    AutofillHints.username,
                    AutofillHints.email,
                  ],
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  validator: validateEmail,
                  enabled: !isSigningIn,
                  style: TextStyle(
                    color: app.themedColor(context, app.appBark),
                    fontFamily: app.appFontSans,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: _fieldDecoration(
                    context,
                    label: 'Email',
                    icon: Icons.mail_outline,
                  ),
                ),
                SizedBox(height: 14),
                TextFormField(
                  controller: passwordController,
                  autofillHints: const [AutofillHints.password],
                  obscureText: obscurePassword,
                  textInputAction: TextInputAction.done,
                  validator: validatePassword,
                  enabled: !isSigningIn,
                  onFieldSubmitted: (_) {
                    if (!isSigningIn) onSignIn();
                  },
                  style: TextStyle(
                    color: app.themedColor(context, app.appBark),
                    fontFamily: app.appFontSans,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: _fieldDecoration(
                    context,
                    label: 'Password',
                    icon: Icons.lock_outline,
                    suffixIcon: IconButton(
                      tooltip: obscurePassword
                          ? 'Show password'
                          : 'Hide password',
                      onPressed: isSigningIn ? null : onTogglePassword,
                      icon: Icon(
                        obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 12),
                _LoginOptions(
                  rememberMe: rememberMe,
                  isSigningIn: isSigningIn,
                  onRememberChanged: onRememberChanged,
                ),
                SizedBox(height: 14),
                _TapTarget(
                  onTap: onSignIn,
                  enabled: !isSigningIn,
                  child: Container(
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: app.themedColor(context, app.appLeaf),
                      borderRadius: BorderRadius.circular(13),
                      boxShadow: [
                        BoxShadow(
                          color: app
                              .themedColor(context, app.appLeaf)
                              .withValues(alpha: 0.25),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Semantics(
                      liveRegion: isSigningIn,
                      child: AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween<double>(
                              begin: 0.96,
                              end: 1,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: isSigningIn
                            ? Row(
                                key: ValueKey('signing-in'),
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    'Signing in',
                                    style: TextStyle(
                                      color: app.themedColor(
                                        context,
                                        app.appPaper,
                                      ),
                                      fontFamily: app.appFontSerif,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      height: 1,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  ThreeDotLoading(
                                    color: app.themedColor(
                                      context,
                                      app.appPaper,
                                    ),
                                  ),
                                ],
                              )
                            : Row(
                                key: ValueKey('sign-in'),
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    'Sign In',
                                    style: TextStyle(
                                      color: app.themedColor(
                                        context,
                                        app.appPaper,
                                      ),
                                      fontFamily: app.appFontSerif,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      height: 1,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Icon(
                                    Icons.arrow_forward_rounded,
                                    color: app.themedColor(
                                      context,
                                      app.appPaper,
                                    ),
                                    size: 20,
                                  ),
                                ],
                              ),
                      ),
                    ),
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

class _LoginOptions extends StatelessWidget {
  const _LoginOptions({
    required this.rememberMe,
    required this.isSigningIn,
    required this.onRememberChanged,
  });

  final bool rememberMe;
  final bool isSigningIn;
  final ValueChanged<bool> onRememberChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 34,
        height: 34,
        child: Checkbox(
          value: rememberMe,
          onChanged: isSigningIn
              ? null
              : (value) => onRememberChanged(value ?? false),
          activeColor: app.themedColor(context, app.appLeaf),
          checkColor: app.themedColor(context, app.appPaper),
          side: BorderSide(
            color: app
                .themedColor(context, app.appMutedOlive)
                .withValues(alpha: 0.7),
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
      ),
      SizedBox(width: 4),
      Expanded(
        child: Text(
          'Keep me signed in',
          style: TextStyle(
            color: app.themedColor(context, app.appBark),
            fontFamily: app.appFontSans,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );
}

class _SecurityNote extends StatelessWidget {
  const _SecurityNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appPaper).withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: app.themedColor(context, app.appSage).withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.verified_user_outlined,
            color: app.themedColor(context, app.appLeaf),
            size: 14,
          ),
          SizedBox(width: 5),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.center,
              child: Text(
                'Secure access for authorized Project M.A.N.G.R.O.V.E users.',
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: app
                      .themedColor(context, app.appBark)
                      .withValues(alpha: 0.76),
                  fontFamily: app.appFontSans,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

InputDecoration _fieldDecoration(
  BuildContext context, {
  required String label,
  required IconData icon,
  Widget? suffixIcon,
}) {
  return InputDecoration(
    hintText: label,
    hintStyle: TextStyle(
      color: app.themedColor(context, app.appMutedOlive),
      fontFamily: app.appFontSans,
      fontWeight: FontWeight.w600,
    ),
    prefixIcon: Icon(icon, color: app.themedColor(context, app.appLeaf)),
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: app.themedColor(context, app.appPaper),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: app.themedColor(context, app.appSage).withValues(alpha: 0.70),
      ),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: app.themedColor(context, app.appSage).withValues(alpha: 0.55),
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: app.themedColor(context, app.appLeaf),
        width: 1.3,
      ),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: app.themedColor(context, app.appDanger).withValues(alpha: 0.8),
      ),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: app.themedColor(context, app.appDanger).withValues(alpha: 0.95),
      ),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
  );
}

class _TapTarget extends StatelessWidget {
  const _TapTarget({
    required this.onTap,
    required this.enabled,
    required this.child,
  });

  final VoidCallback onTap;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: child,
    );
  }
}
