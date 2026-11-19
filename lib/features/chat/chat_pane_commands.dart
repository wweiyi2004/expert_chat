import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One-shot commands the workspace sidebar sends to the chat pane.
///
/// Design §09 draws the app bar as three things only — menu, title with a mono
/// subline, and a single `+`. Everything that used to sit in the bar (outline,
/// export, context budget, work mode) moved to the sidebar footer. But at
/// ≥840px the sidebar is rendered by `AppShell`, as a *sibling* of `ChatPage`,
/// so a callback cannot reach it. This provider is the channel between them.
///
/// A command is consumed the moment the pane handles it ([take]); a stale one
/// left behind while the page was unmounted must not fire on the next build.
enum ChatPaneCommand { toggleOutline, exportMarkdown, extractMemories }

/// Commands waiting to be handled by the chat pane, oldest first.
///
/// A queue rather than a single slot: the user can tap two sidebar entries
/// before the pane's frame drains, and dropping the first would make the
/// earlier tap vanish with no feedback.
final chatPaneCommandProvider =
    NotifierProvider<ChatPaneCommands, List<ChatPaneCommand>>(
      ChatPaneCommands.new,
    );

class ChatPaneCommands extends Notifier<List<ChatPaneCommand>> {
  @override
  List<ChatPaneCommand> build() => const [];

  void send(ChatPaneCommand command) => state = [...state, command];

  /// Removes and returns every queued command.
  List<ChatPaneCommand> take() {
    final pending = state;
    if (pending.isNotEmpty) state = const [];
    return pending;
  }
}
