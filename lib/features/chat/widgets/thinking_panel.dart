import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/models.dart';
import '../../../core/chat_palette.dart';

export 'source_panel.dart' show showSourceSheet, showSourcesForWidth;
import '../../../domain/chat/thinking_timeline.dart';

/// Collapsible thinking chain. Prose and tool steps share one timeline.
/// A finished search opens the result list instead of scattering source chips.
class ThinkingPanel extends StatefulWidget {
  const ThinkingPanel({
    super.key,
    required this.reasoning,
    required this.isStreaming,
    this.thinkingMillis = 0,
    this.activities = const [],
    this.onExpandedChanged,
    this.onAnswerFromResults,
    this.onOpenSources,
    this.onRetryStep,
    this.onStop,
  });

  final String reasoning;
  final bool isStreaming;
  final int thinkingMillis;
  final List<SearchActivity> activities;
  final ValueChanged<bool>? onExpandedChanged;
  final VoidCallback? onAnswerFromResults;

  /// Opens the source list in the host's panel (desktop drawer / phone sheet).
  /// Falls back to the modal sheet when null.
  final void Function(List<SearchActivityItem> items)? onOpenSources;
  final ValueChanged<SearchActivity>? onRetryStep;
  final VoidCallback? onStop;

  @override
  State<ThinkingPanel> createState() => _ThinkingPanelState();
}

class _ThinkingPanelState extends State<ThinkingPanel>
    with SingleTickerProviderStateMixin {
  bool _expanded = true;
  bool _userToggled = false;
  late final AnimationController _pulse;

  bool get _toolRunning =>
      widget.isStreaming &&
      widget.activities.any((a) => a.status == SearchActivityStatus.running);

  @override
  void initState() {
    super.initState();
    _expanded = widget.isStreaming || widget.activities.isNotEmpty;
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isStreaming) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(ThinkingPanel old) {
    super.didUpdateWidget(old);
    if (old.isStreaming && !widget.isStreaming) {
      _pulse.stop();
      // Keep tool traces visible; collapse only a bare reasoning dump.
      if (!_userToggled && widget.activities.isEmpty) {
        setState(() => _expanded = false);
        widget.onExpandedChanged?.call(false);
      }
    } else if (!old.isStreaming && widget.isStreaming) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  String get _label {
    if (widget.isStreaming) {
      if (_toolRunning) {
        final running = widget.activities.lastWhere(
          (a) => a.status == SearchActivityStatus.running,
          orElse: () => widget.activities.last,
        );
        return running.kind.runningLabel(running.query);
      }
      return widget.activities.isNotEmpty ? '正在整理答复…' : '正在思考…';
    }
    // A thought keeps the demo's quiet duration title. "处理完成" is only for
    // a tool trace that never produced reasoning.
    if (widget.reasoning.trim().isNotEmpty || widget.thinkingMillis > 0) {
      return _thoughtLabel;
    }
    if (widget.activities.isNotEmpty) {
      final done = widget.activities
          .where((a) => a.status == SearchActivityStatus.done)
          .length;
      final incomplete = widget.activities.length - done;
      return incomplete > 0
          ? '处理记录 · $done 步完成 · $incomplete 步未完成'
          : '处理完成 · $done 个步骤';
    }
    return _thoughtLabel;
  }

  String get _thoughtLabel {
    final secs = (widget.thinkingMillis / 1000).round();
    if (secs <= 0) return '已思考';
    // Design §04: 「已思考 · 用时 12 秒」 — a middot, not parenthetical.
    return '已思考 · 用时 $secs 秒';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final segments = buildThinkingTimeline(
      reasoning: widget.reasoning,
      activities: widget.activities,
    );

    // Design §08「字号」: body text follows `TextScalePref`, but the thinking
    // chain does not — it stays at 13 so the timeline does not fold into
    // multiple lines at large text sizes. Scoping the override here (rather
    // than hard-coding sizes) keeps it in one place and still lets anything
    // opened from inside — the 步骤结果 dialog, the source sheet — scale
    // normally, because those mount under the root navigator.
    return MediaQuery.withNoTextScaling(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              key: const ValueKey('thinking-panel-toggle'),
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() {
                  _expanded = !_expanded;
                  _userToggled = true;
                });
                widget.onExpandedChanged?.call(_expanded);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    widget.isStreaming
                        ? FadeTransition(
                            opacity: Tween(
                              begin: 0.35,
                              end: 1.0,
                            ).animate(_pulse),
                            child: Icon(
                              Icons.psychology_alt_outlined,
                              size: 16,
                              color: scheme.primary,
                            ),
                          )
                        : Icon(
                            Icons.psychology_alt_outlined,
                            size: 16,
                            color: scheme.primary,
                          ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: widget.isStreaming
                          ? AnimatedBuilder(
                              animation: _pulse,
                              builder: (context, child) => ShaderMask(
                                blendMode: BlendMode.srcIn,
                                shaderCallback: (bounds) {
                                  final travel = _pulse.value;
                                  return LinearGradient(
                                    begin: Alignment(-1.2 + travel * 2.4, 0),
                                    end: Alignment(-0.2 + travel * 2.4, 0),
                                    colors: [
                                      scheme.onSurfaceVariant.withValues(
                                        alpha: 0.45,
                                      ),
                                      scheme.onSurface,
                                      scheme.onSurfaceVariant.withValues(
                                        alpha: 0.45,
                                      ),
                                    ],
                                  ).createShader(bounds);
                                },
                                child: child,
                              ),
                              child: Text(
                                _label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                // §04 `.think-head` is 13px, same as the body of
                                // the timeline it labels.
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            )
                          : Text(
                              _label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                    ),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_right,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              firstChild:
                  !_expanded &&
                      widget.isStreaming &&
                      widget.reasoning.isNotEmpty
                  ? _CollapsedReasoningPreview(text: widget.reasoning)
                  : const SizedBox(width: double.infinity, height: 0),
              secondChild: Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var index = 0; index < segments.length; index++)
                      if (segments[index].isReasoning)
                        _TimelineRow(
                          last: index == segments.length - 1,
                          active:
                              widget.isStreaming &&
                              index == segments.length - 1,
                          child: _ReasoningQuote(text: segments[index].text!),
                        )
                      else
                        _ToolTimelineRow(
                          last: index == segments.length - 1,
                          activity: segments[index].activity!,
                          showSpinner:
                              widget.isStreaming &&
                              segments[index].activity!.status ==
                                  SearchActivityStatus.running,
                          onRetry:
                              widget.onRetryStep == null ||
                                  widget.activities.any(
                                    (a) =>
                                        a.retryOfId ==
                                            segments[index].activity!.id &&
                                        a.status == SearchActivityStatus.done,
                                  )
                              ? null
                              : () => widget.onRetryStep!(
                                  segments[index].activity!,
                                ),
                        ),
                    if (widget.onAnswerFromResults != null ||
                        widget.onStop != null)
                      Wrap(
                        spacing: 8,
                        children: [
                          if (widget.onAnswerFromResults != null)
                            TextButton.icon(
                              onPressed: widget.onAnswerFromResults,
                              icon: const Icon(Icons.done, size: 16),
                              label: const Text('用已有资料回答'),
                            ),
                          if (widget.onStop != null)
                            TextButton.icon(
                              onPressed: widget.onStop,
                              icon: const Icon(
                                Icons.stop_circle_outlined,
                                size: 16,
                              ),
                              label: const Text('停止任务'),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              crossFadeState: _expanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 180),
            ),
          ],
        ),
      ),
    );
  }
}

/// A short live viewport keeps the latest thought visible after folding the
/// full timeline. Its scroll is local to the panel, so it never moves the chat.
class _CollapsedReasoningPreview extends StatefulWidget {
  const _CollapsedReasoningPreview({required this.text});

  final String text;

  @override
  State<_CollapsedReasoningPreview> createState() =>
      _CollapsedReasoningPreviewState();
}

class _CollapsedReasoningPreviewState
    extends State<_CollapsedReasoningPreview> {
  final _scroll = ScrollController();
  bool _followScheduled = false;
  bool _followTail = true;

  @override
  void initState() {
    super.initState();
    _scheduleFollow(initial: true);
  }

  @override
  void didUpdateWidget(_CollapsedReasoningPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) _scheduleFollow();
  }

  void _scheduleFollow({bool initial = false}) {
    if (_followScheduled || !_followTail) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (!mounted || !_scroll.hasClients || !_followTail) return;
      final end = _scroll.position.maxScrollExtent;
      if (initial || MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(
          end,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var start = widget.text.length > 1000 ? widget.text.length - 1000 : 0;
    if (start > 0 &&
        widget.text.codeUnitAt(start) >= 0xDC00 &&
        widget.text.codeUnitAt(start) <= 0xDFFF) {
      start--;
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('thinking-collapsed-preview'),
      padding: const EdgeInsets.only(top: 4, bottom: 4, left: 12),
      child: SizedBox(
        // The panel is wrapped in `withNoTextScaling`, so the two-line height
        // is a constant 13 * 1.75 * 2 — no text-scale factor to apply.
        height: 13 * 1.75 * 2,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black, Colors.black],
            stops: [0, 0.18, 1],
          ).createShader(bounds),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is UserScrollNotification) {
                _followTail = notification.metrics.extentAfter <= 4;
              }
              return false;
            },
            child: SingleChildScrollView(
              key: const ValueKey('thinking-collapsed-scroll'),
              controller: _scroll,
              child: Text(
                widget.text.substring(start),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.75,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReasoningQuote extends StatefulWidget {
  const _ReasoningQuote({required this.text});

  final String text;

  @override
  State<_ReasoningQuote> createState() => _ReasoningQuoteState();
}

class _ReasoningQuoteState extends State<_ReasoningQuote> {
  bool _showAll = false;
  static const _previewChars = 1000;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clipped = !_showAll && widget.text.length > _previewChars;
    var start = clipped ? widget.text.length - _previewChars : 0;
    if (start > 0 &&
        widget.text.codeUnitAt(start) >= 0xDC00 &&
        widget.text.codeUnitAt(start) <= 0xDFFF) {
      start--;
    }
    final text = widget.text.substring(start);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.text.length > _previewChars)
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setState(() => _showAll = !_showAll),
              child: Text(
                _showAll ? '收起完整思考' : '展开完整思考（${widget.text.length} 字）',
              ),
            ),
          SelectableText(
            text,
            // §04「层级」: reasoning prose is 13 / 1.75, secondary ink.
            style: TextStyle(
              fontSize: 13,
              height: 1.75,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolStepNode extends StatefulWidget {
  const _ToolStepNode({
    required this.activity,
    required this.showSpinner,
    this.onRetry,
  });

  final SearchActivity activity;
  final bool showSpinner;
  final VoidCallback? onRetry;

  @override
  State<_ToolStepNode> createState() => _ToolStepNodeState();
}

class _ToolStepNodeState extends State<_ToolStepNode> {
  bool _showAll = false;

  static const _previewCount = 4;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activity = widget.activity;
    final failed = activity.status == SearchActivityStatus.failed;
    final color = failed ? scheme.error : scheme.onSurfaceVariant;
    final items = activity.items;
    final visible = _showAll || items.length <= _previewCount
        ? items
        : items.take(_previewCount).toList();

    final searchReady =
        activity.kind == SearchActivityKind.search &&
        activity.status == SearchActivityStatus.done &&
        items.isNotEmpty;
    final showQuery =
        activity.query.isNotEmpty &&
        (activity.kind == SearchActivityKind.search ||
            activity.kind == SearchActivityKind.fetch);
    final label = activity.status == SearchActivityStatus.running
        ? (widget.showSpinner
              ? activity.kind.runningLabel(activity.query)
              : '已中断：${activity.query}')
        : activity.kind.summary(activity);

    final quiet = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final elapsed = activity.finishedAt != null && activity.startedAt != null
        ? '耗时 ${(activity.finishedAt!.difference(activity.startedAt!).inMilliseconds.clamp(0, 86400000) / 1000).toStringAsFixed(1)} 秒'
        : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 2,
        children: [
          InkWell(
            onTap: searchReady ? () => SourceScope.open(context, items) : null,
            borderRadius: BorderRadius.circular(100),
            child: DecoratedBox(
              decoration: searchReady
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(color: scheme.outlineVariant),
                    )
                  : const BoxDecoration(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(searchReady ? 8 : 0, 2, 8, 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: color,
                        ),
                      ),
                    ),
                    if (showQuery && widget.showSpinner) ...[
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          activity.query,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: quiet,
                        ),
                      ),
                    ],
                    if (searchReady) ...[
                      const SizedBox(width: 6),
                      SiteThumbnails(items: items),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (elapsed != null) Text(elapsed, style: quiet),
          if (failed && !activity.canRetry) Text('此步骤没有可安全恢复的参数', style: quiet),
          if (activity.canRetry && widget.onRetry != null)
            _QuietLink('仅重试此步骤', onPressed: widget.onRetry!),
          if (activity.resultText?.isNotEmpty ?? false)
            _QuietLink(
              '查看结果',
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: const Text('步骤结果'),
                  content: SizedBox(
                    width: 600,
                    child: SingleChildScrollView(
                      child: SelectableText(activity.resultText!),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
            ),
          if (activity.kind == SearchActivityKind.fetch)
            for (final item in visible) _PageLink(item: item),
          if (activity.kind != SearchActivityKind.search &&
              activity.kind != SearchActivityKind.fetch)
            for (final item in visible) _TitleChip(item: item),
          if (!_showAll &&
              items.length > _previewCount &&
              activity.kind != SearchActivityKind.search)
            _QuietLink(
              '查看全部',
              onPressed: activity.kind == SearchActivityKind.fetch
                  ? () => SourceScope.open(context, items)
                  : () => setState(() => _showAll = true),
            ),
        ],
      ),
    );
  }
}

class _ToolMark extends StatelessWidget {
  const _ToolMark({required this.kind, required this.failed});

  final SearchActivityKind kind;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = failed ? scheme.error : kind.markColor(scheme);
    return Icon(kind.icon, size: 15, color: color);
  }
}

class _ToolTimelineRow extends StatelessWidget {
  const _ToolTimelineRow({
    required this.last,
    required this.activity,
    required this.showSpinner,
    this.onRetry,
  });

  final bool last;
  final SearchActivity activity;
  final bool showSpinner;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed = activity.status == SearchActivityStatus.failed;
    return _TimelineRow(
      last: last,
      active: showSpinner,
      marker: showSpinner
          ? SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            )
          : _ToolMark(kind: activity.kind, failed: failed),
      child: _ToolStepNode(
        activity: activity,
        showSpinner: showSpinner,
        onRetry: onRetry,
      ),
    );
  }
}

/// One row of the thinking timeline.
///
/// Design §04 / §13: the dot is centred on the *first line* of the row, and
/// the rail is painted per-row (top half + bottom half) rather than once for
/// the whole list. That keeps the dot aligned at any text scale — the old
/// absolute-positioned rail drifted as soon as `textScaler` changed.
class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.last,
    required this.child,
    this.marker,
    this.active = false,
  });

  final bool last;
  final Widget child;
  final Widget? marker;
  final bool active;

  /// Width of the rail column; the dot sits centred inside it.
  static const double _railWidth = 16;
  static const double _dotSize = 7;
  static const double _lineWidth = 1;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = Theme.of(context).extension<ChatPalette>();
    final lineColor = palette?.railLine ?? scheme.outlineVariant;
    final media = MediaQuery.of(context);
    // The first text line of the child. Deriving it from the inherited style
    // and the ambient scaler (rather than hard-coding 13 * 1.75) is what keeps
    // the dot glued to the line for any child, including ones that opt back
    // into scaling.
    final baseStyle = DefaultTextStyle.of(context).style;
    final fontSize = (baseStyle.fontSize ?? 13) * media.textScaler.scale(1);
    final lineHeight = (baseStyle.height ?? 1.4) * fontSize;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _railWidth,
          child: CustomPaint(
            painter: _RailPainter(
              color: lineColor,
              lineWidth: _lineWidth,
              // centre the dot on the first line
              dotCenter: lineHeight / 2,
              drawTop: false, // the previous row paints the connecting half
              drawBottom: !last,
            ),
            child: SizedBox(
              height: lineHeight < _dotSize + 6 ? _dotSize + 6 : lineHeight,
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.only(top: (lineHeight - _dotSize) / 2),
                  child:
                      marker ??
                      Container(
                        width: _dotSize,
                        height: _dotSize,
                        decoration: BoxDecoration(
                          color: active ? scheme.primary : scheme.outline,
                          shape: BoxShape.circle,
                        ),
                      ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: child),
      ],
    );
  }
}

/// Paints the vertical rail for a single timeline row.
///
/// Splitting the rail per row (instead of one line behind the whole list)
/// means the halves meet exactly at each dot with no accumulated offset.
class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.color,
    required this.lineWidth,
    required this.dotCenter,
    required this.drawTop,
    required this.drawBottom,
  });

  final Color color;
  final double lineWidth;
  final double dotCenter;
  final bool drawTop;
  final bool drawBottom;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = lineWidth
      ..style = PaintingStyle.stroke;
    final x = size.width / 2;
    if (drawTop) {
      canvas.drawLine(Offset(x, 0), Offset(x, dotCenter - 5), paint);
    }
    if (drawBottom) {
      canvas.drawLine(Offset(x, dotCenter + 5), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.color != color ||
      old.dotCenter != dotCenter ||
      old.drawTop != drawTop ||
      old.drawBottom != drawBottom;
}

class _QuietLink extends StatelessWidget {
  const _QuietLink(this.label, {required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

class _PageLink extends StatelessWidget {
  const _PageLink({required this.item});

  final SearchActivityItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = item.title.isEmpty ? item.url : item.title;
    return InkWell(
      onTap: item.url.isEmpty ? null : () => _openUrl(item.url),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: scheme.onSurfaceVariant,
                  decoration: TextDecoration.underline,
                  decorationStyle: TextDecorationStyle.dotted,
                  decorationColor: scheme.outline,
                ),
              ),
            ),
            if (item.url.isNotEmpty) ...[
              const SizedBox(width: 2),
              Icon(Icons.north_east, size: 12, color: scheme.onSurfaceVariant),
            ],
          ],
        ),
      ),
    );
  }
}

/// Overlapping site marks for a finished search, matching the demo's row.
class SiteThumbnails extends StatelessWidget {
  const SiteThumbnails({super.key, required this.items});

  final List<SearchActivityItem> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = items.take(4).toList();
    return SizedBox(
      width: 14.0 * shown.length + 6,
      height: 18,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * 12,
              child: Container(
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 1),
                ),
                child: Text(
                  _mark(shown[i]),
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _mark(SearchActivityItem item) {
    final host = Uri.tryParse(item.url)?.host ?? '';
    final source = host.isNotEmpty ? host : item.title;
    if (source.isEmpty) return '·';
    return source.characters.first.toUpperCase();
  }
}

/// Lets nested source chips ask the host to open the source list without
/// threading a callback through every intermediate widget.
///
/// Desktop hosts answer with a side drawer, phone hosts with a bottom sheet;
/// when no host is registered the legacy modal sheet is used.
class SourceScope extends InheritedWidget {
  const SourceScope({super.key, required this.onOpen, required super.child});

  final void Function(List<SearchActivityItem> items)? onOpen;

  static void open(BuildContext context, List<SearchActivityItem> items) {
    final scope = context.dependOnInheritedWidgetOfExactType<SourceScope>();
    final handler = scope?.onOpen;
    if (handler != null) {
      handler(items);
      return;
    }
    showSearchResultSheet(context, items);
  }

  @override
  bool updateShouldNotify(SourceScope oldWidget) => oldWidget.onOpen != onOpen;
}

void showSearchResultSheet(
  BuildContext context,
  List<SearchActivityItem> items,
) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text('搜索结果', style: Theme.of(sheetContext).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final item in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  item.title.isEmpty ? item.url : item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: item.url.isEmpty
                    ? null
                    : Text(
                        Uri.tryParse(item.url)?.host ?? item.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                trailing: item.url.isEmpty
                    ? null
                    : Icon(Icons.north_east, color: scheme.onSurfaceVariant),
                onTap: item.url.isEmpty ? null : () => _openUrl(item.url),
              ),
          ],
        ),
      );
    },
  );
}

/// Compact "N 个网页" row under an answer. The word 来源 stays on the legacy bar.
class WebResultSummary extends StatelessWidget {
  const WebResultSummary({super.key, required this.activities});

  final List<SearchActivity> activities;

  @override
  Widget build(BuildContext context) {
    final items = <SearchActivityItem>[];
    final seen = <String>{};
    for (final activity in activities) {
      if (activity.kind != SearchActivityKind.search ||
          activity.status != SearchActivityStatus.done) {
        continue;
      }
      for (final item in activity.items) {
        final key = item.url.isEmpty ? item.title : item.url;
        if (key.isEmpty || !seen.add(key)) continue;
        items.add(item);
      }
    }
    if (items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final label = items.length == 1 ? '1 个网页' : '${items.length} 个网页';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: InkWell(
        key: const ValueKey('web-result-summary'),
        borderRadius: BorderRadius.circular(100),
        onTap: () => SourceScope.open(context, items),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SiteThumbnails(items: items),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(fontSize: 13, color: scheme.onSurface),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TitleChip extends StatelessWidget {
  const _TitleChip({required this.item});

  final SearchActivityItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = item.title.isEmpty ? item.url : item.title;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: item.url.isEmpty ? null : () => _openUrl(item.url),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180, minHeight: 20),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _openUrl(String url) async {
  final uri = Uri.tryParse(url.trim());
  final scheme = uri?.scheme.toLowerCase();
  if (uri == null ||
      uri.host.isEmpty ||
      (scheme != 'https' && scheme != 'http')) {
    return;
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

extension on SearchActivityKind {
  IconData get icon => switch (this) {
    SearchActivityKind.search => Icons.search,
    SearchActivityKind.fetch => Icons.link,
    SearchActivityKind.vision => Icons.visibility_outlined,
    SearchActivityKind.mcp => Icons.extension_outlined,
    SearchActivityKind.image => Icons.image_outlined,
    SearchActivityKind.document => Icons.description_outlined,
  };

  Color markColor(ColorScheme scheme) => switch (this) {
    SearchActivityKind.search => scheme.primary,
    SearchActivityKind.fetch => const Color(0xFF0F766E),
    SearchActivityKind.vision => const Color(0xFF7C3AED),
    SearchActivityKind.image => const Color(0xFFC45C26),
    SearchActivityKind.document => const Color(0xFF1F5C6B),
    SearchActivityKind.mcp => const Color(0xFF5B4B8A),
  };

  String runningLabel(String query) => switch (this) {
    SearchActivityKind.search => '正在搜索…',
    SearchActivityKind.fetch => '正在浏览页面…',
    SearchActivityKind.vision => '正在识图…',
    SearchActivityKind.mcp => '正在调用 $query…',
    SearchActivityKind.image => switch (query) {
      '优化提示词' => '正在优化生图提示词…',
      '准备参考图' => '正在准备参考图…',
      _ => '正在生成图片…',
    },
    SearchActivityKind.document => switch (query) {
      'inspect_document' => '正在检查文档…',
      'edit_document' => '正在编辑文档…',
      'convert_document' => '正在转换文档…',
      _ => '正在处理文档…',
    },
  };

  String summary(SearchActivity activity) {
    if (activity.status == SearchActivityStatus.failed) {
      final err = activity.error;
      return err == null || err.isEmpty ? '未完成' : '失败：$err';
    }
    final n = activity.resultCount;
    return switch (this) {
      SearchActivityKind.search => n > 0 ? '搜索到 $n 个网页' : '已搜索',
      SearchActivityKind.fetch => n > 0 ? '浏览 $n 个页面' : '已浏览页面',
      SearchActivityKind.vision => '已识图',
      SearchActivityKind.mcp => '已调用 ${activity.query}',
      SearchActivityKind.image => switch (activity.query) {
        '优化提示词' => '生图提示词已就绪',
        '准备参考图' => '参考图已就绪',
        _ => '已生成图片',
      },
      SearchActivityKind.document => switch (activity.query) {
        'inspect_document' => '已检查文档',
        'edit_document' => '已编辑文档',
        'convert_document' => '已转换文档',
        _ => '已处理文档',
      },
    };
  }
}
