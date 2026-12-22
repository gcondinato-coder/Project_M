import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../app_theme.dart' as app;

/// One queue for each root overlay, shared by screens and dialogs.
class AppNotifications {
  AppNotifications._();

  static final _queues = Expando<_NotificationQueue>();

  static NavigatorObserver createNavigatorObserver() =>
      _NotificationNavigatorObserver();

  static void show(
    BuildContext context, {
    required String message,
    Color backgroundColor = app.appLeaf,
    Duration duration = const Duration(seconds: 3),
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
    Object? owner,
    bool Function()? shouldShow,
  }) {
    assert((actionLabel == null) == (onAction == null));
    if (!context.mounted) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    final queue = _queues[overlay] ??= _NotificationQueue(overlay);
    queue.add(
      _AppNotification(
        message: message,
        backgroundColor: backgroundColor,
        duration: duration,
        icon: icon,
        actionLabel: actionLabel,
        onAction: onAction,
        actionContext: onAction == null ? null : context,
        owner: owner,
        shouldShow: shouldShow,
      ),
    );
  }

  static void clear(BuildContext context) {
    if (!context.mounted) return;
    _queues[Overlay.of(context, rootOverlay: true)]?.clear();
  }

  static void dismissOwner(BuildContext context, Object owner) {
    if (!context.mounted) return;
    _queues[Overlay.of(context, rootOverlay: true)]?.dismissOwner(owner);
  }
}

class _NotificationNavigatorObserver extends NavigatorObserver {
  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    final overlay = navigator?.overlay;
    if (overlay == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (overlay.mounted) AppNotifications._queues[overlay]?.bringToFront();
    });
  }
}

class _AppNotification {
  const _AppNotification({
    required this.message,
    required this.backgroundColor,
    required this.duration,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.actionContext,
    this.owner,
    this.shouldShow,
  });

  final String message;
  final Color backgroundColor;
  final Duration duration;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final BuildContext? actionContext;
  final Object? owner;
  final bool Function()? shouldShow;

  bool get canShow =>
      (actionContext?.mounted ?? true) && (shouldShow?.call() ?? true);

  bool duplicates(_AppNotification other) =>
      message == other.message && identical(owner, other.owner);
}

class _NotificationQueue {
  _NotificationQueue(this.overlay);

  final OverlayState overlay;
  final _pending = Queue<_AppNotification>();
  _AppNotification? _current;
  OverlayEntry? _entry;

  void add(_AppNotification notice) {
    bringToFront();
    if (!overlay.mounted ||
        (_current != null && notice.duplicates(_current!)) ||
        _pending.any(notice.duplicates)) {
      return;
    }
    _pending.add(notice);
    if (_current == null) _showNext();
  }

  void _showNext() {
    if (!overlay.mounted) {
      _pending.clear();
      return;
    }
    while (_pending.isNotEmpty) {
      final notice = _pending.removeFirst();
      if (!notice.canShow) continue;
      _current = notice;
      _entry = OverlayEntry(
        maintainState: true,
        builder: (_) => _NotificationBanner(
          key: const ValueKey('app-top-notification'),
          notice: notice,
          onDismiss: () => _finish(notice),
          onAction: () {
            if (!identical(_current, notice)) return;
            final canAct = notice.canShow;
            _finish(notice);
            if (canAct) notice.onAction?.call();
          },
          onDisposed: () {
            // Timers live in the banner and are cancelled when its overlay
            // goes away. Drop pending messages with that disposed overlay.
            if (!identical(_current, notice)) return;
            _pending.clear();
            _current = null;
            final entry = _entry;
            _entry = null;
            // Child disposal can happen while its overlay is still mounted
            // and the tree is locked. Release the entry after that frame.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              entry?.remove();
              entry?.dispose();
            });
          },
        ),
      );
      overlay.insert(_entry!);
      return;
    }
  }

  void bringToFront() {
    final entry = _entry;
    if (overlay.mounted && entry != null) {
      // Rearrange positions all unspecified entries relative to `below`.
      // Keep every route beneath the notification, preserving their order.
      overlay.rearrange([entry], below: entry);
    }
  }

  void _removeCurrent() {
    _current = null;
    final entry = _entry;
    _entry = null;
    entry?.remove();
    entry?.dispose();
  }

  void _finish(_AppNotification notice) {
    if (!identical(_current, notice)) return;
    // Remove the old entry before inserting its successor. There is never
    // an outgoing banner sharing a frame with the next notification.
    _removeCurrent();
    _showNext();
  }

  void clear() {
    _pending.clear();
    _removeCurrent();
  }

  void dismissOwner(Object owner) {
    _pending.removeWhere((notice) => identical(notice.owner, owner));
    if (_current != null && identical(_current!.owner, owner)) {
      _finish(_current!);
    }
  }
}

class _NotificationBanner extends StatefulWidget {
  const _NotificationBanner({
    super.key,
    required this.notice,
    required this.onDismiss,
    required this.onAction,
    required this.onDisposed,
  });

  final _AppNotification notice;
  final VoidCallback onDismiss;
  final VoidCallback onAction;
  final VoidCallback onDisposed;

  @override
  State<_NotificationBanner> createState() => _NotificationBannerState();
}

class _NotificationBannerState extends State<_NotificationBanner> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.notice.duration, widget.onDismiss);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = widget.notice;
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 12,
      left: 16,
      right: 16,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Material(
            color: Colors.transparent,
            child: Semantics(
              liveRegion: true,
              container: true,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                builder: (_, value, child) => Opacity(
                  opacity: value,
                  child: Transform.translate(
                    offset: Offset(0, -6 * (1 - value)),
                    child: child,
                  ),
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
                  decoration: BoxDecoration(
                    color: notice.backgroundColor.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: app.appPaper.withValues(alpha: 0.16),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: app.appBark.withValues(alpha: 0.16),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (notice.icon != null) ...[
                            Icon(notice.icon, color: app.appPaper, size: 20),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Text(
                              notice.message,
                              style: const TextStyle(
                                color: app.appPaper,
                                fontFamily: app.appFontSans,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'Dismiss notification',
                            onPressed: widget.onDismiss,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.close_rounded,
                              color: app.appPaper,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                      if (notice.actionLabel != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: widget.onAction,
                            style: TextButton.styleFrom(
                              foregroundColor: app.appPaper,
                            ),
                            child: Text(notice.actionLabel!),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
