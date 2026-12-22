import 'package:flutter/material.dart';

import 'app_assets.dart';
import 'app_theme.dart' as app;
import 'loading_screen.dart';
import 'log_in.dart';

class LandingScreen extends StatelessWidget {
  const LandingScreen({super.key});

  void _goLogin(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AppLoadingScreen(
          message: 'Opening secure access...',
          destinationBuilder: _loginDestination,
        ),
      ),
    );
  }

  static Widget _loginDestination(BuildContext context) => const LoginScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: app.appPaper,
      body: SafeArea(
        bottom: false,
        child: DecoratedBox(
          decoration: const BoxDecoration(color: app.appPaper),
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  children: [
                    _Header(onLogin: () => _goLogin(context)),
                    _Hero(onLogin: () => _goLogin(context)),
                    const _FeatureStrip(),
                    const _WorkflowArea(),
                    const _Footer(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 68,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: app.appPaper.withValues(alpha: 0.96),
        border: Border.all(color: app.appMutedOlive, width: 1),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(4)),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.16),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          const _RoundLogo(size: 52, padding: 2.5),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'P R O J E C T',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: app.appBark,
                    fontFamily: app.appFontSans,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                    height: 1,
                  ),
                ),
                SizedBox(height: 7),
                Text(
                  'M.A.N.G.R.O.V.E',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: app.appLeaf,
                    fontFamily: app.appFontSans,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _TapTarget(
            onTap: onLogin,
            child: Container(
              height: 40,
              width: 76,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: app.appPaper,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: app.appSage, width: 1.3),
              ),
              child: const Text(
                'Log In',
                style: TextStyle(
                  color: app.appBark,
                  fontFamily: app.appFontSans,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 82, 16, 54),
      decoration: const BoxDecoration(color: app.appPaper),
      child: Column(
        children: [
          const Text(
            'P R O J E C T',
            style: TextStyle(
              color: app.appLeaf,
              fontFamily: app.appFontSans,
              fontSize: 18,
              fontWeight: FontWeight.w500,
              letterSpacing: 4,
              height: 1,
            ),
          ),
          const SizedBox(height: 16),
          const _MangroveWordmark(),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Container(
              width: 224,
              height: 28,
              alignment: Alignment.center,
              color: app.appLeaf,
              child: const Text(
                'I N T R O D U C I N G',
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  color: app.appPaper,
                  fontFamily: app.appFontSerif,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.6,
                  height: 1,
                ),
              ),
            ),
          ),
          const SizedBox(height: 44),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18),
            child: Text(
              'Navigate to AI-generated sampling points, collect soil data, '
              'and contribute to data-driven mangrove rehabilitation.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: app.appBark,
                fontFamily: app.appFontSans,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(height: 42),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _HeroButton(
                label: 'Log In',
                width: 122,
                color: app.appPaper,
                textColor: app.appBark,
                borderColor: app.appSage,
                onTap: onLogin,
              ),
              const SizedBox(width: 21),
              _HeroButton(
                label: 'Get Started',
                width: 122,
                color: app.appLeaf,
                textColor: app.appPaper,
                borderColor: app.appLeaf,
                onTap: onLogin,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MangroveWordmark extends StatelessWidget {
  const _MangroveWordmark();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 340,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const _GradientText('M.A.N.G.R.'),
            const SizedBox(width: 6),
            const _RoundLogo(size: 34, padding: 4),
            const SizedBox(width: 6),
            const _GradientText('.V.E'),
          ],
        ),
      ),
    );
  }
}

class _GradientText extends StatelessWidget {
  const _GradientText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) {
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [app.appLeaf, app.appMutedOlive, app.appBark],
          stops: [0, 0.48, 1],
        ).createShader(bounds);
      },
      child: Text(
        text,
        style: const TextStyle(
          color: app.appMutedOlive,
          fontFamily: app.appFontSans,
          fontSize: 42,
          fontWeight: FontWeight.w800,
          letterSpacing: 5,
          height: 0.95,
        ),
      ),
    );
  }
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({
    required this.label,
    required this.width,
    required this.color,
    required this.textColor,
    required this.borderColor,
    required this.onTap,
  });

  final String label;
  final double width;
  final Color color;
  final Color textColor;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _TapTarget(
      onTap: onTap,
      child: Container(
        width: width,
        height: 45,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor, width: 1.2),
          boxShadow: [
            if (color != app.appPaper)
              BoxShadow(
                color: app.appSage.withValues(alpha: 0.55),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
          ],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: textColor,
            fontFamily: app.appFontSerif,
            fontSize: 15,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      ),
    );
  }
}

class _FeatureStrip extends StatelessWidget {
  const _FeatureStrip();

  static const List<_FeatureData> features = [
    _FeatureData(
      'GPS-Guided Sampling',
      Icons.location_on,
      AppAssets.gpsSampling,
    ),
    _FeatureData('Soil Probe Integration', Icons.grass, AppAssets.soilProbe),
    _FeatureData('GIS-Powered Analysis', Icons.map, AppAssets.gisAnalysis),
    _FeatureData(
      'Offline Data Collection',
      Icons.wifi_off,
      AppAssets.offlineCollection,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 58),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 12.0;
          final tileWidth = (constraints.maxWidth - gap) / 2;

          return Column(
            children: [
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final feature in features)
                    SizedBox(
                      width: tileWidth,
                      child: _FeaturePill(feature: feature),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final feature in features)
                    _ImageTile(feature: feature, size: tileWidth),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _FeaturePill extends StatelessWidget {
  const _FeaturePill({required this.feature});

  final _FeatureData feature;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: app.appPaper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSage),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.12),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(feature.icon, size: 16, color: app.appLeaf),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              feature.label,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: const TextStyle(
                color: app.appBark,
                fontFamily: app.appFontSans,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImageTile extends StatelessWidget {
  const _ImageTile({required this.feature, required this.size});

  final _FeatureData feature;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.08),
      decoration: BoxDecoration(
        color: app.appPaper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSage, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.10),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Image.asset(
        feature.image,
        fit: BoxFit.contain,
        cacheWidth: AppImageCache.featureTile,
        errorBuilder: (_, _, _) =>
            Icon(feature.icon, color: app.appLeaf, size: 34),
      ),
    );
  }
}

class _WorkflowArea extends StatelessWidget {
  const _WorkflowArea();

  static const steps = [
    _StepData(
      number: '01',
      title: 'Receive AI Sampling Points',
      body:
          'The platform generates optimal sampling locations based on GIS terrain data and rehabilitation priorities.',
    ),
    _StepData(
      number: '02',
      title: 'Collect Soil Measurements',
      body:
          'Navigate to each GPS-pinned point and measure pH, moisture, salinity, and NPK levels - even offline.',
    ),
    _StepData(
      number: '03',
      title: 'Synchronize & Analyze',
      body:
          'Upload results to the M.A.N.G.R.O.V.E platform for automated analysis, reporting, and rehabilitation recommendations.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 62),
      child: Column(
        children: [
          for (final step in steps) _StepCard(step: step),
          const SizedBox(height: 4),
          const _OrthoCard(),
        ],
      ),
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({required this.step});

  final _StepData step;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: app.appPaper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSage, width: 1),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.07),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 44,
            child: Text(
              step.number,
              style: const TextStyle(
                color: app.appMutedOlive,
                fontFamily: app.appFontSerif,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: app.appBark,
                    fontFamily: app.appFontSans,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  step.body,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: app.appBark,
                    fontFamily: app.appFontSans,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.28,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OrthoCard extends StatelessWidget {
  const _OrthoCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 254,
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 12),
      decoration: BoxDecoration(
        color: app.appPaper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSand, width: 1),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'ORTHOMOSAIC',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: app.appBark,
                fontFamily: app.appFontSans,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
                height: 1,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Image.asset(
              AppAssets.orthomosaic,
              fit: BoxFit.contain,
              cacheWidth: AppImageCache.orthomosaic,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.satellite_alt, color: app.appLeaf, size: 88),
            ),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [app.appLeaf, app.appBark],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              _FooterMark(),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'M.A.N.G.R.O.V.E',
                      style: TextStyle(
                        color: app.appPaper,
                        fontFamily: app.appFontSans,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.7,
                        height: 1,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Field intelligence for coastal restoration',
                      style: TextStyle(
                        color: app.appSage,
                        fontFamily: app.appFontSans,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'AI-guided sampling and soil data for mangrove rehabilitation teams.',
            style: TextStyle(
              color: app.appPaper.withValues(alpha: 0.86),
              fontFamily: app.appFontSans,
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: app.appPaper.withValues(alpha: 0.25)),
          const SizedBox(height: 10),
          const _FooterLine(
            icon: Icons.facebook,
            text: 'Facebook: Project M.A.N.G.R.O.V.E',
          ),
          const SizedBox(height: 5),
          const _FooterLine(
            icon: Icons.mail_outline,
            text: 'Email: projectmangrove@gmail.com',
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  '(c) 2026 Project M.A.N.G.R.O.V.E.',
                  style: TextStyle(
                    color: app.appPaper.withValues(alpha: 0.68),
                    fontFamily: app.appFontSans,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'FIELD PLATFORM',
                style: TextStyle(
                  color: app.appSage.withValues(alpha: 0.92),
                  fontFamily: app.appFontSans,
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FooterMark extends StatelessWidget {
  const _FooterMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: app.appPaper.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: app.appPaper.withValues(alpha: 0.3)),
      ),
      child: const Icon(Icons.eco_rounded, color: app.appPaper, size: 21),
    );
  }
}

class _FooterLine extends StatelessWidget {
  const _FooterLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: app.appSage, size: 15),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: app.appPaper.withValues(alpha: 0.86),
              fontFamily: app.appFontSans,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              height: 1.15,
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundLogo extends StatelessWidget {
  const _RoundLogo({required this.size, this.padding = 4});

  final double size;
  final double padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: app.appPaper,
        shape: BoxShape.circle,
        border: Border.all(color: app.appMutedOlive, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.18),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: ClipOval(
        child: Image.asset(
          AppAssets.logoBadge,
          fit: BoxFit.contain,
          cacheWidth: AppImageCache.logoBadge,
          errorBuilder: (_, _, _) => Container(
            color: app.appLeaf,
            child: const Icon(Icons.eco, color: app.appPaper),
          ),
        ),
      ),
    );
  }
}

class _TapTarget extends StatelessWidget {
  const _TapTarget({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    );
  }
}

class _FeatureData {
  const _FeatureData(this.label, this.icon, this.image);

  final String label;
  final IconData icon;
  final String image;
}

class _StepData {
  const _StepData({
    required this.number,
    required this.title,
    required this.body,
  });

  final String number;
  final String title;
  final String body;
}
