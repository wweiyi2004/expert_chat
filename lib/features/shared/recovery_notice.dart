import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/errors/app_failure.dart';

/// Shared recovery surface. Only callers that can safely replay an operation
/// provide onRetry; document writes and paid requests keep their own reviews.
class RecoveryNotice extends StatefulWidget {
  const RecoveryNotice({
    super.key,
    required this.error,
    this.title,
    this.guidance,
    this.onRetry,
    this.retryLabel = '重试',
    this.onConfigure,
    this.secrets = const [],
  });
  final Object error;
  final String? title;
  final String? guidance;
  final Future<void> Function()? onRetry;
  final String retryLabel;
  final VoidCallback? onConfigure;
  final Iterable<String> secrets;
  @override
  State<RecoveryNotice> createState() => _RecoveryNoticeState();
}

class _RecoveryNoticeState extends State<RecoveryNotice> {
  bool _busy = false;
  Object? _retryError;
  @override
  void didUpdateWidget(RecoveryNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.error != widget.error) _retryError = null;
  }

  Future<void> _retry() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _retryError = null;
    });
    try {
      await widget.onRetry!();
    } catch (e) {
      if (mounted) setState(() => _retryError = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final failure = AppFailure.from(
      _retryError ?? widget.error,
      secrets: widget.secrets,
    );
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        // Design §07 错误: same width as the body, a 2px warning rule down the
        // left edge, no filled card. A red block with 16px radius read as a
        // separate object and shouted louder than the answer above it.
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: scheme.error.withValues(alpha: 0.75),
              width: 2,
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 16, color: scheme.error),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    widget.title ?? failure.title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.onSurface,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              failure.message,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 13,
                height: 1.6,
              ),
            ),
            if (widget.guidance != null) ...[
              const SizedBox(height: 4),
              Text(
                widget.guidance!,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.6,
                ),
              ),
            ],
            const SizedBox(height: 2),
            Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                if (widget.onRetry != null)
                  TextButton.icon(
                    onPressed: _busy ? null : _retry,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                    ),
                    icon: const Icon(Icons.refresh, size: 15),
                    label: Text(
                      _busy ? '正在重试…' : widget.retryLabel,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                if (widget.onConfigure != null)
                  TextButton(
                    onPressed: _busy ? null : widget.onConfigure,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text('检查设置', style: TextStyle(fontSize: 12.5)),
                  ),
              ],
            ),
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  '技术信息',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        failure.details,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: failure.details),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            const SnackBar(content: Text('已复制技术信息')),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_outlined, size: 16),
                      label: const Text('复制技术信息'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
