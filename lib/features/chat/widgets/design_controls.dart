import 'package:flutter/material.dart';

import '../../../core/chat_palette.dart';
import '../../../core/theme.dart';

/// Toggle pill used above the composer (深度思考 / 联网 · 自动).
///
/// Design §03: 30 high, fully rounded, 1px neutral border when off and a
/// tinted fill + brand text + 26% brand border when on. The painted height is
/// intentionally small; tap area is padded to [AppMetrics.minTouchTarget].
class TogglePill extends StatelessWidget {
  const TogglePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.enabled = true,
    this.iconOnly = false,
    this.semanticsLabel,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool enabled;
  final bool iconOnly;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics =
        Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;
    final palette = Theme.of(context).extension<ChatPalette>();
    final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
    final border = selected
        ? scheme.primary.withValues(alpha: 0.26)
        : scheme.outlineVariant;

    // The padded row owns the gesture; the pill only paints. This keeps the
    // 44px target tappable while the visible pill stays 30px tall.
    return Semantics(
      button: true,
      toggled: selected,
      label: semanticsLabel ?? label,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: SizedBox(
          height: metrics.minTouchTarget,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              height: metrics.pillHeight,
              constraints: BoxConstraints(minWidth: metrics.minTouchTarget),
              padding: EdgeInsets.symmetric(
                horizontal: MediaQuery.sizeOf(context).width < 600 ? 7 : 10,
              ),
              decoration: BoxDecoration(
                color: selected
                    ? (palette?.brandSoft ??
                          scheme.primaryContainer.withValues(alpha: 0.75))
                    : null,
                borderRadius: BorderRadius.circular(metrics.radiusChip),
                border: Border.all(
                  color: enabled ? border : border.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: 14,
                      color: enabled ? fg : fg.withValues(alpha: 0.45),
                    ),
                    if (!iconOnly) const SizedBox(width: 5),
                  ],
                  if (!iconOnly)
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: enabled ? fg : fg.withValues(alpha: 0.45),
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

/// Three-segment reasoning-effort control.
///
/// Design §05: replaces the old 108px slider. Tap-to-select, one segment
/// always active, no dragging.
class EffortSegments<T extends Object> extends StatelessWidget {
  const EffortSegments({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.caption,
    this.compact = false,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T>? onChanged;

  /// Optional prefix shown in the track (「强度」); hidden when compact.
  final String? caption;

  /// Phone layout: only the active segment is painted; tapping expands.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics =
        Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;

    if (compact) {
      return PopupMenuButton<T>(
        tooltip: caption ?? '思考强度',
        enabled: onChanged != null,
        initialValue: selected,
        onSelected: onChanged,
        itemBuilder: (_) => [
          for (final value in values)
            PopupMenuItem<T>(
              value: value,
              child: Row(
                children: [
                  Expanded(child: Text(labelOf(value))),
                  if (value == selected)
                    Icon(Icons.check_rounded, color: scheme.primary, size: 18),
                ],
              ),
            ),
        ],
        child: SizedBox(
          height: metrics.minTouchTarget,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(metrics.radiusChip),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      labelOf(selected),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const Icon(Icons.expand_more_rounded, size: 16),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return _PaddedTapTarget(
      minSize: metrics.minTouchTarget,
      child: Container(
        height: metrics.pillHeight,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(metrics.radiusChip),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (caption != null)
              Padding(
                padding: const EdgeInsets.only(left: 5, right: 5),
                child: Text(
                  caption!,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.4,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              ),
            for (final value in values)
              _Segment(
                label: labelOf(value),
                active: value == selected,
                height: metrics.effortSegmentHeight,
                onTap: onChanged == null ? null : () => onChanged!(value),
              ),
          ],
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.active,
    required this.height,
    required this.onTap,
  });

  final String label;
  final bool active;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics =
        Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;
    return Semantics(
      button: true,
      selected: active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: active ? scheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(metrics.radiusChip),
            boxShadow: active
                ? const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Circular icon button with an oversized hit area.
///
/// Design §13: painted diameter stays at [AppMetrics.roundButtonSize] (32),
/// while the whole 44px square remains tappable.
class RoundIconButton extends StatelessWidget {
  const RoundIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.filled = false,
    this.danger = false,
    this.active = false,
    this.busy = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;

  /// Brand-filled (send). Otherwise the neutral tonal circle.
  final bool filled;

  /// Error-container styling (stop button).
  final bool danger;

  /// Highlighted (listening).
  final bool active;

  /// Shows a spinner in place of the icon.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics =
        Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;

    final Color bg;
    final Color fg;
    if (filled) {
      bg = scheme.primary;
      fg = scheme.onPrimary;
    } else if (danger) {
      bg = scheme.errorContainer;
      fg = scheme.onErrorContainer;
    } else if (active) {
      bg = scheme.errorContainer;
      fg = scheme.onErrorContainer;
    } else {
      bg = scheme.surfaceContainerHighest;
      fg = scheme.onSurfaceVariant;
    }

    final enabled = onPressed != null;
    // The padded square owns the gesture, so the full 44px box is tappable
    // even though only the 32px circle is painted. `Center` would shrink the
    // child back to 32 and put the ink outside the hit area — which is what
    // made earlier versions drop taps aimed near the edge.
    return Tooltip(
      message: tooltip ?? '',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox.square(
          dimension: metrics.minTouchTarget,
          child: Center(
            child: Material(
              color: enabled ? bg : bg.withValues(alpha: 0.55),
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: SizedBox.square(
                dimension: metrics.roundButtonSize,
                child: Center(
                  child: busy
                      ? SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: fg,
                          ),
                        )
                      : Icon(
                          icon,
                          size: 16,
                          color: enabled ? fg : fg.withValues(alpha: 0.5),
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

/// Small outlined text button (取消 / 重试 / 编辑).
class MiniTextButton extends StatelessWidget {
  const MiniTextButton({
    super.key,
    required this.label,
    this.onPressed,
    this.primary = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics =
        Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;
    final fg = primary ? scheme.onPrimary : scheme.onSurface;

    return _PaddedTapTarget(
      minSize: metrics.minTouchTarget,
      child: Material(
        color: primary ? scheme.primary : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: BorderSide(
            color: primary ? Colors.transparent : scheme.outlineVariant,
          ),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(7),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 12, color: fg),
                  const SizedBox(width: 3),
                ],
                Text(
                  label,
                  style: TextStyle(fontSize: 10.5, height: 1.5, color: fg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Wraps a painted control so its hit area is at least [minSize] square
/// without changing its visual size. See design §13 按钮.
class _PaddedTapTarget extends StatelessWidget {
  const _PaddedTapTarget({required this.child, required this.minSize});

  final Widget child;
  final double minSize;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: minSize,
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );
  }
}
