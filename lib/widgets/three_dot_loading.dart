import 'dart:math' as math;

import 'package:flutter/material.dart';

class ThreeDotLoading extends StatefulWidget {
  const ThreeDotLoading({
    super.key,
    this.color,
    this.dotSize = 5,
    this.travelDistance = 3,
    this.dotCount = 3,
  }) : assert(dotCount > 0);

  final Color? color;
  final double dotSize;
  final double travelDistance;
  final int dotCount;

  @override
  State<ThreeDotLoading> createState() => _ThreeDotLoadingState();
}

class _ThreeDotLoadingState extends State<ThreeDotLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (_, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(widget.dotCount, (index) {
        final phase = (_controller.value + index * 0.16) % 1;
        final lift =
            (math.max(0.0, math.sin(phase * math.pi * 2)) *
                    widget.travelDistance)
                .toDouble();
        return Padding(
          padding: EdgeInsets.only(right: index == widget.dotCount - 1 ? 0 : 3),
          child: Transform.translate(
            offset: Offset(0, -lift),
            child: Container(
              width: widget.dotSize,
              height: widget.dotSize,
              decoration: BoxDecoration(
                color: widget.color ?? Theme.of(context).colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
        );
      }),
    ),
  );
}
