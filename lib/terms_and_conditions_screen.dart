import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart' as app;
import 'home_screen.dart';
import 'loading_screen.dart';
import 'models/user_profile.dart';
import 'services/app_notifications.dart';
import 'services/auth_session.dart';
import 'services/terms_acceptance.dart';

class TermsAcceptanceGate extends StatefulWidget {
  const TermsAcceptanceGate({super.key, required this.user});

  final UserProfile user;

  @override
  State<TermsAcceptanceGate> createState() => _TermsAcceptanceGateState();
}

class _TermsAcceptanceGateState extends State<TermsAcceptanceGate> {
  bool _acceptanceWasChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _checkTermsAcceptance(),
    );
  }

  Future<void> _checkTermsAcceptance() async {
    if (!mounted || _acceptanceWasChecked) return;
    _acceptanceWasChecked = true;
    final hasAccepted = await TermsAcceptance.hasAccepted(widget.user);
    if (!mounted) return;
    if (hasAccepted) {
      _openWorkspace();
      return;
    }

    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TermsAndConditionsDialog(onAccept: _acceptTerms),
    );
    if (!mounted) return;

    if (agreed == true) {
      _openWorkspace();
      return;
    }
    await _declineTerms();
  }

  void _openWorkspace() {
    final user = widget.user;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => AppLoadingScreen(
          message: 'Preparing your field workspace...',
          replaceAll: true,
          destinationBuilder: (_) => HomeScreen(user: user),
        ),
      ),
      (_) => false,
    );
  }

  Future<void> _acceptTerms() => TermsAcceptance.accept(widget.user);

  Future<void> _declineTerms() async {
    try {
      await AuthSession.clear();
    } on Object {
      // The user can still return to login if clearing local storage fails.
    }
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/login', (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class TermsAndConditionsDialog extends StatefulWidget {
  const TermsAndConditionsDialog({super.key, required this.onAccept});

  final Future<void> Function() onAccept;

  @override
  State<TermsAndConditionsDialog> createState() =>
      _TermsAndConditionsDialogState();
}

class _TermsAndConditionsDialogState extends State<TermsAndConditionsDialog> {
  late final Future<String> _terms = rootBundle.loadString(
    'assets/legal/terms_and_conditions.txt',
  );
  bool _agreed = false;
  bool _isSubmitting = false;

  Future<void> _continueToWorkspace() async {
    if (!_agreed || _isSubmitting) return;

    setState(() => _isSubmitting = true);
    try {
      await widget.onAccept();
      if (mounted) Navigator.of(context).pop(true);
    } on Object {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      AppNotifications.show(
        context,
        message: 'Could not record your agreement. Please try again.',
        owner: this,
        shouldShow: () => mounted,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: app.themedColor(context, app.appPaper),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: SizedBox(
          height: screenSize.height * 0.82,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 14, 12),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: app
                            .themedColor(context, app.appLeaf)
                            .withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.gavel_rounded,
                        color: app.themedColor(context, app.appLeaf),
                        size: 21,
                      ),
                    ),
                    SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Terms and Conditions',
                            style: TextStyle(
                              color: app.themedColor(context, app.appBark),
                              fontFamily: app.appFontSerif,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Version 2.0 - October 1, 2026',
                            style: TextStyle(
                              color: app.themedColor(
                                context,
                                app.appMutedOlive,
                              ),
                              fontFamily: app.appFontSans,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: app
                    .themedColor(context, app.appSage)
                    .withValues(alpha: 0.72),
              ),
              Expanded(
                child: FutureBuilder<String>(
                  future: _terms,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'The Terms and Conditions could not be loaded.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      );
                    }
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                      child: SelectableText(
                        snapshot.data ?? '',
                        style: TextStyle(
                          color: app
                              .themedColor(context, app.appBark)
                              .withValues(alpha: 0.82),
                          fontFamily: app.appFontSans,
                          fontSize: 12.5,
                          height: 1.42,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Divider(
                height: 1,
                color: app
                    .themedColor(context, app.appSage)
                    .withValues(alpha: 0.72),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                child: Column(
                  children: [
                    CheckboxListTile(
                      value: _agreed,
                      onChanged: _isSubmitting
                          ? null
                          : (checked) =>
                                setState(() => _agreed = checked ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'I have read and agree to the Terms and Conditions.',
                        style: TextStyle(
                          color: app.themedColor(context, app.appBark),
                          fontFamily: app.appFontSans,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: _isSubmitting
                              ? null
                              : () => Navigator.of(context).pop(false),
                          child: Text('Decline'),
                        ),
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: _agreed && !_isSubmitting
                              ? _continueToWorkspace
                              : null,
                          icon: _isSubmitting
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: app.themedColor(
                                      context,
                                      app.appPaper,
                                    ),
                                  ),
                                )
                              : Icon(Icons.arrow_forward_rounded),
                          label: Text(_isSubmitting ? 'Saving...' : 'Next'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
