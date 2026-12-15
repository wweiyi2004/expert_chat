import 'dart:io';
import 'dart:ui' as ui;

import 'package:expert_chat/core/providers.dart';
import 'package:expert_chat/core/theme.dart';
import 'package:expert_chat/domain/context/context_window_manager.dart';
import 'package:expert_chat/state/chat_controller.dart';
import 'package:expert_chat/data/context_prefs.dart';
import 'package:expert_chat/data/conversation_repository.dart';
import 'package:expert_chat/data/media_api_config.dart';
import 'package:expert_chat/data/models.dart';
import 'package:expert_chat/features/chat/chat_page.dart';
import 'package:expert_chat/features/chat/chat_pane_commands.dart';
import 'package:expert_chat/features/chat/widgets/conversation_outline_panel.dart';
import 'package:expert_chat/features/chat/widgets/source_panel.dart';
import 'package:expert_chat/state/settings_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

late SharedPreferences _layoutTestPrefs;

class _MemoryConversationRepository
    with ConversationRepositoryViaLoadAll
    implements ConversationRepository {
  @override
  Future<void> deleteConversation(String id) async {}

  @override
  Future<List<Conversation>> loadAll() async => [];

  @override
  Future<void> saveAll(List<Conversation> conversations) async {}

  @override
  Future<void> saveConversation(Conversation conversation) async {}
}

class _LayoutSettingsController extends SettingsController {
  @override
  Future<SettingsState> build() async => const SettingsState(
    context: ContextPrefs(),
    visionApi: MediaApiConfig(
      baseUrl: 'https://media.example/v1',
      model: 'vision-test',
    ),
    visionApiKey: 'vision-key',
    imageGenerationApi: MediaApiConfig(
      baseUrl: 'https://media.example/v1',
      model: 'image-test',
    ),
    imageGenerationApiKey: 'image-key',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _layoutTestPrefs = await SharedPreferences.getInstance();
  });
  setUpAll(() async {
    final loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC.ttf'));
    await loader.load();
    if (const bool.fromEnvironment('RENDER_MOBILE')) {
      final icons = FontLoader('MaterialIcons');
      icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  for (final width in [320.0, 360.0, 390.0]) {
    for (final scale in [1.0, 1.24]) {
      testWidgets(
        'managed context keeps work-mode labels visible at $width / $scale',
        (tester) async {
          tester.view.physicalSize = Size(width, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                sharedPrefsProvider.overrideWithValue(_layoutTestPrefs),
                settingsControllerProvider.overrideWith(
                  _LayoutSettingsController.new,
                ),
                chatControllerProvider.overrideWith(
                  _ManagedLayoutChatController.new,
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: RepaintBoundary(
                    key: const ValueKey('mobile-render'),
                    child: child!,
                  ),
                ),
                home: const ChatPage(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          // Design §09: the app bar is menu / title+subline / `+` and nothing
          // else. The work-mode switch moved to the sidebar footer, so the bar
          // must no longer carry it — this is the rule being pinned, not an
          // incidental absence.
          expect(
            find.byKey(const ValueKey('chat-work-mode-switch')),
            findsNothing,
            reason: '§09 顶栏只留标题与 +，模式切换在侧栏',
          );
          final title = find.descendant(
            of: find.byType(AppBar),
            matching: find.text('长对话'),
          );
          expect(title, findsOneWidget);
          final titleParagraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)),
          );
          expect(titleParagraph.didExceedMaxLines, isFalse);
          // The subline shares the title block, so it must not push the title
          // into ellipsis either.
          final subline = find.descendant(
            of: find.byType(AppBar),
            matching: find.textContaining('条消息'),
          );
          if (subline.evaluate().isNotEmpty) {
            final sublineParagraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: subline.first, matching: find.byType(RichText)),
            );
            expect(sublineParagraph.didExceedMaxLines, isFalse);
          }
          final input = tester.getRect(
            find.byKey(const ValueKey('composer-text-field')),
          );
          expect(input.width, greaterThan(width - 65));
          if (const bool.fromEnvironment('RENDER_MOBILE')) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('mobile-render')),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(
                'output/mobile-chat-${width.toInt()}-$scale.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
        },
      );
    }
  }
  testWidgets('desktop sidebar is a plain conversation list', (tester) async {
    // Design §09: the sidebar holds a new-chat button, search, grouped
    // conversations and a bottom 记忆/设置 pair — no brand block and no
    // workspace navigation, which now live in the shell's Tabs / rail.
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(_layoutTestPrefs),
          conversationRepositoryProvider.overrideWithValue(
            _MemoryConversationRepository(),
          ),
          settingsControllerProvider.overrideWith(
            _LayoutSettingsController.new,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 288,
              child: Consumer(
                builder: (context, ref, _) => const ChatWorkspaceSidebar(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sidebar-new-chat')), findsOneWidget);
    expect(find.text('新会话'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('conversation-search-field')),
      findsOneWidget,
    );

    // Removed by the redesign.
    expect(find.text('Expert Chat'), findsNothing);
    expect(find.text('工作区'), findsNothing);
    expect(
      find.byKey(const ValueKey('conversation-mode-filter')),
      findsNothing,
    );

    // Bottom links.
    expect(find.text('记忆'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'short window keeps the empty state scroll-safe and composer low',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(_layoutTestPrefs),
            conversationRepositoryProvider.overrideWithValue(
              _MemoryConversationRepository(),
            ),
            settingsControllerProvider.overrideWith(
              _LayoutSettingsController.new,
            ),
          ],
          child: const MaterialApp(home: ChatPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('chat-empty-state-scroll')),
        findsOneWidget,
      );
      // §09: both the token counter and the mode switch left the bar. They now
      // live in the sidebar footer, so on this standalone page (no sidebar
      // mounted) neither should appear at all.
      expect(find.byKey(const ValueKey('chat-context-usage')), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-work-mode-switch')),
        findsNothing,
      );

      final composerHeight = tester
          .getSize(find.byKey(const ValueKey('chat-composer')))
          .height;
      expect(composerHeight, lessThan(125));

      // The bar keeps exactly one trailing action — the new-session `+`.
      expect(
        find.byKey(const ValueKey('chat-new-conversation')),
        findsOneWidget,
      );
      expect(find.byType(AppBar).hitTestable(), findsOneWidget);

      // Mode chips stay on the strip; tools/MCP live in the “+” tray.
      expect(find.text('深度思考'), findsOneWidget);
      expect(find.text('联网'), findsNothing);
      expect(find.text('配图'), findsNothing);
      expect(find.text('MCP'), findsNothing);
      expect(
        find.byKey(const ValueKey('composer-plus-button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('composer-plus-tray')), findsNothing);
      expect(find.byTooltip('语音输入'), findsOneWidget);
      expect(find.byTooltip('发送'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('composer-plus-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('composer-plus-tray')), findsOneWidget);
      expect(find.text('上传文件'), findsOneWidget);
      expect(find.text('上传图片'), findsOneWidget);
      expect(find.text('图片'), findsOneWidget);
      expect(find.text('联网·自动'), findsOneWidget);
      expect(find.text('配图·自动'), findsNothing);
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      expect(find.text('图片生成'), findsOneWidget);
      expect(find.text('回答配图'), findsOneWidget);
      expect(find.text('自动配图'), findsOneWidget);
      await tester.ensureVisible(find.text('关闭配图'));
      await tester.tap(find.text('关闭配图'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatPage)),
      );
      expect(
        container.read(chatControllerProvider).requireValue.imageGenMode,
        ImageGenMode.off,
      );
      expect(
        container.read(settingsControllerProvider).requireValue.imageGenMode,
        ImageGenMode.off,
      );

      // Design §09 dropped the 全部|对话 filter from the sidebar; the shell
      // tabs carry navigation instead.
      expect(
        find.byKey(const ValueKey('conversation-mode-filter')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('sidebar-new-chat')), findsOneWidget);
    },
  );

  // §09 moved outline / export / work mode out of the app bar and into the
  // sidebar. On wide layouts the sidebar belongs to AppShell, so the only way
  // it can reach the chat pane is the command queue — and a queue is easy to
  // write in a way that enqueues but never drains. This mounts both together,
  // as production does, and checks the pane actually reacts.
  testWidgets('a sidebar command is consumed by the chat pane, not just queued', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(_layoutTestPrefs),
          conversationRepositoryProvider.overrideWithValue(
            _MemoryConversationRepository(),
          ),
          settingsControllerProvider.overrideWith(
            _LayoutSettingsController.new,
          ),
          // A current conversation *with messages*: the sidebar's 大纲 / 导出
          // links are disabled when the session is empty, so an empty fixture
          // would make the tap a no-op and the test would pass for the wrong
          // reason.
          chatControllerProvider.overrideWith(
            _ConversationWithMessagesController.new,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Row(
              children: const [
                // `desktopShell: true` mirrors production: at this width AppShell
                // owns the sidebar, and ChatPage must NOT render a second one.
                SizedBox(width: 288, child: ChatWorkspaceSidebar()),
                Expanded(child: ChatPage(desktopShell: true)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ChatPage)),
    );
    // Before the tap, no outline pane is mounted.
    expect(container.read(chatPaneCommandProvider), isEmpty);

    await tester.tap(
      find.descendant(
        of: find.byType(ChatWorkspaceSidebar),
        matching: find.text('大纲'),
      ),
    );
    await tester.pumpAndSettle();

    // The pane drained the queue…
    expect(
      container.read(chatPaneCommandProvider),
      isEmpty,
      reason: '命令必须被消费，否则侧栏点击会静默失效',
    );
    // …and acted on it: the outline pane is now in the tree.
    expect(find.byType(ConversationOutlinePanel), findsOneWidget);
  });

  for (final windowWidth in [700.0, 1000.0, 1300.0]) {
    testWidgets('sources use the chat width and belong to the active conversation at $windowWidth', (tester) async {
      tester.view.physicalSize = Size(windowWidth, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(_layoutTestPrefs),
          settingsControllerProvider.overrideWith(_LayoutSettingsController.new),
          chatControllerProvider.overrideWith(_SourceConversations.new),
        ],
        child: const MaterialApp(home: Row(children: [
          SizedBox(width: 209), // Expanded shell sidebar and its divider.
          Expanded(child: ChatPage(desktopShell: true)),
        ])),
      ));
      await tester.pumpAndSettle();
      final page = find.byType(ChatPage);
      final container = ProviderScope.containerOf(tester.element(page));
      expect(tester.getSize(page).width, windowWidth - 209);
      final open = find.byKey(const ValueKey('web-result-summary'));
      await tester.tap(open);
      await tester.pumpAndSettle();
      final panel = find.byType(SourcePanel);
      expect(panel, findsOneWidget);
      expect(find.descendant(of: panel, matching: find.text('来源 A')), findsOneWidget);
      final inPage = find.descendant(of: page, matching: panel);
      expect(inPage, windowWidth == 1300 ? findsOneWidget : findsNothing);
      if (windowWidth == 700) {
        expect(find.ancestor(of: panel, matching: find.byType(BottomSheet)), findsOneWidget);
      } else if (windowWidth == 1000) {
        final drawer = tester.getRect(panel);
        expect(drawer.right, windowWidth);
        expect(drawer.height, 800);
      }
      await container.read(chatControllerProvider.notifier).selectConversation('B');
      await tester.pumpAndSettle();
      expect(find.text('会话 B'), findsOneWidget);
      expect(panel, findsNothing);
      expect(find.text('来源 A'), findsNothing);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.descendant(of: panel, matching: find.text('来源 B')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('source-panel-close')));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('narrow phone layout does not overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(_layoutTestPrefs),
          conversationRepositoryProvider.overrideWithValue(
            _MemoryConversationRepository(),
          ),
          settingsControllerProvider.overrideWith(
            _LayoutSettingsController.new,
          ),
        ],
        child: const MaterialApp(home: ChatPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // This fixture has no API key, so the setup card is what renders.
    expect(find.byKey(const ValueKey('chat-connect-model')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-composer')), findsOneWidget);
    // §09: the mode switch is not on the bar any more. The old version of this
    // test asserted the two overlapped; the fix is that only one of them is up
    // there now.
    expect(
      find.byKey(const ValueKey('chat-work-mode-switch')),
      findsNothing,
      reason: '§09 顶栏只留标题与 +',
    );
    expect(
      find.byKey(const ValueKey('chat-new-conversation')),
      findsOneWidget,
    );

    final titleInAppBar = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('新对话'),
    );
    if (titleInAppBar.evaluate().isNotEmpty) {
      final titleParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: titleInAppBar, matching: find.byType(RichText)),
      );
      expect(
        titleParagraph.didExceedMaxLines,
        isFalse,
        reason: '手机顶栏标题不能被挤到省略',
      );
    }
    final field = find.byKey(const ValueKey('composer-text-field'));
    await tester.enterText(field, '切换工具时保留这句话');
    await tester.tap(find.byKey(const ValueKey('composer-plus-button')));
    await tester.pumpAndSettle();
    expect(find.text('语音对话'), findsOneWidget);
    expect(find.text('上传文件'), findsOneWidget);
    final closeTray = find.byKey(const ValueKey('composer-plus-button'));
    expect(closeTray.hitTestable(), findsOneWidget);
    await tester.tap(closeTray);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-plus-tray')), findsNothing);
    expect(find.text('切换工具时保留这句话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _SourceConversations extends ChatController {
  @override
  Future<ChatState> build() async => ChatState(
    currentId: 'A',
    conversations: [
      for (final id in ['A', 'B'])
        Conversation(id: id, title: '会话 $id', messages: [
          ChatMessage(role: MessageRole.assistant, content: '回答 $id', searchActivities: [
            SearchActivity(id: 'search-$id', kind: SearchActivityKind.search, status: SearchActivityStatus.done, query: '查询', items: [
              SearchActivityItem(title: '来源 $id', url: 'https://example.com/$id'),
            ]),
          ]),
        ]),
    ],
  );

}

class _ManagedLayoutChatController extends ChatController {
  @override
  Future<ChatState> build() async {
    final conversation = Conversation(title: '长对话');
    return ChatState(
      conversations: [conversation],
      currentId: conversation.id,
      contextReports: {
        conversation.id: const ContextWindowReport(
          originalTokens: 280000,
          sentTokens: 220000,
          inputBudgetTokens: 251904,
          droppedMessages: 12,
          summaryInjected: true,
        ),
      },
    );
  }
}

/// Like [_ManagedLayoutChatController] but with a real, non-empty message
/// path, so sidebar entries gated on `hasMessages` are tappable.
class _ConversationWithMessagesController extends ChatController {
  @override
  Future<ChatState> build() async {
    final conversation = Conversation(
      title: '长对话',
      messages: [
        ChatMessage(
          id: 'm1',
          role: MessageRole.user,
          content: '上周的库存口径我看过了。',
          createdAt: DateTime(2026, 1, 1),
        ),
        ChatMessage(
          id: 'm2',
          role: MessageRole.assistant,
          content: '明白，口径已统一到自然周。',
          parentId: 'm1',
          createdAt: DateTime(2026, 1, 1, 0, 1),
        ),
      ],
    );
    return ChatState(
      conversations: [conversation],
      currentId: conversation.id,
    );
  }
}
