import 'package:flutter/material.dart';

import '../app_theme.dart' as app;
import '../widgets/three_dot_loading.dart';

class QuickActions extends StatelessWidget {
  const QuickActions({
    super.key,
    required this.onTap,
    this.navigateNotificationCount = 0,
    this.onPreviewNotification,
    this.tutorialTargetKeys = const {},
  });

  final ValueChanged<String> onTap;
  final int navigateNotificationCount;
  final VoidCallback? onPreviewNotification;
  final Map<String, GlobalKey> tutorialTargetKeys;

  static const _actions = [
    _ActionData('Navigate', Icons.navigation_outlined, app.appLeaf),
    _ActionData(
      'Monitoring',
      Icons.science_outlined,
      app.appSand,
      singleLine: true,
    ),
    _ActionData('Test Soil', Icons.sensors_outlined, app.appLeaf),
    _ActionData('Previous Tests', Icons.history_rounded, app.appMutedOlive),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Text(
                'Quick Actions',
                style: TextStyle(
                  color: app.themedColor(context, app.appBark),
                  fontFamily: app.appFontSerif,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              if (onPreviewNotification != null)
                IconButton(
                  tooltip: 'Preview notification',
                  onPressed: onPreviewNotification,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.notifications_active_outlined,
                    color: app.themedColor(context, app.appLeaf),
                    size: 21,
                  ),
                ),
            ],
          ),
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _actions.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.65,
          ),
          itemBuilder: (context, index) {
            final action = _actions[index];
            return KeyedSubtree(
              key: tutorialTargetKeys[action.label],
              child: _ActionTile(
                action: action,
                onTap: () => onTap(action.label),
                notificationCount: action.label == 'Navigate'
                    ? navigateNotificationCount
                    : 0,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _ActionTile extends StatefulWidget {
  const _ActionTile({
    required this.action,
    required this.onTap,
    required this.notificationCount,
  });

  final _ActionData action;
  final VoidCallback onTap;
  final int notificationCount;

  @override
  State<_ActionTile> createState() => _ActionTileState();
}

class _ActionTileState extends State<_ActionTile> {
  bool _isPressed = false;
  bool _isOpening = false;

  void _setPressed(bool value) {
    if (_isPressed != value) {
      setState(() => _isPressed = value);
    }
  }

  Future<void> _openAction() async {
    if (_isOpening) return;
    setState(() {
      _isOpening = true;
      _isPressed = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    setState(() {
      _isOpening = false;
      _isPressed = false;
    });
    widget.onTap();
  }

  Widget _buildLabel() {
    final label = Text(
      widget.action.label,
      maxLines: widget.action.singleLine ? 1 : 2,
      softWrap: !widget.action.singleLine,
      textAlign: TextAlign.start,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: app.themedColor(context, app.appBark),
        fontFamily: app.appFontSans,
        fontSize: widget.action.singleLine ? 15 : 13,
        fontWeight: FontWeight.w800,
        height: 1.1,
      ),
    );
    return widget.action.singleLine
        ? FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: label,
          )
        : label;
  }

  @override
  Widget build(BuildContext context) {
    final hasNotification = widget.notificationCount > 0;
    final notificationLabel = widget.notificationCount == 1
        ? '1 new sampling point'
        : '${widget.notificationCount} new sampling points';
    return Semantics(
      button: true,
      label: hasNotification
          ? 'Open ${widget.action.label}, $notificationLabel'
          : 'Open ${widget.action.label}',
      child: AnimatedScale(
        scale: _isPressed ? 0.96 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Material(
          color: app
              .themedColor(context, widget.action.color)
              .withValues(alpha: 0.10),
          elevation: _isPressed ? 0 : 2,
          shadowColor: app
              .themedColor(context, widget.action.color)
              .withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: _openAction,
            onTapDown: (_) {
              if (!_isOpening) _setPressed(true);
            },
            onTapUp: (_) {
              if (!_isOpening) _setPressed(false);
            },
            onTapCancel: () {
              if (!_isOpening) _setPressed(false);
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: app
                      .themedColor(context, widget.action.color)
                      .withValues(alpha: 0.52),
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: app.themedColor(
                              context,
                              widget.action.color,
                            ),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            widget.action.icon,
                            color: app.themedColor(context, app.appPaper),
                            size: 21,
                          ),
                        ),
                        if (hasNotification)
                          Positioned(
                            top: -2,
                            right: 0,
                            child: _NavigationNotificationBadge(
                              count: widget.notificationCount,
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(width: widget.action.singleLine ? 8 : 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildLabel(),
                        const SizedBox(height: 2),
                        Text(
                          'Tap to open',
                          style: TextStyle(
                            color: app
                                .themedColor(context, app.appBark)
                                .withValues(alpha: 0.62),
                            fontFamily: app.appFontSans,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: _isOpening
                        ? ThreeDotLoading(
                            key: const ValueKey('opening'),
                            color: app.themedColor(
                              context,
                              widget.action.color,
                            ),
                          )
                        : Icon(
                            Icons.arrow_forward_rounded,
                            key: const ValueKey('arrow'),
                            color: app.themedColor(
                              context,
                              widget.action.color,
                            ),
                            size: 19,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationNotificationBadge extends StatelessWidget {
  const _NavigationNotificationBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final label = count > 9 ? '9+' : '$count';
    return ExcludeSemantics(
      child: Container(
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: app.themedColor(context, app.appDanger),
          shape: BoxShape.circle,
          border: Border.all(
            color: app.themedColor(context, app.appPaper),
            width: 1.5,
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: app.themedColor(context, app.appPaper),
              fontFamily: app.appFontSans,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionData {
  const _ActionData(
    this.label,
    this.icon,
    this.color, {
    this.singleLine = false,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool singleLine;
}
