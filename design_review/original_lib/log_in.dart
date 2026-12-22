import 'package:flutter/material.dart';

import 'app_assets.dart';
import 'app_theme.dart' as app;
import 'core/input_validators.dart';
import 'home_screen.dart';
import 'loading_screen.dart';
import 'services/auth_api.dart';
import 'services/auth_session.dart';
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
  void dispose() {
    _authApi.close();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (!(_formKey.currentState?.validate() ?? false) || _isSigningIn) return;

    setState(() => _isSigningIn = true);

    final result = await _authApi.login(
      email: _emailController.text.trim(),
      password: _passwordController.text,
    );

    if (!mounted) return;

    if (result.isSuccess) {
      try {
        if (_rememberMe) {
          await AuthSession.saveUser(result.user!);
        } else {
          await AuthSession.clear();
        }
      } on Exception {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Signed in, but this device could not save your session.',
              ),
            ),
          );
        }
      }
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => AppLoadingScreen(
            message: 'Loading your field workspace...',
            replaceAll: true,
            destinationBuilder: (_) => HomeScreen(user: result.user!),
          ),
        ),
      );
      return;
    }

    setState(() => _isSigningIn = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message ?? 'Login failed.'),
        backgroundColor: app.appLeaf,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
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
                app.appSage.withValues(alpha: 0.32),
                app.appPaper,
                app.appPaper,
              ],
              stops: const [0, 0.38, 1],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 430),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            constraints.maxHeight < 700 ? 14 : 28,
                            20,
                            20,
                          ),
                          child: Column(
                            children: [
                              const _LogoMark(),
                              const SizedBox(height: 16),
                              const _ProjectIntro(),
                              const SizedBox(height: 22),
                              _LoginCard(
                                formKey: _formKey,
                                emailController: _emailController,
                                passwordController: _passwordController,
                                obscurePassword: _obscurePassword,
                                isSigningIn: _isSigningIn,
                                rememberMe: _rememberMe,
                                validateEmail: InputValidators.email,
                                validatePassword: InputValidators.password,
                                onTogglePassword: () {
                                  setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  );
                                },
                                onRememberChanged: (value) {
                                  setState(() => _rememberMe = value);
                                },
                                onSignIn: _signIn,
                              ),
                              const SizedBox(height: 14),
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
        ),
      ),
    );
  }
}

class _LogoMark extends StatelessWidget {
  const _LogoMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 86,
      height: 86,
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: app.appPaper,
        shape: BoxShape.circle,
        border: Border.all(color: app.appLeaf.withValues(alpha: 0.18), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: app.appLeaf.withValues(alpha: 0.18),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipOval(
        child: Image.asset(
          AppAssets.logoBadge,
          fit: BoxFit.contain,
          cacheWidth: AppImageCache.logoBadge,
          errorBuilder: (_, _, _) => Container(
            color: app.appSage,
            child: const Icon(Icons.eco, color: app.appPaper),
          ),
        ),
      ),
    );
  }
}

class _ProjectIntro extends StatelessWidget {
  const _ProjectIntro();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 10),
      child: Column(
        children: [
          _LoginBrandPill(),
          SizedBox(height: 11),
          Text(
            'PROJECT M.A.N.G.R.O.V.E',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: app.appBark,
              fontFamily: app.appFontSerif,
              fontSize: 23,
              fontWeight: FontWeight.w800,
              height: 1.05,
            ),
          ),
          SizedBox(height: 9),
          Text(
            'Navigate to sampling points, collect soil data, and support mangrove rehabilitation.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: app.appBark,
              fontFamily: app.appFontSans,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoginBrandPill extends StatelessWidget {
  const _LoginBrandPill();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: app.appLeaf.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: app.appLeaf.withValues(alpha: 0.20)),
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.eco_outlined, color: app.appLeaf, size: 14),
        SizedBox(width: 5),
        Text(
          'FIELD DATA PLATFORM',
          style: TextStyle(
            color: app.appLeaf,
            fontFamily: app.appFontSans,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
      ],
    ),
  );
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
        color: app.appPaper.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: app.appSage.withValues(alpha: 0.82),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.10),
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
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: app.appLeaf.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const Icon(Icons.lock_person_outlined, color: app.appLeaf),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Field Team Access',
                            style: TextStyle(
                              color: app.appBark,
                              fontFamily: app.appFontSerif,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              height: 1,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Sign in to view sampling points and sync field data.',
                            style: TextStyle(
                              color: app.appBark.withValues(alpha: 0.66),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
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
                  style: const TextStyle(
                    color: app.appBark,
                    fontFamily: app.appFontSans,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: _fieldDecoration(
                    label: 'Email',
                    icon: Icons.mail_outline,
                  ),
                ),
                const SizedBox(height: 14),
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
                  style: const TextStyle(
                    color: app.appBark,
                    fontFamily: app.appFontSans,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: _fieldDecoration(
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
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: Checkbox(
                        value: rememberMe,
                        onChanged: isSigningIn
                            ? null
                            : (value) => onRememberChanged(value ?? false),
                        activeColor: app.appLeaf,
                        checkColor: app.appPaper,
                        side: BorderSide(
                          color: app.appMutedOlive.withValues(alpha: 0.7),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Expanded(
                      child: Text(
                        'Keep me signed in',
                        style: TextStyle(
                          color: app.appBark,
                          fontFamily: app.appFontSans,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: isSigningIn ? null : () {},
                      style: TextButton.styleFrom(
                        foregroundColor: app.appLeaf,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        'Forgot password?',
                        style: TextStyle(
                          color: app.appLeaf,
                          fontFamily: app.appFontSans,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          height: 1,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _TapTarget(
                  onTap: onSignIn,
                  enabled: !isSigningIn,
                  child: Container(
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: app.appLeaf,
                      borderRadius: BorderRadius.circular(13),
                      boxShadow: [
                        BoxShadow(
                          color: app.appLeaf.withValues(alpha: 0.25),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: isSigningIn
                        ? const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'Signing in',
                                style: TextStyle(
                                  color: app.appPaper,
                                  fontFamily: app.appFontSerif,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  height: 1,
                                ),
                              ),
                              SizedBox(width: 8),
                              ThreeDotLoading(color: app.appPaper),
                            ],
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'Sign In',
                                style: TextStyle(
                                  color: app.appPaper,
                                  fontFamily: app.appFontSerif,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  height: 1,
                                ),
                              ),
                              SizedBox(width: 8),
                              Icon(
                                Icons.arrow_forward_rounded,
                                color: app.appPaper,
                                size: 20,
                              ),
                            ],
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

class _SecurityNote extends StatelessWidget {
  const _SecurityNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: app.appPaper.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(14),
        border: Border.all(color: app.appSage.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.verified_user_outlined,
            color: app.appLeaf,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Secure access for authorized Project M.A.N.G.R.O.V.E users.',
              style: TextStyle(
                color: app.appBark.withValues(alpha: 0.76),
                fontFamily: app.appFontSans,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                height: 1.22,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

InputDecoration _fieldDecoration({
  required String label,
  required IconData icon,
  Widget? suffixIcon,
}) {
  return InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(
      color: app.appMutedOlive,
      fontFamily: app.appFontSans,
      fontWeight: FontWeight.w600,
    ),
    prefixIcon: Icon(icon, color: app.appLeaf),
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: app.appPaper,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: app.appSage.withValues(alpha: 0.70)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: app.appSage.withValues(alpha: 0.55)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: app.appLeaf, width: 1.3),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: app.appDanger.withValues(alpha: 0.8)),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: app.appDanger.withValues(alpha: 0.95)),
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
