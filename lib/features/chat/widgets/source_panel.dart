import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/chat_palette.dart';
import '../../../core/theme.dart';
import '../../../data/models.dart';

/// Source list panel — design §06.
///
/// Desktop (≥ 840): slides in from the right as a 306px drawer that sits
/// beside the transcript instead of covering it.
/// Phone: a 62%-height bottom sheet with a drag handle.
///
/// Each source card shows a numbered index, the site name, the title and the
/// host. The index matches the superscript citation number in the answer body,
/// so tapping `[3]` in the text highlights card 3 here.
class SourcePanel extends StatelessWidget {
  const SourcePanel({
    super.key,
    required this.items,
    required this.onClose,
    this.highlightIndex,
    this.bottomSheet = false,
  });

  final bool bottomSheet;

  final List<SearchActivityItem> items;
  final VoidCallback onClose;

  /// 1-based index to emphasise, or null.
  final int? highlightIndex;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bottomSheet) const _DragHandle(),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '搜索结果',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('source-panel-close'),
                onPressed: onClose,
                icon: const Icon(Icons.close, size: 18),
                tooltip: '关闭',
              ),
            ],
          ),
        ),
        Divider(height: 1, color: scheme.outlineVariant),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(8),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 2),
            itemBuilder: (context, i) => _SourceCard(
              item: items[i],
              index: i + 1,
              highlighted: highlightIndex == i + 1,
            ),
          ),
        ),
      ],
    );

    if (bottomSheet) {
      return SafeArea(top: false, child: body);
    }
    return SizedBox(
      width: 306,
      child: Material(
        color: scheme.surface,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: scheme.outlineVariant)),
          ),
          child: body,
        ),
      ),
    );
  }
}

class _DragHandle extends StatelessWidget {
  const _DragHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 34,
        height: 3,
        margin: const EdgeInsets.only(top: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.outlineVariant,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.item,
    required this.index,
    this.highlighted = false,
  });

  final SearchActivityItem item;
  final int index;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;
    final host = Uri.tryParse(item.url)?.host ?? '';
    final site = host.isEmpty ? '' : host.replaceFirst(RegExp(r'^www\.'), '');
    final initial = site.isNotEmpty
        ? site.characters.first.toUpperCase()
        : (item.title.isNotEmpty ? item.title.characters.first : '·');

    return Material(
      color: highlighted
          ? scheme.primaryContainer.withValues(alpha: 0.55)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(metrics.radiusPanel - 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(metrics.radiusPanel - 2),
        onTap: item.url.isEmpty ? null : () => _open(context, item.url),
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SiteBadge(initial: initial),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _IndexChip(index: index),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            site.isEmpty ? '网页' : site,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.title.isEmpty ? item.url : item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SiteBadge extends StatelessWidget {
  const _SiteBadge({required this.initial});

  final String initial;

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).extension<ChatPalette>();
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette?.imagePlaceholderEnd ??
            Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        initial,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _IndexChip extends StatelessWidget {
  const _IndexChip({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '$index',
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          height: 1.3,
          color: scheme.primary,
        ),
      ),
    );
  }
}

Future<void> _open(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return;
  final scheme = uri.scheme.toLowerCase();
  if (uri.host.isEmpty || (scheme != 'https' && scheme != 'http')) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Phone presentation: a 62%-height sheet reusing the same card list.
Future<void> showSourceSheet(
  BuildContext context,
  List<SearchActivityItem> items, {
  Key? panelKey,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 0.62,
      child: SourcePanel(
        key: panelKey,
        bottomSheet: true,
        items: items,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    ),
  );
}

/// Tablet presentation (600–840): design §08 says the sources open as a right
/// drawer that covers the transcript, not the phone's bottom sheet — there is
/// enough width for a full-height list, just not enough for a third column.
Future<void> showSourceDrawer(
  BuildContext context,
  List<SearchActivityItem> items, {
  Key? panelKey,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭搜索结果',
    barrierColor: Colors.black.withValues(alpha: 0.28),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (dialogContext, _, _) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: 306,
        height: double.infinity,
        child: SourcePanel(
          key: panelKey,
          items: items,
          onClose: () => Navigator.of(dialogContext).pop(),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(
        CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      ),
      child: child,
    ),
  );
}

/// Chooses the presentation the design assigns to the current width.
///
/// < 600 → bottom sheet, 600–840 → right drawer, ≥ 840 → in-page column
/// (handled by the caller, which has the space for it).
Future<void> showSourcesForWidth(
  BuildContext context,
  List<SearchActivityItem> items, {
  required double width,
  Key? panelKey,
}) {
  return width >= 600
      ? showSourceDrawer(context, items, panelKey: panelKey)
      : showSourceSheet(context, items, panelKey: panelKey);
}
