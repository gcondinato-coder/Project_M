import 'package:flutter/material.dart';

import '../app_assets.dart';
import '../app_theme.dart' as app;

class ProjectLogo extends StatelessWidget {
  const ProjectLogo({
    super.key,
    required this.size,
    this.padding = 4,
    this.borderColor = app.appMutedOlive,
  });

  final double size;
  final double padding;
  final Color borderColor;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    padding: EdgeInsets.all(padding),
    decoration: BoxDecoration(
      color: app.themedColor(context, app.appPaper),
      shape: BoxShape.circle,
      border: Border.all(color: borderColor, width: 1.2),
      boxShadow: [
        BoxShadow(
          color: app.themedColor(context, app.appBark).withValues(alpha: 0.18),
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
          color: app.themedColor(context, app.appLeaf),
          child: Icon(Icons.eco, color: app.themedColor(context, app.appPaper)),
        ),
      ),
    ),
  );
}

class MangroveWordmark extends StatelessWidget {
  const MangroveWordmark({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'M.A.N.G.R.O.V.E',
    excludeSemantics: true,
    child: SizedBox(
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const _GradientText('M.A.N.G.R.'),
            SizedBox(width: 6),
            Transform.translate(
              offset: const Offset(0, 4),
              child: ProjectLogo(size: 38, padding: 4),
            ),
            SizedBox(width: 6),
            const _GradientText('.V.E'),
          ],
        ),
      ),
    ),
  );
}

class ProjectIntroduction extends StatelessWidget {
  const ProjectIntroduction({super.key, required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: const _IntroductionAccents(),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ProjectLogo(
            size: 48,
            padding: 3,
            borderColor: app.themedColor(context, app.appLeaf),
          ),
          SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _divider(context)),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'PROJECT',
                  style: TextStyle(
                    color: app.themedColor(context, app.appLeaf),
                    fontFamily: app.appFontSans,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 6,
                    height: 1.2,
                  ),
                ),
              ),
              Expanded(child: _divider(context)),
            ],
          ),
          SizedBox(height: 4),
          Container(
            width: 190,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF366C51), Color(0xFF20513B)],
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'INTRODUCING',
                style: TextStyle(
                  color: app.themedColor(context, app.appPaper),
                  fontFamily: app.appFontSans,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 5,
                  height: 1,
                ),
              ),
            ),
          ),
          SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: const _IntroductionWordmark(),
          ),
          SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF42594F),
                fontFamily: app.appFontSans,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.3,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _divider(BuildContext context) => Container(
    height: 1,
    color: app.themedColor(context, app.appLeaf).withValues(alpha: 0.35),
  );
}

class _IntroductionWordmark extends StatelessWidget {
  const _IntroductionWordmark();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'M.A.N.G.R.O.V.E',
    excludeSemantics: true,
    child: SizedBox(
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var index = 0; index < 8; index++) ...[
              if (index > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(3, 28, 3, 0),
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: app.themedColor(context, app.appLeaf),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              if (index == 5)
                ProjectLogo(
                  size: 38,
                  padding: 3,
                  borderColor: app.themedColor(context, app.appLeaf),
                )
              else
                _GradientText('MANGROVE'[index]),
            ],
          ],
        ),
      ),
    ),
  );
}

class _IntroductionAccents extends CustomPainter {
  const _IntroductionAccents();

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          app.appSage.withValues(alpha: 0.02),
          app.appSage.withValues(alpha: 0.10),
          app.appSage.withValues(alpha: 0.16),
        ],
      ).createShader(Offset.zero & size);
    final width = size.width;
    final height = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(0, 12)
        ..lineTo(width * 0.44, height * 0.91)
        ..quadraticBezierTo(width * 0.5, height, width * 0.56, height * 0.91)
        ..lineTo(width, 12)
        ..lineTo(width, 0)
        ..lineTo(width * 0.53, height * 0.72)
        ..quadraticBezierTo(
          width * 0.5,
          height * 0.76,
          width * 0.47,
          height * 0.72,
        )
        ..lineTo(0, 0)
        ..close(),
      backgroundPaint,
    );
  }

  @override
  bool shouldRepaint(_IntroductionAccents oldDelegate) => false;
}

class _GradientText extends StatelessWidget {
  const _GradientText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.srcIn,
    shaderCallback: (bounds) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        app.themedColor(context, app.appLeaf),
        app.themedColor(context, app.appMutedOlive),
        app.themedColor(context, app.appBark),
      ],
      stops: [0, 0.48, 1],
    ).createShader(bounds),
    child: Text(
      text,
      style: TextStyle(
        color: app.themedColor(context, app.appMutedOlive),
        fontFamily: app.appFontSans,
        fontSize: 48,
        fontWeight: FontWeight.w800,
        letterSpacing: 4.5,
        height: 0.95,
      ),
    ),
  );
}
