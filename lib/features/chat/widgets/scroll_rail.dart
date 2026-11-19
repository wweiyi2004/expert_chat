import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/chat_palette.dart';
import '../../../core/theme.dart';

/// A scroll affordance drawn as a 1px rail with a small pill thumb, matching
/// the thinking timeline's vocabulary instead of the platform scrollbar.
///
/// Design §13「滚动条 · 改成时间线轨」:
///  - rail 1px, both ends faded, brand-coloured neutral line;
///  - thumb 5px pill at `max(18, railHeight × viewport/content)`;
///  - hidden when the content fits, faint while idle, solid while scrolling;
///  - percentage label floats beside the thumb and fades after 1.1s.
///
/// Wrap any scroll view: put this as a sibling inside a [Stack] that shares the
/// scroll view's bounds, and pass the same [ScrollController].
class ScrollRail extends StatefulWidget {
  const ScrollRail({
    super.key,
    required this.controller,
    this.onDark = false,
  });

  final ScrollController controller;

  /// Slightly brighter thumb for dark surfaces.
  final bool onDark;

  @override
  State<ScrollRail> createState() => _ScrollRailState();
}

class _ScrollRailState extends State<ScrollRail> {
  bool _scrolling = false;
  bool _scrollable = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    // Measure once the layout settles.
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didUpdateWidget(ScrollRail old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _sync() {
    if (!mounted || !widget.controller.hasClients) return;
    final p = widget.controller.position;
    final scrollable = p.maxScrollExtent > 4;
    if (scrollable != _scrollable) {
      setState(() => _scrollable = scrollable);
    }
  }

  void _onScroll() {
    _sync();
    if (!_scrolling) setState(() => _scrolling = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _scrolling = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;
    final palette = Theme.of(context).extension<ChatPalette>();

    if (!_scrollable) return const SizedBox.shrink();

    final opacity = _scrolling ? 1.0 : 0.45;
    final thumbColor = _scrolling
        ? (palette?.railThumbActive ?? scheme.primary)
        : (palette?.railThumb ?? scheme.primary.withValues(alpha: 0.55));

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: opacity,
        duration: const Duration(milliseconds: 300),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final railH = constraints.maxHeight;
            final pos = widget.controller.hasClients
                ? widget.controller.position
                : null;
            final ratio = pos == null || pos.maxScrollExtent <= 0
                ? 0.0
                : (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
            final visible = pos == null || pos.maxScrollExtent <= 0
                ? 1.0
                : (pos.viewportDimension / (pos.viewportDimension + pos.maxScrollExtent))
                      .clamp(0.0, 1.0);
            final thumbH = math.max(18.0, railH * visible);
            final thumbTop = (railH - thumbH) * ratio;

            return Stack(
              clipBehavior: Clip.none,
              children: [
                // rail
                Positioned(
                  left: (metrics.railThumbWidth - metrics.railWidth) / 2,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: metrics.railWidth,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          (palette?.railLine ?? scheme.outlineVariant)
                              .withValues(alpha: 0),
                          palette?.railLine ?? scheme.outlineVariant,
                          palette?.railLine ?? scheme.outlineVariant,
                          (palette?.railLine ?? scheme.outlineVariant)
                              .withValues(alpha: 0),
                        ],
                        stops: const [0, 0.12, 0.88, 1],
                      ),
                    ),
                  ),
                ),
                // thumb
                Positioned(
                  left: 0,
                  top: thumbTop,
                  width: metrics.railThumbWidth,
                  height: thumbH,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: thumbColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
