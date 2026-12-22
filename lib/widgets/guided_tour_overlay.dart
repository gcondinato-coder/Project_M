import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart' as app;

/// A feature to explain or activate during the tour.
@immutable
class GuidedTourStep {
  const GuidedTourStep({
    required this.targetKey,
    required this.title,
    required this.description,
    required this.icon,
    this.tip,
    this.onTargetTap,
    this.actionLabel,
    this.allowTargetInteraction = false,
    this.actionEnabled = true,
  });

  final GlobalKey targetKey;
  final String title;
  final String description;
  final IconData icon;
  final String? tip;
  final VoidCallback? onTargetTap;
  final String? actionLabel;

  /// Let gestures reach the real target, including map taps and dragging.
  /// The parent advances the tour when the required action is complete.
  final bool allowTargetInteraction;

  /// Block the target until its real action is ready, such as a GPS fix.
  final bool actionEnabled;
}

/// Put this in a [Positioned.fill] above the screen being explained.
///
/// The tour blocks interaction outside its highlighted target. Action steps
/// can provide an accessible proxy or allow gestures through to the real
/// control. Targets may live in a scrollable.
class GuidedTourOverlay extends StatefulWidget {
  const GuidedTourOverlay({
    super.key,
    required this.steps,
    required this.onFinish,
    required this.onSkip,
    this.initialStepIndex = 0,
    this.onStepChanged,
    this.allowBack = true,
  }) : assert(steps.length > 0),
       assert(initialStepIndex >= 0 && initialStepIndex < steps.length);

  final List<GuidedTourStep> steps;
  final VoidCallback onFinish;
  final VoidCallback onSkip;
  final int initialStepIndex;
  final ValueChanged<int>? onStepChanged;
  final bool allowBack;

  @override
  State<GuidedTourOverlay> createState() => _GuidedTourOverlayState();
}

class _GuidedTourOverlayState extends State<GuidedTourOverlay>
    with WidgetsBindingObserver {
  final _surfaceKey = GlobalKey();
  final _focusScope = FocusScopeNode(debugLabel: 'Guided tour');
  final _targetScrollPositions = <ScrollPosition>{};
  int _stepIndex = 0;
  int _measurementGeneration = 0;
  bool _moving = true;
  bool _closed = false;
  bool _measurementQueued = false;
  bool _scrollMeasurementQueued = false;
  bool _followingTargetScroll = false;
  bool _actionInvoked = false;
  bool _targetHasFocus = false;
  Size? _viewportSize;
  Rect? _targetRect;
  Rect? _targetTapRect;

  @override
  void initState() {
    super.initState();
    _stepIndex = widget.initialStepIndex;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusScope.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant GuidedTourOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.steps.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _dismiss(finished: true);
      });
      return;
    }
    final index = math.min(_stepIndex, widget.steps.length - 1);
    if (index != _stepIndex) {
      _stepIndex = index;
      _actionInvoked = false;
    }
    // Parent updates, such as a GPS fix, can move the same target.
    _queueMeasurement();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _queueMeasurement();
  }

  @override
  void didChangeMetrics() => _queueMeasurement();

  @override
  void dispose() {
    _measurementGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    for (final position in _targetScrollPositions) {
      position.removeListener(_queueScrollMeasurement);
      position.isScrollingNotifier.removeListener(_queueScrollMeasurement);
    }
    _targetScrollPositions.clear();
    _focusScope.dispose();
    super.dispose();
  }

  void _queueMeasurement() {
    if (_measurementQueued || _closed) return;
    _measurementQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementQueued = false;
      if (mounted && !_closed) _revealTarget();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _listenToTargetScrolls(BuildContext? targetContext) {
    final positions = <ScrollPosition>{};
    if (targetContext != null && targetContext.mounted) {
      targetContext.visitAncestorElements((element) {
        if (element is StatefulElement && element.state is ScrollableState) {
          positions.add((element.state as ScrollableState).position);
        }
        return true;
      });
    }
    for (final position in _targetScrollPositions.difference(positions)) {
      position.removeListener(_queueScrollMeasurement);
      position.isScrollingNotifier.removeListener(_queueScrollMeasurement);
    }
    for (final position in positions.difference(_targetScrollPositions)) {
      position.addListener(_queueScrollMeasurement);
      position.isScrollingNotifier.addListener(_queueScrollMeasurement);
    }
    _targetScrollPositions
      ..clear()
      ..addAll(positions);
  }

  void _queueScrollMeasurement() {
    if (_scrollMeasurementQueued || _moving || _closed) return;
    _scrollMeasurementQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollMeasurementQueued = false;
      if (!mounted || _closed || _moving) return;
      // Follow a drag without scrolling the user's target back into place.
      // Measure after layout so the native interaction hole moves with it.
      setState(() {
        _followingTargetScroll = true;
        _updateTargetMeasurement();
      });
      if (_targetTapRect == null &&
          !_targetScrollPositions.any(
            (position) => position.isScrollingNotifier.value,
          )) {
        // An offscreen mandatory control must become reachable again once
        // every ancestor has stopped scrolling, including fling animations.
        _queueMeasurement();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _updateTargetMeasurement() {
    _targetTapRect = _measureTarget();
    _targetRect = _targetTapRect
        ?.inflate(7)
        .intersect(Offset.zero & (_viewportSize ?? Size.zero));
  }

  Future<void> _revealTarget() async {
    if (!mounted || _closed || widget.steps.isEmpty) return;
    final generation = ++_measurementGeneration;
    final targetContext = widget.steps[_stepIndex].targetKey.currentContext;
    _listenToTargetScrolls(targetContext);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!_moving) setState(() => _moving = true);

    if (targetContext != null && targetContext.mounted) {
      final target = targetContext.findRenderObject();
      if (target is RenderBox && target.attached && target.hasSize) {
        try {
          await Scrollable.ensureVisible(
            targetContext,
            alignment: 0.35,
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
          );
        } on FlutterError {
          // A target can disappear while its scroll animation is running.
          // The explanation remains available, centered without a spotlight.
        }
      }
    }
    if (!mounted || _closed || generation != _measurementGeneration) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _closed || generation != _measurementGeneration) return;

    setState(() {
      _updateTargetMeasurement();
      _followingTargetScroll = false;
      _moving = false;
    });
  }

  Rect? _measureTarget() {
    if (widget.steps.isEmpty) return null;
    final target = widget.steps[_stepIndex].targetKey.currentContext
        ?.findRenderObject();
    final surface = _surfaceKey.currentContext?.findRenderObject();
    if (target is! RenderBox ||
        surface is! RenderBox ||
        !target.attached ||
        !surface.attached ||
        !target.hasSize ||
        !surface.hasSize) {
      return null;
    }
    final topLeft = surface.globalToLocal(target.localToGlobal(Offset.zero));
    final bottomRight = surface.globalToLocal(
      target.localToGlobal(target.size.bottomRight(Offset.zero)),
    );
    if (!topLeft.dx.isFinite ||
        !topLeft.dy.isFinite ||
        !bottomRight.dx.isFinite ||
        !bottomRight.dy.isFinite) {
      return null;
    }
    final bounds = Offset.zero & surface.size;
    var targetRect = Rect.fromPoints(topLeft, bottomRight).intersect(bounds);
    for (final position in _targetScrollPositions) {
      final viewport = position.context.notificationContext?.findRenderObject();
      if (viewport is RenderBox && viewport.attached && viewport.hasSize) {
        final viewportTopLeft = surface.globalToLocal(
          viewport.localToGlobal(Offset.zero),
        );
        final viewportBottomRight = surface.globalToLocal(
          viewport.localToGlobal(viewport.size.bottomRight(Offset.zero)),
        );
        targetRect = targetRect.intersect(
          Rect.fromPoints(viewportTopLeft, viewportBottomRight),
        );
      }
    }
    if (!targetRect.overlaps(bounds) || targetRect.isEmpty) return null;
    return targetRect;
  }

  void _changeStep(int index) {
    if (_moving || _closed || index < 0 || index >= widget.steps.length) return;
    setState(() {
      _stepIndex = index;
      _targetRect = null;
      _targetTapRect = null;
      _moving = true;
      _actionInvoked = false;
      _targetHasFocus = false;
    });
    widget.onStepChanged?.call(index);
    _revealTarget();
  }

  void _activateTarget() {
    if (_moving || _closed || _actionInvoked) return;
    final step = widget.steps[_stepIndex];
    if (!step.actionEnabled || step.allowTargetInteraction) return;
    final callback = step.onTargetTap;
    if (callback == null) return;
    // Navigation may take a frame to hide the overlay. Keep repeated taps from
    // opening the same route twice; a newly entered step gets a fresh action.
    setState(() => _actionInvoked = true);
    callback();
  }

  void _dismiss({required bool finished}) {
    if (_closed) return;
    _closed = true;
    _measurementGeneration++;
    if (finished) {
      widget.onFinish();
    } else {
      widget.onSkip();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.steps.isEmpty) return SizedBox.expand();
    final media = MediaQuery.of(context);
    final currentStep = widget.steps[_stepIndex];
    _focusScope.traversalEdgeBehavior =
        currentStep.allowTargetInteraction && currentStep.actionEnabled
        ? TraversalEdgeBehavior.parentScope
        : TraversalEdgeBehavior.closedLoop;
    final duration = media.disableAnimations || _followingTargetScroll
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _dismiss(finished: false);
      },
      child: BlockSemantics(
        // A real control must keep its own accessible actions. The barrier
        // regions below have separate semantic boundaries so they do not hide
        // the target's semantics from the preceding screen.
        blocking:
            !widget.steps[_stepIndex].allowTargetInteraction ||
            !widget.steps[_stepIndex].actionEnabled ||
            _moving ||
            _targetTapRect == null,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _dismiss(finished: false),
          },
          child: FocusScope(
            node: _focusScope,
            autofocus: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                if (_viewportSize != size) {
                  _viewportSize = size;
                  _queueMeasurement();
                }
                final margin = size.width < 360 ? 12.0 : 20.0;
                final safe = Rect.fromLTRB(
                  media.viewPadding.left + margin,
                  media.viewPadding.top + 12,
                  math.max(
                    media.viewPadding.left + margin,
                    size.width - media.viewPadding.right - margin,
                  ),
                  math.max(
                    media.viewPadding.top + 12,
                    size.height -
                        math.max(
                          media.viewPadding.bottom,
                          media.viewInsets.bottom,
                        ) -
                        12,
                  ),
                );
                final step = widget.steps[_stepIndex];
                final hasAction =
                    step.onTargetTap != null || step.allowTargetInteraction;
                final placement = _TourPlacement(
                  safe,
                  _targetRect,
                  keepTargetVisible: hasAction,
                  allowCompactCard: step.allowTargetInteraction,
                );
                final targetActionAvailable =
                    _targetTapRect != null &&
                    placement.side != _CardSide.center;
                final actionEnabled =
                    step.actionEnabled && !_moving && !_actionInvoked;
                final interactionHole =
                    step.allowTargetInteraction &&
                        actionEnabled &&
                        targetActionAvailable
                    ? _targetTapRect
                    : null;

                return Stack(
                  key: _surfaceKey,
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(
                      child: _targetRect == null
                          ? CustomPaint(painter: _SpotlightPainter(null))
                          : TweenAnimationBuilder<Rect?>(
                              tween: RectTween(end: _targetRect),
                              duration: duration,
                              curve: Curves.easeOutCubic,
                              builder: (context, rect, child) =>
                                  CustomPaint(painter: _SpotlightPainter(rect)),
                            ),
                    ),
                    ..._interactionBarriers(size, interactionHole),
                    if (step.onTargetTap != null &&
                        !step.allowTargetInteraction &&
                        targetActionAvailable)
                      Positioned.fromRect(
                        rect: _targetTapRect!,
                        child: Semantics(
                          key: const ValueKey('guided-tour-target-action'),
                          button: true,
                          enabled: actionEnabled,
                          label: step.actionLabel ?? step.title,
                          onTap: actionEnabled ? _activateTarget : null,
                          child: FocusableActionDetector(
                            enabled: actionEnabled,
                            mouseCursor: actionEnabled
                                ? SystemMouseCursors.click
                                : SystemMouseCursors.basic,
                            shortcuts: const {
                              SingleActivator(LogicalKeyboardKey.enter):
                                  ActivateIntent(),
                              SingleActivator(LogicalKeyboardKey.space):
                                  ActivateIntent(),
                            },
                            actions: {
                              ActivateIntent: CallbackAction<ActivateIntent>(
                                onInvoke: (_) {
                                  _activateTarget();
                                  return null;
                                },
                              ),
                            },
                            onShowFocusHighlight: (focused) {
                              if (_targetHasFocus != focused) {
                                setState(() => _targetHasFocus = focused);
                              }
                            },
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              excludeFromSemantics: true,
                              onTap: actionEnabled ? _activateTarget : null,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  border: _targetHasFocus
                                      ? Border.all(
                                          color: app.themedColor(
                                            context,
                                            app.appWhite,
                                          ),
                                          width: 3,
                                        )
                                      : null,
                                ),
                                child: SizedBox.expand(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    CustomMultiChildLayout(
                      delegate: _TourLayoutDelegate(placement),
                      children: [
                        if (placement.side != _CardSide.center)
                          LayoutId(
                            id: _TourPart.pointer,
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _PointerPainter(
                                  placement.side,
                                  app.themedColor(context, app.appPaper),
                                ),
                              ),
                            ),
                          ),
                        LayoutId(
                          id: _TourPart.card,
                          child: Semantics(
                            scopesRoute: true,
                            namesRoute: true,
                            label: 'Guided tour',
                            explicitChildNodes: true,
                            child: _TourCard(
                              step: step,
                              index: _stepIndex,
                              count: widget.steps.length,
                              moving: _moving,
                              actionEnabled: actionEnabled,
                              targetActionAvailable: targetActionAvailable,
                              allowBack: widget.allowBack,
                              animationDuration: duration,
                              onSkip: () => _dismiss(finished: false),
                              onBack: () => _changeStep(_stepIndex - 1),
                              onTargetTap: _activateTarget,
                              onNext: () {
                                if (_stepIndex == widget.steps.length - 1) {
                                  _dismiss(finished: true);
                                } else {
                                  _changeStep(_stepIndex + 1);
                                }
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

List<Widget> _interactionBarriers(Size size, Rect? hole) {
  if (hole == null) {
    return const [
      ModalBarrier(
        dismissible: false,
        barrierSemanticsDismissible: false,
        color: Colors.transparent,
      ),
    ];
  }
  // Use the control's exact bounds, not the padded visual spotlight. Keeping
  // the middle empty preserves native tap coordinates and drag gestures.
  final regions = [
    Rect.fromLTRB(0, 0, size.width, hole.top),
    Rect.fromLTRB(0, hole.bottom, size.width, size.height),
    Rect.fromLTRB(0, hole.top, hole.left, hole.bottom),
    Rect.fromLTRB(hole.right, hole.top, size.width, hole.bottom),
  ];
  return [
    for (final region in regions)
      if (!region.isEmpty)
        Positioned.fromRect(
          rect: region,
          child: Semantics(
            container: true,
            child: const ModalBarrier(
              dismissible: false,
              barrierSemanticsDismissible: false,
              color: Colors.transparent,
            ),
          ),
        ),
  ];
}

class _TourCard extends StatelessWidget {
  const _TourCard({
    required this.step,
    required this.index,
    required this.count,
    required this.moving,
    required this.actionEnabled,
    required this.targetActionAvailable,
    required this.allowBack,
    required this.animationDuration,
    required this.onSkip,
    required this.onBack,
    required this.onNext,
    required this.onTargetTap,
  });

  final GuidedTourStep step;
  final int index;
  final int count;
  final bool moving;
  final bool actionEnabled;
  final bool targetActionAvailable;
  final bool allowBack;
  final Duration animationDuration;
  final VoidCallback onSkip;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final VoidCallback onTargetTap;

  @override
  Widget build(BuildContext context) {
    final lastStep = index == count - 1;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: app.themedColor(context, app.appPaper),
      elevation: 16,
      shadowColor: app
          .themedColor(context, app.appBark)
          .withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, cardConstraints) {
          final compact = cardConstraints.maxHeight < 360;
          final veryShort = cardConstraints.maxHeight < 280;
          final scrollWholeCard =
              step.allowTargetInteraction && cardConstraints.maxHeight < 240;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: veryShort ? 16 : 20,
              vertical: veryShort
                  ? 8
                  : compact
                  ? 12
                  : 20,
            ),
            child: _TourCardScroll(
              scrollWholeCard: scrollWholeCard,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            'Step ${index + 1} of $count',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelLarge?.copyWith(
                              color: app.themedColor(context, app.appLeaf),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: 8),
                      Flexible(
                        child: TextButton(
                          onPressed: onSkip,
                          style: TextButton.styleFrom(
                            foregroundColor: app.themedColor(
                              context,
                              app.appMutedOlive,
                            ),
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          child: Text(
                            'Skip tour',
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 2),
                  ExcludeSemantics(
                    child: Row(
                      children: List.generate(
                        count,
                        (segment) => Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: segment == count - 1 ? 0 : 5,
                            ),
                            child: AnimatedContainer(
                              duration: animationDuration,
                              height: 4,
                              decoration: BoxDecoration(
                                color: segment <= index
                                    ? app.themedColor(context, app.appLeaf)
                                    : app.themedColor(context, app.appBorder),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: veryShort
                        ? 8
                        : compact
                        ? 12
                        : 22,
                  ),
                  _TourCardBody(
                    scrollWholeCard: scrollWholeCard,
                    child: SingleChildScrollView(
                      key: ValueKey(index),
                      primary: false,
                      physics: scrollWholeCard
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ExcludeSemantics(
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: app
                                        .themedColor(context, app.appSage)
                                        .withValues(alpha: 0.35),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    step.icon,
                                    color: app.themedColor(
                                      context,
                                      app.appLeaf,
                                    ),
                                    size: 24,
                                  ),
                                ),
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    step.title,
                                    style: textTheme.titleLarge?.copyWith(
                                      fontSize: 21,
                                      height: 1.35,
                                      color: app.themedColor(
                                        context,
                                        app.appBark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 14),
                          Text(
                            step.description,
                            style: textTheme.bodyMedium?.copyWith(
                              color: app.themedColor(context, app.appBark),
                              fontSize: 14,
                              height: 1.65,
                            ),
                          ),
                          if (step.tip case final tip?) ...[
                            SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: app.themedColor(context, app.appWhite),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: app.themedColor(
                                    context,
                                    app.appBorder,
                                  ),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ExcludeSemantics(
                                    child: Icon(
                                      Icons.lightbulb_outline_rounded,
                                      color: app.themedColor(
                                        context,
                                        app.appLeaf,
                                      ),
                                      size: 18,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      tip,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: app.themedColor(
                                          context,
                                          app.appMutedOlive,
                                        ),
                                        fontSize: 12,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (step.onTargetTap != null ||
                              step.allowTargetInteraction) ...[
                            SizedBox(height: 16),
                            Text(
                              step.actionLabel ??
                                  'Tap the highlighted control to continue.',
                              style: textTheme.bodyMedium?.copyWith(
                                color: app.themedColor(context, app.appLeaf),
                                fontWeight: FontWeight.w700,
                                height: 1.5,
                              ),
                            ),
                            if (!targetActionAvailable) ...[
                              SizedBox(height: 8),
                              Text(
                                step.allowTargetInteraction
                                    ? 'The highlighted control is not ready yet. '
                                          'Wait for it to appear, or skip the tour.'
                                    : 'The highlighted control is unavailable. '
                                          'Use the button below to continue.',
                                style: textTheme.bodySmall?.copyWith(
                                  color: app.themedColor(
                                    context,
                                    app.appMutedOlive,
                                  ),
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    height: veryShort
                        ? 8
                        : compact
                        ? 12
                        : 20,
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final stackButtons =
                          constraints.maxWidth < 280 ||
                          (lastStep && constraints.maxWidth < 350) ||
                          MediaQuery.textScalerOf(context).scale(14) > 21;
                      final next = FilledButton.icon(
                        onPressed: moving ? null : onNext,
                        style: FilledButton.styleFrom(
                          backgroundColor: app.themedColor(
                            context,
                            app.appLeaf,
                          ),
                          foregroundColor: app.themedColor(
                            context,
                            app.appWhite,
                          ),
                          minimumSize: const Size(0, 48),
                          padding: EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: veryShort ? 8 : 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: Icon(
                          lastStep
                              ? Icons.check_rounded
                              : Icons.arrow_forward_rounded,
                          size: 18,
                        ),
                        iconAlignment: IconAlignment.end,
                        label: Text(lastStep ? 'Get started' : 'Next'),
                      );
                      final back = TextButton.icon(
                        onPressed: index == 0 || moving ? null : onBack,
                        style: TextButton.styleFrom(
                          foregroundColor: app.themedColor(
                            context,
                            app.appLeaf,
                          ),
                          minimumSize: const Size(0, 48),
                        ),
                        icon: Icon(Icons.arrow_back_rounded, size: 18),
                        label: Text('Back'),
                      );
                      if (step.onTargetTap != null ||
                          step.allowTargetInteraction) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!targetActionAvailable &&
                                !step.allowTargetInteraction)
                              FilledButton.icon(
                                onPressed: actionEnabled ? onTargetTap : null,
                                style: FilledButton.styleFrom(
                                  backgroundColor: app.themedColor(
                                    context,
                                    app.appLeaf,
                                  ),
                                  foregroundColor: app.themedColor(
                                    context,
                                    app.appWhite,
                                  ),
                                  minimumSize: const Size(0, 48),
                                ),
                                icon: Icon(Icons.arrow_forward_rounded),
                                label: Text('Continue this step'),
                              ),
                            if (index > 0 && allowBack)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: back,
                              ),
                          ],
                        );
                      }
                      if (stackButtons) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [next, if (index > 0 && allowBack) back],
                        );
                      }
                      return Row(
                        children: [
                          if (index > 0 && allowBack) back,
                          const Spacer(),
                          next,
                        ],
                      );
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
}

/// A short action tooltip scrolls as a whole rather than covering its target.
class _TourCardScroll extends StatelessWidget {
  const _TourCardScroll({required this.scrollWholeCard, required this.child});

  final bool scrollWholeCard;
  final Widget child;

  @override
  Widget build(BuildContext context) => scrollWholeCard
      ? SingleChildScrollView(primary: false, child: child)
      : child;
}

class _TourCardBody extends StatelessWidget {
  const _TourCardBody({required this.scrollWholeCard, required this.child});

  final bool scrollWholeCard;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      scrollWholeCard ? child : Flexible(fit: FlexFit.loose, child: child);
}

enum _TourPart { card, pointer }

enum _CardSide { below, above, right, left, center }

class _TourPlacement {
  _TourPlacement(
    this.safe,
    this.target, {
    bool keepTargetVisible = false,
    bool allowCompactCard = false,
  }) {
    final rect = target;
    if (rect == null) {
      side = _CardSide.center;
      return;
    }
    final below = safe.bottom - rect.bottom - 14;
    final above = rect.top - safe.top - 14;
    final minimumHeight = math.min(260.0, safe.height * 0.65);
    if (below >= minimumHeight || above >= minimumHeight) {
      side = below >= above ? _CardSide.below : _CardSide.above;
    } else if (safe.right - rect.right - 14 >= 300) {
      side = _CardSide.right;
    } else if (rect.left - safe.left - 14 >= 300) {
      side = _CardSide.left;
    } else if (keepTargetVisible &&
        math.max(below, above) >= (allowCompactCard ? 100 : 160)) {
      // An action target needs to remain reachable beside the scrollable card.
      side = below >= above ? _CardSide.below : _CardSide.above;
    } else {
      // On a short viewport the entire card remains reachable by scrolling.
      side = _CardSide.center;
    }
  }

  final Rect safe;
  final Rect? target;
  late final _CardSide side;
}

class _TourLayoutDelegate extends MultiChildLayoutDelegate {
  _TourLayoutDelegate(this.placement);

  final _TourPlacement placement;

  @override
  void performLayout(Size size) {
    final safe = placement.safe;
    final target = placement.target;
    final side = placement.side;
    var available = safe;
    if (target != null) {
      switch (side) {
        case _CardSide.below:
          available = Rect.fromLTRB(
            safe.left,
            target.bottom + 14,
            safe.right,
            safe.bottom,
          );
        case _CardSide.above:
          available = Rect.fromLTRB(
            safe.left,
            safe.top,
            safe.right,
            target.top - 14,
          );
        case _CardSide.right:
          available = Rect.fromLTRB(
            target.right + 14,
            safe.top,
            safe.right,
            safe.bottom,
          );
        case _CardSide.left:
          available = Rect.fromLTRB(
            safe.left,
            safe.top,
            target.left - 14,
            safe.bottom,
          );
        case _CardSide.center:
          break;
      }
    }
    final cardSize = layoutChild(
      _TourPart.card,
      BoxConstraints(
        minWidth: math.min(410, math.max(0, available.width)),
        maxWidth: math.min(410, math.max(0, available.width)),
        maxHeight: math.max(0, available.height),
      ),
    );
    final anchor = target?.center ?? available.center;
    var left = (anchor.dx - cardSize.width / 2)
        .clamp(
          available.left,
          math.max(available.left, available.right - cardSize.width),
        )
        .toDouble();
    var top = (anchor.dy - cardSize.height / 2)
        .clamp(
          available.top,
          math.max(available.top, available.bottom - cardSize.height),
        )
        .toDouble();
    switch (side) {
      case _CardSide.below:
        top = available.top;
      case _CardSide.above:
        top = available.bottom - cardSize.height;
      case _CardSide.right:
        left = available.left;
      case _CardSide.left:
        left = available.right - cardSize.width;
      case _CardSide.center:
        break;
    }
    positionChild(_TourPart.card, Offset(left, top));
    if (!hasChild(_TourPart.pointer)) return;

    final vertical = side == _CardSide.below || side == _CardSide.above;
    final pointerSize = vertical ? const Size(20, 10) : const Size(10, 20);
    layoutChild(_TourPart.pointer, BoxConstraints.tight(pointerSize));
    final pointerLeft = vertical
        ? (anchor.dx - 10).clamp(left + 20, left + cardSize.width - 40)
        : side == _CardSide.right
        ? left - 10
        : left + cardSize.width;
    final pointerTop = vertical
        ? side == _CardSide.below
              ? top - 10
              : top + cardSize.height
        : (anchor.dy - 10).clamp(top + 20, top + cardSize.height - 40);
    positionChild(
      _TourPart.pointer,
      Offset(pointerLeft.toDouble(), pointerTop.toDouble()),
    );
  }

  @override
  bool shouldRelayout(covariant _TourLayoutDelegate oldDelegate) =>
      oldDelegate.placement.safe != placement.safe ||
      oldDelegate.placement.target != placement.target ||
      oldDelegate.placement.side != placement.side;
}

class _SpotlightPainter extends CustomPainter {
  _SpotlightPainter(this.target);

  final Rect? target;

  @override
  void paint(Canvas canvas, Size size) {
    final scrim = Path()..addRect(Offset.zero & size);
    final rect = target;
    if (rect != null) {
      scrim
        ..fillType = PathFillType.evenOdd
        ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(16)));
    }
    canvas.drawPath(
      scrim,
      Paint()..color = app.appBark.withValues(alpha: 0.76),
    );
    if (rect != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(16)),
        Paint()
          ..color = app.appSage
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) =>
      oldDelegate.target != target;
}

class _PointerPainter extends CustomPainter {
  _PointerPainter(this.side, this.color);

  final _CardSide side;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    switch (side) {
      case _CardSide.below:
        path
          ..moveTo(0, size.height)
          ..lineTo(size.width / 2, 0)
          ..lineTo(size.width, size.height);
      case _CardSide.above:
        path
          ..moveTo(0, 0)
          ..lineTo(size.width / 2, size.height)
          ..lineTo(size.width, 0);
      case _CardSide.right:
        path
          ..moveTo(size.width, 0)
          ..lineTo(0, size.height / 2)
          ..lineTo(size.width, size.height);
      case _CardSide.left:
        path
          ..moveTo(0, 0)
          ..lineTo(size.width, size.height / 2)
          ..lineTo(0, size.height);
      case _CardSide.center:
        return;
    }
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PointerPainter oldDelegate) =>
      oldDelegate.side != side || oldDelegate.color != color;
}
