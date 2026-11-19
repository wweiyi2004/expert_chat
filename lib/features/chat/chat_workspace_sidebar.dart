import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/conversation_repository.dart';
import '../../data/models.dart';
import '../../data/story_models.dart';
import '../../state/chat_controller.dart';
import '../../state/settings_controller.dart';
import '../memory/memory_page.dart';
import '../shell/shell_tab.dart';
import 'chat_pane_commands.dart';
import 'controllers/conversation_sidebar_controller.dart';
import 'jump_to_message.dart';
import 'widgets/chat_work_mode_switch.dart';
import 'widgets/context_usage_chip.dart';
import 'widgets/conversation_history_list.dart';

@immutable
class _HistoryListSlice {
  const _HistoryListSlice({required this.currentId, required this.items});

  final String? currentId;
  final List<_HistoryItemSlice> items;

  @override
  bool operator ==(Object other) {
    if (other is! _HistoryListSlice) return false;
    if (currentId != other.currentId || items.length != other.items.length) {
      return false;
    }
    for (var i = 0; i < items.length; i++) {
      if (items[i] != other.items[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(currentId, Object.hashAll(items));
}

@immutable
class _HistoryItemSlice {
  const _HistoryItemSlice({
    required this.id,
    required this.title,
    required this.mode,
  });

  final String id;
  final String title;
  final ConversationMode mode;

  @override
  bool operator ==(Object other) =>
      other is _HistoryItemSlice &&
      id == other.id &&
      title == other.title &&
      mode == other.mode;

  @override
  int get hashCode => Object.hash(id, title, mode);
}

/// Shared workspace navigation and conversation history for shell and drawer.
class ChatWorkspaceSidebar extends ConsumerStatefulWidget {
  const ChatWorkspaceSidebar({super.key, this.onCollapse});

  final VoidCallback? onCollapse;

  @override
  ConsumerState<ChatWorkspaceSidebar> createState() =>
      _ChatWorkspaceSidebarState();
}

class _ChatWorkspaceSidebarState extends ConsumerState<ChatWorkspaceSidebar> {
  late final ConversationSidebarController _history;
  int _navigationEpoch = 0;
  String? _renamingId; // id of the conversation being renamed inline
  final _renameCtrl = TextEditingController();
  @override
  void initState() {
    super.initState();
    _history = ConversationSidebarController(
      search: (query) =>
          ref.read(conversationRepositoryProvider).searchMessages(query),
    )..addListener(_onHistoryChanged);
  }

  void _onHistoryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _history.dispose();
    _renameCtrl.dispose();
    super.dispose();
  }

  Future<void> _openConversation(
    Conversation conversation,
    SearchHit hit,
  ) async {
    final epoch = ++_navigationEpoch;
    final controller = ref.read(chatControllerProvider.notifier);
    ref.read(pendingJumpMessageIdProvider.notifier).clear();
    await controller.selectConversation(conversation.id);
    if (!mounted || epoch != _navigationEpoch) return;
    final current = ref.read(chatControllerProvider).value?.current;
    if (current?.id != conversation.id) return;
    openShellTab(ref, ShellTab.chat);
    ref
        .read(pendingJumpMessageIdProvider.notifier)
        .set(
          hit.messageId.isNotEmpty && current!.messagesLoaded
              ? hit.messageId
              : null,
        );
    _closeDrawerIfAny();
  }

  void _startRename(Conversation c) {
    _renameCtrl.text = c.title;
    setState(() => _renamingId = c.id);
  }

  void _commitRename() {
    final id = _renamingId;
    final text = _renameCtrl.text.trim();
    setState(() => _renamingId = null);
    if (id != null && text.isNotEmpty) {
      ref.read(chatControllerProvider.notifier).renameConversation(id, text);
    }
  }

  Future<void> _confirmDelete(Conversation conversation) async {
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(Icons.delete_outline, color: scheme.error),
        title: const Text('删除这段对话？'),
        content: Text('“${conversation.title}”及其中的全部消息会从本机删除，且无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref
          .read(chatControllerProvider.notifier)
          .deleteConversation(conversation.id);
    }
  }

  /// Close the drawer if we're in single-pane mode (no-op in two-pane).
  void _closeDrawerIfAny() {
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.isDrawerOpen) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(chatControllerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    ref.watch(
      chatControllerProvider.select((async) {
        final s = async.value;
        return _HistoryListSlice(
          currentId: s?.currentId,
          items: [
            for (final c in s?.conversations ?? const <Conversation>[])
              _HistoryItemSlice(id: c.id, title: c.title, mode: c.mode),
          ],
        );
      }),
    );
    final state = ref.read(chatControllerProvider).value;
    final showSettingsFooter = MediaQuery.sizeOf(context).height >= 480;
    final all = state?.conversations ?? const <Conversation>[];
    final visible = [
      for (final c in all)
        if (_history.matches(c)) c,
    ];

    void openWorkspace(ShellTab tab) {
      ++_navigationEpoch;
      openShellTab(ref, tab);
      _closeDrawerIfAny();
    }

    void newConversation() {
      controller.newConversation();
      openWorkspace(ShellTab.chat);
    }

    // Header stays fixed while the conversation list scrolls.
    // Design §09: the sidebar is a plain conversation list — no brand block,
    // no workspace nav. A single 「新会话」 button tops it, groups follow.
    final header = Material(
      color: scheme.surfaceContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: _NewChatButton(
                    key: const ValueKey('sidebar-new-chat'),
                    onPressed: newConversation,
                  ),
                ),
                if (widget.onCollapse != null)
                  IconButton(
                    tooltip: '收起侧边栏',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: widget.onCollapse,
                    icon: const Icon(Icons.last_page_rounded, size: 18),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
            child: TextField(
              key: const ValueKey('conversation-search-field'),
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 7),
                prefixIcon: const Icon(Icons.search, size: 16),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                hintText: '搜索会话与消息',
                hintStyle: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                ),
                filled: true,
                // Design §09: the search field is an outline on the panel, not
                // a filled grey block — the panel is already grey.
                fillColor: scheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: scheme.outlineVariant),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: scheme.outlineVariant),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: scheme.primary),
                ),
              ),
              onChanged: _history.setQuery,
            ),
          ),
        ],
      ),
    );

    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        child: Column(
          children: [
            header,
            Expanded(
              child: _history.searching
                  ? const Center(child: Text('正在搜索…'))
                  : _history.error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_history.error!),
                          TextButton(
                            onPressed: _history.retry,
                            child: const Text('重试搜索'),
                          ),
                        ],
                      ),
                    )
                  : ConversationHistoryList(
                      visible: visible,
                      currentId: state?.currentId,
                      query: _history.query,
                      searchHits: _history.hits,
                      renamingId: _renamingId,
                      renameController: _renameCtrl,
                      onCommitRename: _commitRename,
                      onRename: _startRename,
                      onDelete: _confirmDelete,
                      onOpen: _openConversation,
                    ),
            ),
            if (showSettingsFooter) ...[
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.72),
              ),
              // Design §09 draws the app bar as menu / title+subline / `+` and
              // nothing else, so these controls live here instead. They act on
              // the chat pane through `chatPaneCommandProvider` because on wide
              // layouts this sidebar is a sibling of ChatPage, not a child.
              if (state?.current != null) ...[
                _SidebarActions(
                  workMode: state!.current!.workMode,
                  onWorkModeChanged: (enabled) => ref
                      .read(chatControllerProvider.notifier)
                      .setWorkMode(enabled),
                  hasMessages: state.current!.activePath.isNotEmpty,
                  isStreaming: state.isStreaming,
                  onOutline: () {
                    openShellTab(ref, ShellTab.chat);
                    ref
                        .read(chatPaneCommandProvider.notifier)
                        .send(ChatPaneCommand.toggleOutline);
                    _closeDrawerIfAny();
                  },
                  onExport: () {
                    openShellTab(ref, ShellTab.chat);
                    ref
                        .read(chatPaneCommandProvider.notifier)
                        .send(ChatPaneCommand.exportMarkdown);
                    _closeDrawerIfAny();
                  },
                  onMemories: () {
                    openShellTab(ref, ShellTab.chat);
                    ref
                        .read(chatPaneCommandProvider.notifier)
                        .send(ChatPaneCommand.extractMemories);
                    _closeDrawerIfAny();
                  },
                ),
                Divider(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.72),
                ),
              ],
              // Design §09 会话抽屉: the drawer is the navigation on phones, so
              // the destinations live here rather than only in the bottom bar.
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                child: Column(
                  children: [
                    _SidebarFooterLink(
                      icon: Icons.extension_outlined,
                      label: '工具',
                      onTap: () => openWorkspace(ShellTab.tools),
                    ),
                    _SidebarFooterLink(
                      icon: Icons.memory_rounded,
                      label: '记忆',
                      // Was wired to settings, which made the entry a second
                      // shortcut to the same page. Memory has its own screen.
                      onTap: () {
                        _closeDrawerIfAny();
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const MemoryPage(),
                          ),
                        );
                      },
                    ),
                    _SidebarFooterLink(
                      icon: Icons.settings_outlined,
                      label: '设置',
                      onTap: () => openWorkspace(ShellTab.settings),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The 「新会话」 button. Design §09 draws it as a white card with a 1px rule on
/// the grey panel — not a filled brand button, which would put the loudest
/// colour in the app in a corner the user does not look at.
class _NewChatButton extends StatelessWidget {
  const _NewChatButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onPressed,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                Icon(Icons.add_rounded, size: 15, color: scheme.onSurface),
                const SizedBox(width: 7),
                Text(
                  '新会话',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Actions that used to sit in the app bar, now parked in the sidebar footer.
///
/// Design §09 keeps the bar to menu / title+subline / `+`; the prototype's
/// screens never show a mode switch or a token counter up there, and cramming
/// them in pushed the centred title off-centre. The sidebar is where a
/// session-level control belongs — it reads as "about this conversation".
class _SidebarActions extends ConsumerWidget {
  const _SidebarActions({
    required this.workMode,
    required this.onWorkModeChanged,
    required this.hasMessages,
    required this.isStreaming,
    required this.onOutline,
    required this.onExport,
    required this.onMemories,
  });

  final bool workMode;
  final ValueChanged<bool> onWorkModeChanged;
  final bool hasMessages;
  final bool isStreaming;
  final VoidCallback onOutline;
  final VoidCallback onExport;
  final VoidCallback onMemories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).value;
    final currentId = ref.watch(
      chatControllerProvider.select((async) => async.value?.currentId),
    );
    final report = ref.watch(
      chatControllerProvider.select(
        (async) => currentId == null
            ? null
            : async.value?.contextReports[currentId],
      ),
    );
    final budget = settings?.context.inputBudgetTokens ?? 0;
    final memoryEnabled = settings?.memoryEnabled == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
          child: ChatWorkModeSwitch(
            workMode: workMode,
            onChanged: onWorkModeChanged,
          ),
        ),
        if (settings?.context.enabled == true)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ContextUsageChip(
                compact: false,
                report: report,
                inputBudget: budget,
              ),
            ),
          ),
        if (hasMessages) ...[
          _SidebarFooterLink(
            icon: Icons.list_alt_outlined,
            label: '大纲',
            onTap: onOutline,
          ),
          _SidebarFooterLink(
            icon: Icons.ios_share_outlined,
            label: '导出 Markdown',
            onTap: onExport,
          ),
          _SidebarFooterLink(
            icon: Icons.auto_awesome_outlined,
            label: '整理候选记忆',
            enabled: memoryEnabled && !isStreaming,
            onTap: onMemories,
          ),
        ],
      ],
    );
  }
}

class _SidebarFooterLink extends StatelessWidget {
  const _SidebarFooterLink({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = enabled
        ? scheme.onSurfaceVariant
        : scheme.onSurfaceVariant.withValues(alpha: 0.38);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: Row(
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 9),
            Text(label, style: TextStyle(fontSize: 12.5, color: color)),
          ],
        ),
      ),
    );
  }
}
