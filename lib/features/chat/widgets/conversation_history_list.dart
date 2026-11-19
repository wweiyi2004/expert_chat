import 'package:flutter/material.dart';

import '../../../core/mode_style.dart';
import '../../../data/conversation_repository.dart';
import '../../../data/models.dart';
import 'conversation_groups.dart';

/// History rows and inline rename UI; mutations are delegated to the owner.
class ConversationHistoryList extends StatelessWidget {
  const ConversationHistoryList({
    super.key,
    required this.visible,
    required this.currentId,
    required this.query,
    required this.searchHits,
    required this.renamingId,
    required this.renameController,
    required this.onCommitRename,
    required this.onRename,
    required this.onDelete,
    required this.onOpen,
  });

  final List<Conversation> visible;
  final String? currentId;
  final String query;
  final List<SearchHit> searchHits;
  final String? renamingId;
  final TextEditingController renameController;
  final VoidCallback onCommitRename;
  final ValueChanged<Conversation> onRename;
  final ValueChanged<Conversation> onDelete;
  final void Function(Conversation, SearchHit) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final limited =
        query.isNotEmpty && searchHits.length >= conversationSearchLimit;
    if (visible.isEmpty) {
      return Center(
        child: Text('没有匹配的会话', style: theme.textTheme.bodySmall),
      );
    }

    // Design §09: grouped by 今天 / 昨天 / 更早. While searching the buckets
    // would scatter matches, so the flat hit order is kept instead.
    final groups = query.isEmpty
        ? groupConversations(visible)
        : [
            ConversationGroup(label: '', items: visible),
          ];

    final rows = <Widget>[
      if (limited)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            '已显示前 $conversationSearchLimit 条匹配消息，请细化关键词。',
            style: theme.textTheme.bodySmall,
          ),
        ),
      for (final group in groups) ...[
        if (group.label.isNotEmpty) _GroupLabel(label: group.label),
        for (final c in group.items) _rowFor(context, c),
      ],
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 16),
      children: rows,
    );
  }

  Widget _rowFor(BuildContext context, Conversation c) {
    final scheme = Theme.of(context).colorScheme;
    final modeColor = ModeStyle.color(c.mode);
    if (c.id == renamingId) {
      return Padding(
        key: ValueKey('conversation-row-${c.id}'),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(7),
          ),
          tileColor: scheme.surfaceContainerLow,
          leading: Icon(ModeStyle.icon(c.mode), size: 16, color: modeColor),
          title: TextField(
            key: ValueKey('conversation-rename-${c.id}'),
            controller: renameController,
            autofocus: true,
            style: const TextStyle(fontSize: 12.5),
            decoration: const InputDecoration(isDense: true),
            onSubmitted: (_) => onCommitRename(),
          ),
          trailing: IconButton(
            icon: const Icon(Icons.check, size: 18),
            tooltip: '保存',
            visualDensity: VisualDensity.compact,
            onPressed: onCommitRename,
          ),
        ),
      );
    }
    final selected = c.id == currentId;
    final hit = query.isEmpty
        ? const SearchHit(convoId: '', messageId: '', snippet: '')
        : searchHits.firstWhere(
            (h) => h.convoId == c.id,
            orElse: () =>
                const SearchHit(convoId: '', messageId: '', snippet: ''),
          );
    return _HistoryRow(
      key: ValueKey('conversation-row-${c.id}'),
      title: c.title,
      // A search match shows the matching line; otherwise the row stays a
      // single line like the design's `.side .item`.
      subtitle: hit.snippet.isNotEmpty ? '匹配：${hit.snippet}' : null,
      highlightSubtitle: hit.snippet.isNotEmpty,
      icon: ModeStyle.icon(c.mode),
      iconColor: modeColor,
      selected: selected,
      onTap: () => onOpen(c, hit),
      onRename: () => onRename(c),
      onDelete: () => onDelete(c),
    );
  }
}

/// One conversation row: a single 12.5px line, a 7px corner, and a mode glyph
/// that stays flat (no tinted tile) so the list reads as text.
///
/// The per-row menu is revealed on hover so the resting list matches the
/// design; touch platforms keep it always visible since there is no hover.
class _HistoryRow extends StatefulWidget {
  const _HistoryRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.highlightSubtitle,
    required this.icon,
    required this.iconColor,
    required this.selected,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final String title;
  final String? subtitle;
  final bool highlightSubtitle;
  final IconData icon;
  final Color iconColor;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final touch = Theme.of(context).platform == TargetPlatform.android ||
        Theme.of(context).platform == TargetPlatform.iOS;
    final reveal = touch || _hovered || widget.selected;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: widget.selected
              ? scheme.surfaceContainerLow
              : (_hovered ? scheme.surfaceContainerLow.withValues(alpha: 0.6) : Colors.transparent),
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 2, 6),
              child: Row(
                children: [
                  Icon(widget.icon, size: 15, color: widget.iconColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: widget.selected
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                            fontWeight: widget.selected
                                ? FontWeight.w500
                                : FontWeight.w400,
                          ),
                        ),
                        if (widget.subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: widget.highlightSubtitle
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fontWeight: widget.highlightSubtitle
                                  ? FontWeight.w600
                                  : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  AnimatedOpacity(
                    opacity: reveal ? 1 : 0,
                    duration: const Duration(milliseconds: 140),
                    // PopupMenuButton pads to 48×48 internally, which made
                    // every row 60px tall instead of the design's ~28. This
                    // menu is a secondary affordance, so it uses a plain tap
                    // target that is exactly as tall as the row.
                    child: _RowMenu(
                      onRename: widget.onRename,
                      onDelete: widget.onDelete,
                      errorColor: scheme.error,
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

/// Compact rename/delete menu for one history row.
///
/// A [PopupMenuButton] would force a 48px minimum height on the row; this
/// draws a 28px tap target instead so the list keeps the design's density.
class _RowMenu extends StatelessWidget {
  const _RowMenu({
    required this.onRename,
    required this.onDelete,
    required this.errorColor,
  });

  final VoidCallback onRename;
  final VoidCallback onDelete;
  final Color errorColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          onPressed: onRename,
          child: const Text('重命名'),
        ),
        MenuItemButton(
          onPressed: onDelete,
          child: Text('删除', style: TextStyle(color: errorColor)),
        ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: '会话操作',
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(
              Icons.more_horiz,
              size: 17,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Uppercase mono bucket label — design §09 `.side .grp-t`.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 14, 4, 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w500,
          letterSpacing: 1,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}
