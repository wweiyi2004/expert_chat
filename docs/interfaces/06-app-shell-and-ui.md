# 06 · 应用装配、导航与 UI 契约

> 分支：`fix/post-rollback-bugs`。范围：`lib/main.dart`、`lib/core/**`、`lib/features/**`（入口／路由／公开构造函数）、平台工程中定义应用级契约的部分（`android/`、`ios/`、`windows/`、`linux/`、`macos/`）、以及 `docs/prompts/**` 的加载事实。
> 只记录**对外接口与边界事实**；不描述布局像素细节。所有签名照抄源码并标注 `file:line`。路径相对仓库根。

---

## 0. 总览

| 层 | 入口 | 位置 |
|---|---|---|
| 进程入口 | `main()` / `ExpertChatApp` | `lib/main.dart:23/90` |
| 根壳 | `AppShell`（底部导航 / 桌面侧栏） | `lib/features/shell/app_shell.dart:30` |
| 导航状态 | `shellTabProvider` / `ShellTab` | `lib/features/shell/shell_tab.dart:6/67` |
| 依赖注入 | Riverpod `Provider`（`core/providers.dart`）+ 两个 startup override | `lib/core/providers.dart:51/67` |
| 主题 | `AppTheme` + `AppMetrics`（ThemeExtension） | `lib/core/theme.dart:312/7` |
| 自适应断点 | `WorkspaceBreakpoints` / `WorkspacePaneDefaults` | `lib/core/workspace_layout.dart:2/13` |
| 状态管理 | Riverpod 3（`AsyncNotifier` / `Notifier`）+ `ChangeNotifier` 局部控制器 | 见 §3.5 |
| 平台通道 | `expert_chat/share`、`expert_chat/generation`、`expert_chat/install`、`expert_chat/upload_directory` | 见 §5 |

**没有路由表**：全仓不存在 `routes:` / `onGenerateRoute` / GoRouter；`MaterialApp.home` 固定为 `AppShell`（`lib/main.dart:147`），其余页面一律通过 `Navigator.push(MaterialPageRoute(...))`、`showDialog`、`showModalBottomSheet` 打开。

---

## 1. 启动序列

### 1.1 `main()` 顺序（`lib/main.dart:23-83`）

| # | 步骤 | 关键 API / 位置 |
|---|---|---|
| 1 | Windows（非 Web）默认安装禁用语义树的 Binding；其他平台 `WidgetsFlutterBinding.ensureInitialized()` | `_WindowsCrashWorkaroundBinding` — `lib/main.dart:38/85`；开关 `bool.fromEnvironment('EXPERT_CHAT_WINDOWS_SEMANTICS')` — `:26` |
| 2 | **不**在启动时初始化通知／权限（避免 Android OEM 在 Activity resume 前崩溃） | 注释 `lib/main.dart:43-46` |
| 3 | `await installAtomicWindowsPreferences()`（Windows 原子写偏好；其他平台 no-op） | `lib/data/atomic_windows_preferences.dart:1`（条件导出 io/stub） |
| 4 | 并行：`SharedPreferences.getInstance()` 与 `new AppDatabase()` | `lib/main.dart:53-55` |
| 5 | `await FullBackupService(db, LibraryFileStore(), MemoryFileStore(prefs), prefs, BackupJournal()).recoverPending()` | `lib/main.dart:56-62`；`FullBackupService.recoverPending` — `lib/data/full_backup_service.dart:417` |
| 6 | `await Future.wait([migrateLegacyJsonToDrift(driftRepo), StudyRepository(db, prefs).ensureMigrated()])` | `lib/main.dart:64-67`；`lib/data/legacy_conversation_migration.dart:15`；`lib/data/study_repository.dart:29` |
| 7 | `runApp(ProviderScope(overrides: [sharedPrefsProvider, appDatabaseProvider], child: ExpertChatApp()))` | `lib/main.dart:69-77` |
| 8 | 任一步抛错 → `debugPrint(...)` + `runApp(StartupErrorApp(error: e))` | `lib/main.dart:78-82`；`lib/features/shell/startup_error_app.dart:7` |

**两个 override 是启动契约的核心**：`sharedPrefsProvider`（`lib/core/providers.dart:51`）与 `appDatabaseProvider`（`:67`）默认实现会抛错／新建独立实例，`main` 必须覆盖为单例，否则迁移与仓储会看到不同连接。

### 1.2 依赖装配图（`lib/core/providers.dart`）

| Provider | 构造 | 位置 |
|---|---|---|
| `sharedPrefsProvider` | 启动时 override（默认抛 `UnimplementedError`） | `:51` |
| `appDatabaseProvider` | 启动时 override（默认 new `AppDatabase`） | `:67` |
| `secureStorageProvider` | `const FlutterSecureStorage()` | `:55` |
| `driftConversationRepositoryProvider` → `conversationRepositoryProvider` | `DriftConversationRepository(appDatabaseProvider)` | `:74/80` |
| `libraryRepositoryProvider` | `LibraryRepository(db, libraryFileStore)` | `:92` |
| `studyRepositoryProvider` | `StudyRepository(db, prefs)` | `:103` |
| `memoryStoreProvider` → `memoryRepositoryProvider` | `MemoryFileStore(prefs)` | `:110/114` |
| `projectRepositoryProvider` | `ProjectRepository(db, libraryRepository, fileParser)` | `:118` |
| `generationRepositoryProvider` | `GenerationRepository(db, libraryRepository)` | `:126` |
| `fullBackupServiceProvider` | `FullBackupService(db, libraryFileStore, memoryStore, prefs, BackupJournal())` | `:133` |
| `llmProvider` | `DeepSeekReasoningGuard(UsageTrackingLlmProvider(RoutingLlmProvider(), onUsage: usageController.record))` | `:178` |
| `deepSeekBalanceClientProvider` / `longTaskGatewayClientProvider` | 独立 HTTP 客户端 | `:188/192` |
| `mcpClientProvider` → `gatewayClientProvider` | `GatewayClient(mcp)` | `:196/201` |
| `gatewayAuthServiceProvider` | `GatewayAuthService()` | `:205` |
| `memoryCandidateServiceProvider` | `MemoryCandidateService(llmProvider)` | `:209` |
| `mediaApiProvider` | `OpenAiCompatibleMediaProvider()` | `:225` |
| `contextWindowManagerProvider` / `fileParserProvider` | 纯本地对象 | `:229/233` |
| `documentServiceClientProvider` | `DocumentServiceClient(mcp)` | `:235` |
| `speechInputServiceProvider` / `mimoSpeechInputServiceProvider` / `textToSpeechServiceProvider` | `SystemSpeechInputService`；MiMo 云端 ASR；`FallbackTextToSpeechService(cloud, system)`（Web 直接用 cloud） | `:239/244/256` |
| `toolEnginePoolProvider` / `toolEngineFactoryProvider` | LRU 池（上限 4 个 `ToolEngine`） | `:310/316` |
| `appCacheServiceProvider` | `AppCacheService()`（只清理 `expert_chat_preview_*.html`） | `:324` |
| `settingsControllerProvider` | `AsyncNotifier<SettingsState>`，`build() => SettingsStorage(...).load()` | `lib/state/settings_controller.dart:1192/29/40` |
| `chatControllerProvider` | `AsyncNotifier<ChatState>` | `lib/state/chat_controller.dart:575/564` |
| `studyControllerProvider` / `memoryControllerProvider` / `characterCardsProvider` / `worldInfoProvider` | 各域 AsyncNotifier | `lib/state/study_controller.dart:18`；`memory_controller.dart:213`；`character_controller.dart:26`；`world_info_controller.dart:26` |
| `researchTerminalProvider` | `Notifier<ResearchTerminalState>` | `lib/state/research_terminal_controller.dart:129` |
| `researchModeFxProvider` | `Notifier<ResearchModeFxState>`（一次性彩虹涟漪） | `lib/state/research_mode_fx.dart:24` |

### 1.3 首帧之后（`AppShell.initState` 的 post-frame 回调，`lib/features/shell/app_shell.dart:47-59`）

1. `unawaited(SharedIntake.listen(_openShared))` — 先于 OTA，保证分享拉起的应用及时响应（`:50`）。
2. `await GenerationNotify.init()` — 只初始化、不请求运行时权限（`:52`；`lib/domain/notify/generation_notify.dart:23`）。
3. 延迟 800ms 让首帧绘制完成。
4. `await checkForUpdatesOnLaunch(context)`（`:56`；`lib/domain/update/update_ui.dart:61`）。
5. `await checkShorebirdPatchOnLaunch(context)`（`:58`；`lib/domain/update/shorebird_ui.dart:7`）。

### 1.4 错误 / 引导门（无独立 onboarding 路由）

| 门 | 触发条件 | 表现 | 位置 |
|---|---|---|---|
| 启动失败页 | prefs/DB 引导抛错 | `StartupErrorApp`：显示错误 + `RecoveryNotice` + 「生成诊断摘要」→ `SupportPage` | `lib/main.dart:78`；`lib/features/shell/startup_error_app.dart:7-52` |
| 模型未配置（空会话） | `!(settings.config.isReady)` | `_EmptyState.needsSetup` 显示「连接模型，开始使用」→ `showModelSetup` | `lib/features/chat/chat_page.dart:2554-2558/3133` |
| 模型未配置（有错误） | `AppFailure.needsConfiguration` | `RecoveryNotice.onConfigure`：`config.isReady` 则切设置页，否则打开 `ModelSetupPage` | `lib/features/chat/chat_page.dart:2352-2384`；`lib/domain/errors/app_failure.dart:29` |
| 设置读取失败 | `settingsControllerProvider` error | 设置页/工具页 `RecoveryNotice` + `ref.invalidate` 重试 | `settings_page.dart:397-406`；`tools_page.dart:117-127` |

`isReady` 定义：`apiKey.trim().isNotEmpty && baseUrl.trim().isNotEmpty` — `lib/domain/llm/llm_provider.dart:51`。

---

## 2. 导航契约

### 2.1 `ShellTab` 语义枚举（`lib/features/shell/shell_tab.dart:6`）

| 成员 | label | icon / selectedIcon | 备注 |
|---|---|---|---|
| `chat` | 会话 | `forum_outlined` / `forum` | |
| `tools` | 工具 | `extension_outlined` / 同 | 可选功能入口 |
| `terminal` | 终端 | `terminal_rounded` / `terminal` | 仅科研模式开启 |
| `study` | 学习 | `school_outlined` / `school` | 默认开启 |
| `studio` | 创作 | `menu_book_outlined` / `menu_book` | 默认开启 |
| `settings` | 设置 | `settings_outlined` / `settings` | |

| 成员 | 签名 | 说明 |
|---|---|---|
| 底栏固定集合 | `static const navigation = [ShellTab.chat, ShellTab.tools, ShellTab.settings]` — `:42` | 手机底栏与桌面 rail 只用这 3 项 |
| 内部页归属 | `ShellTab get navigationTab` — `:44` | `terminal/study/studio` 归到 `tools` |
| 可见集合 | `static List<ShellTab> visible({required bool researchModeEnabled, bool studyModeEnabled = true, bool creationModeEnabled = true})` — `:52` | 含可选页的完整集合 |
| 选择状态 | `final shellTabProvider = NotifierProvider<ShellTabController, ShellTab>(...)` — `:67`；`void set(ShellTab tab)` `:75`；`void ensureVisible(List<ShellTab> visible)` `:80` | 默认 `ShellTab.chat` |
| 打开 tab | `void openShellTab(WidgetRef ref, ShellTab tab)` — `:94` | **延后到下一帧**（避免 `PopupMenuButton.onSelected` 期间重建 `IndexedStack`）；调用方必须传 `WidgetRef` |
| 兼容别名 | `@Deprecated('Use shellTabProvider') final shellTabIndexProvider = shellTabProvider` — `:104` | |

### 2.2 壳布局与页面装配（`lib/features/shell/app_shell.dart`）

- 固定槽位顺序（永不变动）：`_stackOrder = [chat, terminal, study, studio, settings, tools]` — `:96-103`，`IndexedStack`（`:175`）保留滚动位置与草稿。
- `Widget _pageFor(ShellTab tab, {required bool researchOn, required bool studyOn, required bool creationOn, required bool desktopShell})` — `:105-124`：

| tab | widget | 参数 |
|---|---|---|
| chat | `ChatPage` | `desktopShell: desktopShell` |
| tools | `ToolsPage` | — |
| terminal | `ResearchTerminalPage` 或 `SizedBox.shrink()` | `onBack: _backToTools` |
| study | `StudyHubPage` 或 `SizedBox.shrink()` | `onBack: _backToTools` |
| studio | `StudioPage` 或 `SizedBox.shrink()` | `onBack: _backToTools` |
| settings | `SettingsPage` | `asRootTab: true` |

- 响应式：`useRail = constraints.maxWidth >= WorkspaceBreakpoints.shellRail`（840，`:173-174`）。
  - **宽屏**：`Row[ ChatWorkspaceSidebar(288px 或折叠 64px) | VerticalDivider | IndexedStack ]`（`:195-235`）；折叠态 `_CompactWorkspaceRail`（`:291`）。
  - **窄屏**：`Scaffold(body: stack, bottomNavigationBar: viewInsets.bottom > 0 ? null : NavigationBar(...))`（`:239-267`）。键盘弹出时隐藏底栏。
- 返回行为：`PopScope(canPop: selected.navigationTab == selected, onPopInvokedWithResult: (didPop, _) { if (!didPop) _backToTools(); })` — `:166-170`。即在 `terminal/study/studio` 按返回键回到 `tools`，否则正常退出。
  - `ResearchTerminalPage` 额外设置 `resizeToAvoidBottomInset: false`（`research_terminal_page.dart:576`），并由壳把底栏 `resizeToAvoidBottomInset` 对 terminal 关闭（`app_shell.dart:240`），防止键盘收起后终端高度变 0。
- 模式可见性纠偏：`ref.listen(settingsControllerProvider, ...)` 调 `ShellTab.visible(...)` 后 `ensureVisible(tabs)` — `:140-150`。
- 科研模式涟漪：`ResearchModeRippleOverlay(playing: fx.playing, origin: localOrigin, onFinished: ...)` 叠在壳最上层 — `:275-281`；`lib/features/research/research_mode_ripple.dart:6`。

### 2.3 深层页面（全部为 push 的 `MaterialPageRoute`，无命名路由）

| 页面 | 入口 | 打开方 |
|---|---|---|
| `ModelSetupPage` | `showModelSetup(context)` — `model_setup_page.dart:16` | ChatPage 空态／错误、设置页「连接模型」 |
| `ResourcesPage` | `const ResourcesPage()` | 侧栏「资料」按钮（`chat_workspace_sidebar.dart:277`）、设置→数据 |
| `ProjectsPage` / `LibraryPage` / `GenerationHistoryPage` | `ResourcesPage` 列表 | `resources_page.dart:30-45/59` |
| `ProjectDocumentPage(item:)` | 素材/项目文件 | `projects_page.dart:525`、`library_picker_sheet.dart:351`、`attachment_picker.dart:424` |
| `DirectorStorySetupPage` / `EnsembleSetupPage` | 新建菜单 | `chat_page.dart:2113/2119`、`chat_workspace_sidebar.dart:291/297`、`studio_page.dart:86/92` |
| `CharacterLibraryPage(pickForChat:)` / `CharacterEditPage(existing:)` | 创作中心角色 tab | `character_library_page.dart:326` |
| `WorldInfoPage` / `WorldInfoEditPage(existing:)` | 创作中心世界书 tab | `world_info_page.dart:164`（`editWorldInfoEntry`） |
| `StudioPage(initialTab: 2)` | 「管理世界书」 | `story_panel.dart:291` |
| `MemoryPage` | 设置→能力→长期记忆 | `memory_settings_card.dart:41` |
| `BackupPage` | 设置→数据 | `settings_page.dart:1310` |
| `SupportPage(...)` | 设置→关于 / 启动失败页 | `settings_page.dart:1405`、`startup_error_app.dart:43` |
| `ProfileEditPage(existing:)` | 设置→模型服务 | `settings_page.dart:1439` |
| `ImageViewerPage.open(context, attachment)` — `image_viewer_page.dart:25` | 点击图片 | ChatPage |
| `HtmlPreviewPage.open(...)` — `html_preview_page.dart:22` | 代码块预览 | ChatPage |
| `Study` 子页 | 学习中心各卡片 | `study_hub_page.dart:98-221`（`ReviewSessionPage`、`CourseDetailPage(courseId:)`、`TutorSetupPage()`、`CourseListPage()`、`QuizSetupPage()`、`CardLibraryPage()`、`WrongBookPage()`） |
| `_GenerationComparison` | 生图记录多选比较 | `generation_history_page.dart:53-56` |

### 2.4 跨 tab 深链与待处理状态

| 机制 | 定义 | 消费方 |
|---|---|---|
| 打开某个会话并定位消息 | `pendingJumpMessageIdProvider`（`Notifier<String?>`）— `lib/features/chat/jump_to_message.dart:5` | 侧栏搜索点「定位」→ `chat_workspace_sidebar.dart:106-119`；ChatPage `ref.listen`（`chat_page.dart:1800-1855`）按 GlobalKey 逐帧重试跳转 |
| 分享内容进入新会话 | `pendingSharedPayloadProvider`（`Notifier<SharedPayload?>`）— `lib/features/chat/pending_share.dart:7` | `AppShell._openShared` 写入（`app_shell.dart:64-70`）；ChatPage `_scheduleSharedPayload`（`chat_page.dart:978`）下一帧 `take()` 并填充输入框 |
| 从其它 tab 回到聊天 | `openShellTab(ref, ShellTab.chat)` + `chatControllerProvider.notifier.selectConversation(id)` | `study_hub_page.dart:110`、`studio_page.dart:75`、`projects_page.dart:219`、`character_library_page.dart:295` |

**背压行为**：`openShellTab` 一律 `addPostFrameCallback`，因此调用后不能立即读取 `shellTabProvider` 期望新值。

### 2.5 平台深链 / intent

| 平台 | 契约 | 位置 |
|---|---|---|
| Android 分享 | `ACTION_SEND`（`:55-64`）/ `ACTION_SEND_MULTIPLE`（`:66-75`），MIME：`text/*`、`image/*`、`application/pdf`、`application/json`、docx/xlsx/pptx | `android/app/src/main/AndroidManifest.xml:55-75` |
| Android OIDC 回调 | `com.linusu.flutter_web_auth_2.CallbackActivity`，scheme `expertchat` | `AndroidManifest.xml:78-88`；默认 redirect `expertchat://auth/callback` — `lib/data/gateway_config.dart:166` |
| Android 冷/热启动 | `SharedIntake.handle(intent)`（`onCreate` 仅 `savedInstanceState == null`；`onNewIntent`） | `MainActivity.kt:20-29`；`SharedIntake.kt:51` |
| Windows | 启动参数透传 `GetCommandLineArguments()` → `project.set_dart_entrypoint_arguments` | `windows/runner/main.cpp:38-41` |
| Linux | 同上 `fl_dart_project_set_dart_entrypoint_arguments` | `linux/runner/my_application.cc:72-73` |
| iOS / macOS | 无自定义 URL scheme、无分享扩展（`Info.plist` 无 `CFBundleURLTypes`）；OIDC 走 `flutter_web_auth_2` 内置窗口（`useWebview: true`） | `ios/Runner/Info.plist`、`macos/Runner/Info.plist`；`gateway_auth_service.dart:88-98` |

---

## 3. 公开 Widget 契约

### 3.1 根与壳

| Widget | 签名（file:line） | 说明 |
|---|---|---|
| `ExpertChatApp` | `const ExpertChatApp({super.key})` — `lib/main.dart:91` | `ConsumerStatefulWidget`；缓存 `ThemeData`，按 `settingsControllerProvider.select((s) => (s.themeMode, s.ui))` 重建 |
| `MaterialApp` 契约 | `title: 'Expert Chat'`、`locale: Locale('zh','CN')`、`supportedLocales` 仅中文、`localizationsDelegates: GlobalMaterialLocalizations.delegates`、`debugShowCheckedModeBanner: false`、`theme/darkTheme/themeMode`、`home: AppShell()` — `lib/main.dart:131-148` | 无 `routes` |
| 文本缩放 | `MaterialApp.builder` 用 `MediaQuery.copyWith(textScaler: TextScaler.linear(ui.textScale.scale))` — `lib/main.dart:140-146` | |
| `AppShell` | `const AppShell({super.key})` — `app_shell.dart:31` | `WidgetsBindingObserver`；生命周期见 §5.4 |
| `StartupErrorApp` | `const StartupErrorApp({super.key, required this.error})` — `startup_error_app.dart:8` | `final Object error` |

### 3.2 主屏幕入口

| 页面 | 签名（file:line） | 状态来源 / 关键回调 |
|---|---|---|
| `ChatPage` | `const ChatPage({super.key, this.desktopShell = false})` — `lib/features/chat/chat_page.dart:247`；`final bool desktopShell` — `:251` | `ref.watch(chatControllerProvider.select(_ChatScaffoldSlice.from))`（`:1743`）；`_ChatScaffoldSlice` 定义于 `:63`，`factory _ChatScaffoldSlice.from(AsyncValue<ChatState>)` `:99`（含 `isLoading/hasCurrent/isStreaming/error/deepThink/searchMode/imageGenMode/mode/...`） |
| `ToolsPage` | `const ToolsPage({super.key})` — `lib/features/shell/tools_page.dart:12` | `settingsControllerProvider`；`_setStudyModeEnabled` `:36`、`_setCreationModeEnabled` `:48`、`_setResearchModeEnabled` `:60` |
| `SettingsPage` | `const SettingsPage({super.key, this.asRootTab = false})` — `settings_page.dart:114`；`final bool asRootTab` — `:117` | 分类 `_SettingsCategory{model, capabilities, appearance, data}`（`:41`）；`asRootTab` 控制 `automaticallyImplyLeading`（`:392`） |
| `StudyHubPage` | `const StudyHubPage({super.key, this.onBack})` — `study_hub_page.dart:23`；`final VoidCallback? onBack` — `:24` | `studyControllerProvider`、`chatControllerProvider`、`SrsScheduler` |
| `StudioPage` | `const StudioPage({super.key, this.onBack, this.initialTab = 0, this.pickCharacter = false})` — `studio_page.dart:23`；字段 `:30/33/36` | 3 个 tab（0 开始 · 1 角色 · 2 世界书）；`pickCharacter` 时只显示角色选择 |
| `ResearchTerminalPage` | `const ResearchTerminalPage({super.key, this.onBack})` — `research_terminal_page.dart:24`；`final VoidCallback? onBack` — `:25` | `researchTerminalProvider`；`resizeToAvoidBottomInset: false`（`:576`） |

### 3.3 Chat 公开子组件（构造签名精确）

| Widget | 签名（file:line） | 回调类型 |
|---|---|---|
| `ChatComposer` | `const ChatComposer({super.key, required this.controller, required this.isStreaming, required this.deepThink, this.reasoningEffort = ReasoningEffort.high, this.supportsReasoningEffort = false, required this.searchMode, required this.imageGenMode, required this.attachments, required this.picking, required this.storyLike, this.isStudy = false, required this.directorMode, required this.canAttachImages, required this.imageGenerationConfigured, required this.imageMode, required this.longTaskMode, required this.longTaskAvailable, this.maxImageEditReferences = 1, this.documentEditAvailable = false, required this.speechBusy, required this.speechListening, required this.speechUsesCloudAsr, required this.onToggleDeepThink, this.onReasoningEffortChanged, required this.onToggleSearch, this.mcpAvailable = false, this.mcpSelectedCount = 0, this.onPickMcpServers, required this.onSetImageGenMode, required this.onToggleImageMode, required this.onToggleLongTask, required this.onPickDocuments, required this.onPickImages, required this.onPickLibrary, required this.onPaste, required this.onRemoveAttachment, required this.onToggleSpeech, this.onVoiceConversation, required this.onSend, this.onDocumentEdit, required this.onStop})` — `chat_composer.dart:11-54` | `onPaste` 为 `Future<void> Function()`；`onRemoveAttachment` 为 `ValueChanged<String>`；其余 `VoidCallback` / `ValueChanged<...>` |
| `MessageBubble` | `const MessageBubble({super.key, required this.message, required this.isStreaming, this.speakerName, this.userLabel, this.onRegenerate, this.onEdit, this.branchIndex = 0, this.branchCount = 1, this.onPrevBranch, this.onNextBranch, this.messageStyle = MessageStylePref.bubble, this.markdownStyle = MarkdownStylePref.standard, this.liveMarkdown = true, this.onSpeak, this.isSpeechLoading = false, this.isSpeaking = false, this.onRemember, this.isRemembered = false, this.selectionMode = false, this.selected = false, this.onToggleSelect, this.onStartSelect, this.onCancelLongTask, this.onRetryLongTask, this.onThinkingExpandedChanged, this.onAnswerFromResults, this.onRetryStep, this.onStopTask})` — `message_bubble.dart:37-67` | `onEdit: ValueChanged<String>?`、`onSpeak/onRemember: Future<void> Function()?`、`onRetryStep: ValueChanged<SearchActivity>?` |
| `ThinkingPanel` | `const ThinkingPanel({super.key, required this.reasoning, required this.isStreaming, this.thinkingMillis = 0, this.activities = const [], this.onExpandedChanged, this.onAnswerFromResults, this.onRetryStep, this.onStop})` — `thinking_panel.dart:10-20` | `onExpandedChanged: ValueChanged<bool>?` |
| `ChatWorkspaceSidebar` | `const ChatWorkspaceSidebar({super.key, this.onCollapse})` — `chat_workspace_sidebar.dart:66` | `onCollapse: VoidCallback?` |
| `StoryPanelBody` | `const StoryPanelBody({super.key, required this.conversationId, this.scrollController, this.embedded = false, this.onClose})` — `story_panel.dart:86-92` | `onClose: VoidCallback?` |
| `ConversationOutlinePanel` | `const ConversationOutlinePanel({super.key, required this.entries, required this.onJump, this.onClose, this.asSheet = false})` — `conversation_outline_panel.dart:8-15` | `onJump: ValueChanged<String>` |
| `ConversationHistoryList` | `const ConversationHistoryList({super.key, required this.visible, required this.currentId, required this.query, required this.searchHits, required this.renamingId, required this.renameController, required this.onCommitRename, required this.onRename, required this.onDelete, required this.onOpen})` — `conversation_history_list.dart:9-21` | `onOpen: void Function(Conversation, SearchHit)` |
| `ConversationModeFilter` | `const ConversationModeFilter({super.key, required this.selected, required this.onSelected})` — `conversation_mode_filter.dart:7-11` | `ValueChanged<ConversationMode?>` |
| `CitationsBar` | `const CitationsBar({super.key, required this.citations, required this.onTap})` — `citations_bar.dart:8` | `ValueChanged<Citation>` |
| `ContextUsageChip` | `const ContextUsageChip({super.key, required this.report, required this.inputBudget, this.compact = false})` — `context_usage_chip.dart:5-10` | 只读展示 |
| `VoiceConversationPanel` | `const VoiceConversationPanel({super.key, required this.controller})` — `voice_conversation_panel.dart:8` | `VoiceConversationController` |
| `ChatWorkModeSwitch` | `const ChatWorkModeSwitch({super.key, required this.workMode, this.onChanged})` — `chat_work_mode_switch.dart:4` | `ValueChanged<bool>?` |
| `AttachmentChip` | `const AttachmentChip({super.key, required this.attachment, this.onRemove, this.onDownload})` — `attachment_chip.dart:47-52` | |
| `ComposerToolTray` | `const ComposerToolTray({super.key, required this.imageGenerationConfigured, required this.imageMode, required this.picking, required this.searchMode, required this.imageGenMode, required this.mcpAvailable, required this.mcpSelectedCount, required this.documentEditAvailable, required this.longTaskAvailable, required this.longTaskMode, required this.onPickDocuments, required this.onPickImages, required this.onPickLibrary, required this.onToggleImageMode, required this.onToggleSearch, required this.onSetImageGenMode, required this.onPickMcpServers, required this.onDocumentEdit, required this.onToggleLongTask})` — `composer_tool_tray.dart:6-26` | |
| `ImagePickConfirmBar` | `const ImagePickConfirmBar({super.key, required this.candidates, required this.maxSelectable, required this.onChanged, required this.onCancel, required this.onConfirm})` — `image_pick_confirm_bar.dart:20-27` | `List<PendingImagePick>` |
| `StreamingGptMarkdown` | `const StreamingGptMarkdown(this.content, {super.key, this.isFinal = true, this.style, this.markdownStyle = MarkdownStylePref.standard, this.onLinkTap, this.codeBuilder, this.sourceTagBuilder})` — `streaming_markdown.dart:15-24` | |
| `PreviewableCodeBlock` | `const PreviewableCodeBlock({super.key, required this.name, required this.code, this.closed = true, this.markdownStyle = MarkdownStylePref.standard})` — `previewable_code_block.dart:10-16` | |
| `StudySessionActions` | `const StudySessionActions({super.key, required this.conversation})` — `study_session_actions.dart:15` | 学习会话上方动作条 |

### 3.4 模态 / 选择器帮助函数（返回 Future，调用方 await）

| 函数 | 签名（file:line） |
|---|---|
| `showModelSetup` | `Future<bool> showModelSetup(BuildContext context)` — `model_setup_page.dart:16` |
| `showAttachmentPicker` | `Future<AttachmentPickerResult?> showAttachmentPicker(BuildContext context, {required LibraryRepository repository, required int maxCount, required bool allowImages, required bool allowDocuments, required bool Function() isCurrent, AttachmentPickerTab initialTab = AttachmentPickerTab.recent, UploadDirectoryBrowser directoryBrowser = const UploadDirectoryBrowser()})` — `attachment_picker.dart:30-39` |
| `showLibraryPicker` | `Future<List<Attachment>?> showLibraryPicker(BuildContext context, {required LibraryRepository repository, required int maxCount, LibraryItemKind? kind})` — `library_picker_sheet.dart:10-15` |
| `showRecentPhotoPicker` | `Future<RecentPhotoPickResult?> showRecentPhotoPicker(BuildContext context, {required int maxCount})` — `recent_photo_sheet.dart:28-31` |
| `showStoryPanel` | `Future<void> showStoryPanel(BuildContext context, Conversation convo)` — `story_panel.dart:60` |
| `showSearchResultSheet` | `void showSearchResultSheet(BuildContext context, List<SearchActivityItem> items)` — `thinking_panel.dart:818` |
| `ImageViewerPage.open` | `static Future<void> open(BuildContext context, Attachment attachment)` — `image_viewer_page.dart:25` |
| `HtmlPreviewPage.open` | `static Future<void> open(...)` — `html_preview_page.dart:22` |
| `editCharacterCard` / `editWorldInfoEntry` | `Future<void> editCharacterCard(BuildContext, WidgetRef, CharacterCard?)` — `character_library_page.dart:326`；`Future<void> editWorldInfoEntry(BuildContext, WidgetRef, WorldInfoEntry?)` — `world_info_page.dart:164` |

### 3.5 状态管理模式

- **Riverpod 3**（`flutter_riverpod ^3.3.1`）：全局状态用 `AsyncNotifierProvider` / `NotifierProvider`；UI 通过 `ConsumerWidget` / `ConsumerStatefulWidget` + `ref.watch(...)` 订阅。
- **窄选择订阅**：ChatPage 用 `ref.watch(chatControllerProvider.select(_ChatScaffoldSlice.from))`（`chat_page.dart:1743`），`_ChatScaffoldSlice` 手写 `==`/`hashCode`（`:174/244`）避免流式 token 触发整页重建。
- **局部 `ChangeNotifier`**（页面内生命周期，非全局）：
  - `ChatSpeechController` — `chat_speech_controller.dart:19`，由 ChatPage 创建并 `dispose`。
  - `VoiceConversationController` — `voice_conversation_controller.dart:47`。
  - `ConversationSidebarController`（250ms 防抖搜索）— `conversation_sidebar_controller.dart:10`。
- **`setState` 管理 UI-only 状态**（面板开合、宽度、多选等）。
- **`ref.listen` 处理副作用**：会话切换（`chat_page.dart:1749`）、分享/跳转（`1794/1800`）、模式可见性（`app_shell.dart:140`）、设置字段同步（`settings_page.dart:147`，用 `ref.listenManual` + `fireImmediately`）。

### 3.6 页面级公开构造函数（其余屏幕）

| 页面 | 签名（file:line） |
|---|---|
| `ResourcesPage` | `const ResourcesPage({super.key})` — `resources_page.dart:11` |
| `LibraryPage` | `const LibraryPage({super.key})` — `resources_page.dart:70` |
| `ProjectsPage` | `const ProjectsPage({super.key})` — `projects_page.dart:14` |
| `ProjectDocumentPage` | `const ProjectDocumentPage({super.key, required this.item})` — `project_document_page.dart:12` |
| `GenerationHistoryPage` | `const GenerationHistoryPage({super.key})` — `generation_history_page.dart:14` |
| `MemoryPage` | `const MemoryPage({super.key})` — `memory_page.dart:14` |
| `MemoryCandidateReviewSheet` | `const MemoryCandidateReviewSheet({super.key, required this.candidates})` — `memory_candidate_review_sheet.dart:10` |
| `MemoryImportReviewSheet` | `const MemoryImportReviewSheet({super.key, required this.plan})` — `memory_import_review_sheet.dart:9` |
| `ModelSetupPage` | `const ModelSetupPage({super.key})` — `model_setup_page.dart:23` |
| `BackupPage` | `const BackupPage({super.key})` — `backup_page.dart:17` |
| `SupportPage` | `const SupportPage({super.key, this.initialError, this.readCounts, this.readInfo = DiagnosticInfo.load, this.openFeedback})` — `support_page.dart:11-17` |
| `ProfileEditPage` | `const ProfileEditPage({super.key, this.existing})` — `model_settings_widgets.dart:602` |
| `CharacterLibraryPage` | `const CharacterLibraryPage({super.key, this.pickForChat = false})` — `character_library_page.dart:15` |
| `CharacterEditPage` | `const CharacterEditPage({super.key, this.existing})` — `character_library_page.dart:340` |
| `DirectorStorySetupPage` | `const DirectorStorySetupPage({super.key})` — `director_story_setup_page.dart:25` |
| `EnsembleSetupPage` | `const EnsembleSetupPage({super.key})` — `ensemble_setup_page.dart:11` |
| `WorldInfoPage` / `WorldInfoEditPage` | `const WorldInfoPage({super.key})` — `world_info_page.dart:12`；`const WorldInfoEditPage({super.key, this.existing})` — `:178` |
| `CardLibraryPage` | `const CardLibraryPage({super.key})` — `card_library_page.dart:9` |
| `CourseListPage` | `const CourseListPage({super.key})` — `course_list_page.dart:16` |
| `CourseDetailPage` | `const CourseDetailPage({super.key, required this.courseId})` — `course_detail_page.dart:12` |
| `CourseNodePlayerPage` | `const CourseNodePlayerPage({super.key, required this.courseId, required this.nodeId})` — `course_node_player_page.dart:11-15` |
| `QuizSetupPage` | `const QuizSetupPage({super.key, this.initialTopic = '', this.initialCount = 5, this.initialCourseId, this.initialNodeId})` — `quiz_setup_page.dart:12-18` |
| `QuizPlayerPage` | `const QuizPlayerPage({super.key, required this.topic, required this.items, this.wrongItemId})` — `quiz_player_page.dart:10-15` |
| `ReviewSessionPage` | `const ReviewSessionPage({super.key})` — `review_session_page.dart:11` |
| `TutorSetupPage` | `const TutorSetupPage({super.key, this.initialTopic = '', this.courseId, this.nodeId})` — `tutor_setup_page.dart:12-17` |
| `WrongBookPage` | `const WrongBookPage({super.key})` — `wrong_book_page.dart:11` |
| `HtmlPreviewPage` | `const HtmlPreviewPage({super.key, required this.snippets, this.initialIndex = 0, this.surfaceBuilder})` — `html_preview_page.dart:12-17` |
| `ImageViewerPage` | `const ImageViewerPage({super.key, required this.attachment})` — `image_viewer_page.dart:21` |
| `LibraryBrowser` | `const LibraryBrowser({super.key, this.manageOnly = false, required this.repository, required this.maxCount, this.initialKind})` — `library_picker_sheet.dart:32-38` |
| `AttachmentPicker` | `const AttachmentPicker({super.key, required this.repository, required this.maxCount, required this.allowImages, required this.allowDocuments, required this.isCurrent, this.initialTab = AttachmentPickerTab.recent, this.directoryBrowser = const UploadDirectoryBrowser()})` — `attachment_picker.dart:82-91` |
| `LibraryImagePreview` | `const LibraryImagePreview({super.key, required this.itemId, this.expectedHash, this.fit = BoxFit.contain, this.height = 220, this.cacheWidth = 600, this.missingText = '图片不可用', this.zoom = false, this.repository})` — `library_image_preview.dart:14-24` |
| `ResearchModeRippleOverlay` | `const ResearchModeRippleOverlay({super.key, required this.playing, required this.onFinished, this.origin})` — `research_mode_ripple.dart:7-12` |
| `RecoveryNotice` | `const RecoveryNotice({super.key, required this.error, this.title, this.guidance, this.onRetry, this.retryLabel = '重试', this.onConfigure, this.secrets = const []})` — `recovery_notice.dart:9-18` |
| `SettingsSectionTitle` / `SettingsPrefRow` | `const SettingsSectionTitle(this.text, {super.key})` — `settings_primitives.dart:28`；`const SettingsPrefRow({super.key, required this.label, required this.child})` — `:4` |
| `MemorySettingsCard` / `AboutUpdateTile` / `ChatSkillsEditor` | `const MemorySettingsCard({super.key, required this.enabled, required this.onEnabledChanged})` — `memory_settings_card.dart:8-12`；`const AboutUpdateTile({super.key})` — `about_update_tile.dart:10`；`const ChatSkillsEditor({super.key, required this.catalog, required this.onChanged})` — `chat_skills_editor.dart:8-12` |

---

## 4. 壳级服务

### 4.1 主题（`lib/core/theme.dart`）

| API | 签名（file:line） |
|---|---|
| `AppMetrics` | `class AppMetrics extends ThemeExtension<AppMetrics>` — `:7`；字段 `radiusMd/radiusLg/bubbleMain/bubbleTail/chatSurface`；`factory AppMetrics.fromPrefs(UiPrefs ui)` — `:22`；`BorderRadius get bubbleUser/bubbleAssistant` — `:30/37` |
| `AppTheme.light/dark` | `static ThemeData light([UiPrefs ui = const UiPrefs()])` — `:324`；`static ThemeData dark(...)` — `:327` |
| 调色板 | `_Palette.of(ColorThemePref)` 覆盖 14 套主题（`minimal` 默认、`inkTeal`、`ocean`、`forest`、`rose`、`violet`、`amber`、`slate`、`nord`、`primer`、`stripe`、`graphite`、`clay`、`solar`）— `:104-308`；枚举定义 `lib/data/ui_prefs.dart:139` |
| 字体 | 全局 `fontFamily: 'NotoSansSC'`（`:379`），CJK 回退链 `_cjkFallback`（`:313-322`） |
| 扩展 | `extensions: [metrics]` — `:383`；`ChatSurfacePref` 背景：`static BoxDecoration surfaceDecoration(BuildContext context)` — `:564` |
| 视觉密度 | `ExpertChatApp` 依 `UiPrefs.density` 映射 `VisualDensity`（`lib/main.dart:113-117`），再 `.copyWith(visualDensity:)` |
| 主题来源 | `settingsControllerProvider` → `SettingsState.themeMode`（默认 `ThemeMode.system`，`settings_state.dart:36`）+ `UiPrefs`（`settings_state.dart:51`；定义 `ui_prefs.dart:322`） |
| 模式色 | `ModeStyle.color/icon/label/longLabel` — `core/mode_style.dart:14/21/33/40` |

### 4.2 本地化

- 仅中文：`Locale('zh','CN')`，`supportedLocales` 单元素，`GlobalMaterialLocalizations.delegates`（`lib/main.dart:133-135`；`startup_error_app.dart:15-17`）。
- 无 `intl`/ARB 资源；所有文案硬编码中文，无 `lib/l10n/` 目录。

### 4.3 键盘快捷键

| 快捷方式 | 行为 | 位置 |
|---|---|---|
| `Ctrl+N` / `Cmd+N` | `controller.newConversation` | `chat_page.dart:1859-1860` |
| `Ctrl+V` / `Cmd+V` | `_handleComposerPaste`（走附件摄取而非纯文本粘贴） | `chat_page.dart:1863-1866`；`:882` |
| `Enter`（输入框内，非 IME 组字、非流式/语音中） | 发送 `onSendViaWidget()` | `chat_composer.dart:185-192` |
| 硬件 `Ctrl/Cmd+V`（Composer `HardwareKeyboard` handler） | 拦截并转 `onPaste`；排除 Alt 组合与 IME composing | `chat_composer.dart:123-136` |
| 研究终端 | 由 xterm `TerminalView` + `TerminalInputGuard` 处理原始控制序列（Ctrl+C/Ctrl+\/Ctrl+Z/Ctrl+S） | `research_terminal_page.dart:515`；`lib/domain/research/terminal_input_guard.dart:8` |

### 4.4 生命周期 / 后台保持

| 事件 | 行为 | 位置 |
|---|---|---|
| `AppShell.didChangeAppLifecycleState` | `paused/hidden/detached` → 后台；`GenerationNotify.setAppBackground` + `chatController.reportAppBackground`；`resumed` → `resumePendingApkInstall()` | `app_shell.dart:80-92` |
| `ChatPage.didChangeAppLifecycleState` | 语音/朗读控制器挂起 | `chat_page.dart:494` |
| `ResearchTerminalPage.didChangeMetrics` | 键盘开合后强制重建，避免终端高度 0 | `research_terminal_page.dart:57-66` |
| 生成开始/结束 | `GenerationNotify.onGenerationStart()`（`:334`）/ `onGenerationEnd(...)`（`chat/generation.dart:269/429/627`） | `lib/domain/notify/generation_notify.dart:60/76` |

### 4.5 窗口尺寸

| 平台 | 初始窗口 | 位置 |
|---|---|---|
| Windows | `Point(10,10)` + `Size(1280,720)`，标题 “Expert Chat”；PerMonitorV2 DPI | `windows/runner/main.cpp:44-46`；`runner.exe.manifest` |
| Linux | `gtk_window_set_default_size(window, 1280, 720)` | `linux/runner/my_application.cc:69` |
| macOS | 使用 storyboard 默认 frame | `macos/Runner/MainFlutterWindow.swift:9` |
| Windows 打包 | 安装前缀强制为构建输出目录（不用 Program Files） | `windows/CMakeLists.txt:65/71/76` |

### 4.6 日志 / 诊断 / 崩溃

- 无全局 `FlutterError.onError` / `runZonedGuarded` / `ErrorWidget.builder` 覆盖；启动异常只在 `main` 内 `debugPrint` 后展示 `StartupErrorApp`（`lib/main.dart:80`）。
- 诊断摘要：`DiagnosticReport`（`lib/domain/support/diagnostic_report.dart`）；`DiagnosticInfo.load()` — `:18`；`String toText()` — `:59`；`readDiagnosticCounts(AppDatabase)` — `:87`。
- 可选、有界的 trace：`DiagnosticTrace`（`lib/domain/support/diagnostic_trace.dart:9`），仅记录 `DiagnosticOperation{generation, toolBatch}` 与阶段，不含文本/URL/凭证。
- 错误分类与脱敏：`AppFailure.from(error, {secrets})`、`FailureKind`、`needsConfiguration` — `lib/domain/errors/app_failure.dart:5/22/29`。
- 平台崩溃规避：Windows 语义树默认关闭（见 §1.1）；记录见 `docs/WINDOWS-ACCESSIBILITY.md`。

---

## 5. 平台集成点

### 5.1 MethodChannel 一览

| 通道 | Dart 端 | 原生端 | 方法 |
|---|---|---|---|
| `expert_chat/share` | `SharedIntake.channel` — `lib/domain/share/shared_intake.dart:69` | `SharedIntake.kt:33` | Dart→native `takeShare`；native→Dart 信号 `shareAvailable`（`:90`） |
| `expert_chat/generation` | `GenerationKeepAlive._channel` — `lib/domain/notify/generation_keep_alive.dart:8` | `MainActivity.kt:39-61` | `start` → 前台 `GenerationService`；`stop` |
| `expert_chat/install` | `InstallApk._channel` — `lib/domain/update/install_apk.dart:8` | `MainActivity.kt:62-94` | `installApk{path}`、`canRequestPackageInstalls`、`openUnknownAppSources`、`primaryAbi` |
| `expert_chat/upload_directory` | `_channel` — `lib/domain/tools/upload_directory_io.dart:12` | `UploadDirectory.kt:30`（`MainActivity.kt:33` 挂载） | `choose`、`restore`、`list`、`read`（`UploadDirectory.kt:34-86`） |

非 Android 分支：`SharedIntake.isSupported` 只认 Android（`shared_intake.dart:71`）；keep-alive 非 Android 走 `WakelockPlus.toggle`（`generation_keep_alive.dart:22`）；上传目录非 Android 走 `file_picker` + SharedPreferences（`upload_directory_io.dart:48-60`）。

### 5.2 `SharedPayload` 契约（`lib/domain/share/shared_intake.dart:20`）

```dart
const SharedPayload({this.text = '', this.files = const [], this.tooLarge = 0, this.tooMany = 0, this.unreadable = 0});
factory SharedPayload.fromMap(Map<Object?, Object?> map);   // :29
int get skipped;  bool get isEmpty;                        // :57/59
```

`SharedFile{path, name, size?}` — `:7`。原生复制上限：8 个文件、单个 10 MB（`SharedIntake.kt:215-216`），与 `AttachmentIngestor` 对齐。

### 5.3 Android Manifest 契约（`android/app/src/main/AndroidManifest.xml`）

| 项 | 值 | 行 |
|---|---|---|
| 权限 | `INTERNET`、`RECORD_AUDIO`、`POST_NOTIFICATIONS`、`WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_DATA_SYNC`、`REQUEST_INSTALL_PACKAGES`、`READ_MEDIA_IMAGES`、`READ_EXTERNAL_STORAGE(maxSdk=32)` | `:5-19` |
| `allowBackup` / `fullBackupContent` | `false` / `false` | `:25-26` |
| `GenerationService` | `exported=false`、`stopWithTask=true`、`foregroundServiceType="dataSync"` | `:27-31` |
| `MainActivity` | `exported=true`、`launchMode=singleTop`、`taskAffinity=""`、`windowSoftInputMode=adjustResize` | `:32-40` |
| 分享 intent-filter | `SEND` / `SEND_MULTIPLE` + 7 类 MIME | `:55-75` |
| OIDC `CallbackActivity` | scheme `expertchat` | `:78-88` |
| `FileProvider` | authority `${applicationId}.fileprovider`，paths `xml/file_paths.xml`（cache/files） | `:94-101` |
| `<queries>` | `PROCESS_TEXT`（`:111`）、`RecognitionService`（`:116`）、`TTS_SERVICE`（`:120`）、APK `VIEW`（`:125`） | `:109-127` |
| applicationId / namespace | `com.wweiyi.expert_chat`；release 缺 `key.properties` 时 fail-closed | `android/app/build.gradle.kts:27/41` |

`GenerationService` 细节：通知渠道 `generation_active`（`:105`）、通知 id `200001`（`:107`）、PARTIAL_WAKE_LOCK 上限 6 小时（`:65`）、`START_NOT_STICKY`（`:74`）。

### 5.4 通知 / 后台保活

| API | 签名（file:line） |
|---|---|
| `GenerationNotify.init()` | `static Future<void> init()` — `generation_notify.dart:23`；图标 `@drawable/ic_stat_notify` |
| `setAppBackground` | `static void setAppBackground(bool value)` — `:56` |
| 开始/结束 | `static Future<void> onGenerationStart()` — `:60`；`static Future<void> onGenerationEnd({required bool success, required String conversationTitle, String? preview, bool cancelled = false})` — `:76` |
| 完成通知 | 渠道 `generation`、`Importance.high`（`:106-118`），仅后台且成功/失败时发出 |

### 5.5 其它平台契约

| 平台 | 契约 | 位置 |
|---|---|---|
| iOS | `NSMicrophoneUsageDescription`、`NSSpeechRecognitionUsageDescription`；`SceneDelegate` 空实现；无 URL scheme / 分享扩展 | `ios/Runner/Info.plist`；`ios/Runner/SceneDelegate.swift` |
| macOS | sandbox + `device.audio-input` + `files.user-selected.read-write` + `network.client/server`；`NSPrincipalClass=NSApplication`；关闭最后一个窗口即退出 | `macos/Runner/*.entitlements`；`AppDelegate.swift:5-7` |
| Windows | 单实例：`Local\com.wweiyi.expert_chat.single-instance.v1` 互斥体 + `com.wweiyi.expert_chat.main-window.v1` 窗口属性 + 激活消息；已有实例则恢复并前置；启动中则提示后退出 | `windows/runner/single_instance.cpp:4/31-35/76-112`；`main.cpp:8-22`；`CMakeLists.txt:12` |
| Windows 构建 | `install(TARGETS ...)` 落到 `BUILD_BUNDLE_DIR`；`CMAKE_INSTALL_PREFIX` 强制为构建输出目录 | `windows/CMakeLists.txt:65/71/76` |
| Linux | `APPLICATION_ID=com.wweiyi.expert_chat`；GTK header bar；启动参数透传 | `linux/CMakeLists.txt:10`；`my_application.cc:44-73` |
| Web | `manifest.json`（standalone、`orientation: portrait-primary`）；`index.html` 直载 `flutter_bootstrap.js`；不支持 share/SSH/本地安装 | `web/manifest.json`；`web/index.html:45`；`research_terminal_page.dart:536-541` |
| OTA | 整包 GitHub 更新（Android APK / Windows zip）；Shorebird Dart 补丁（`shorebird.yaml` `app_id`） | `update_ui.dart:28/61/210/371`；`shorebird_ui.dart:7/33`；`shorebird_patch.dart:7` |

### 5.6 HTML 本地预览（平台差异）

| 目标 | 行为 | 位置 |
|---|---|---|
| 原生（非 Android） | 写临时文件 `expert_chat_preview_<sha256>.html` → 外部浏览器打开 | `html_preview_launcher_io.dart:13-32` |
| Android（兜底路径） | 直接抛 `StateError`（`FileUriExposed`/Binder 限制），提示“复制源码” | 同上 `:18-24` |
| Web | `Blob` URL + `pagehide/unload` 时 revoke（`PreviewUrlPolicy`） | `html_preview_launcher_web.dart:16-52`；`html_preview_launcher_policy.dart` |
| 内嵌预览 | Windows 用 WebView2（缺失时提示浏览器预览）；移动用 `WebViewController`；Web 用 sandbox `iframe`（`allow-scripts`, `no-referrer`） | `local_html_surface_native.dart:10-40`；`local_html_surface_web.dart:7-24` |

---

## 6. Prompt / 模板加载

### 6.1 结论：应用内**不**从文件加载模板

- `docs/prompts/` 只有一个文件：`docs/prompts/grok-m7-research-mode.md`，是给外部实现者的**需求文档**（M7 科研模式规格），任何 Dart/脚本都未引用（全仓 grep `docs/prompts` 无结果）。
- `pubspec.yaml` 的 `flutter.assets` 只声明 `shorebird.yaml` 与 `assets/tts_voices/`（`pubspec.yaml:153-157`）；字体只用 `assets/fonts/NotoSansSC.ttf`（`:149-152`）。
- 因此所有提示词都是**编译进代码的 Dart 常量或运行时拼装**（`StringBuffer`），没有模板文件、没有 `rootBundle.loadString` 的提示词加载器。

### 6.2 提示词的实际来源（按功能）

| 功能 | 提示词来源 | 位置 |
|---|---|---|
| 普通对话（chat presets） | `ChatSkillCatalog.factory({String generalPrompt = ''})` 内联 7 个 built-in skill：`general`（可由旧 `systemPrompt` 覆盖）、`writing`、`code`、`translate`、`summarize`、`image-prompt`；`ChatSkillCatalog.decode(String? raw, {String legacySystemPrompt = ''})` 负责迁移 | `lib/data/chat_skill.dart:110/124/133/146/156/167/177/192` |
| 技能路由 | `ChatSkillRouter.route(...)` 让模型在 skill 间选择；`chatPresetPrompt({required ConversationMode mode, required ChatSkillRoute? route, required String fallbackPrompt})` — `chat_skill_router.dart:16`；`fallbackPrompt: settings.systemPrompt` 传入 — `lib/state/chat/generation.dart:591` | `lib/domain/chat/chat_skill_router.dart:50/146` |
| 请求组装 | `RequestContextBuilder.prepare({required Conversation conversation, required String assistantId, required ContextPrefs contextPrefs, bool nativeVision = false, bool imageToolAvailable = false, RequestContextNotes notes = const RequestContextNotes(), ChatSkillRoute? chatRoute, String fallbackPrompt = '', String studySystemPrompt = '', StoryRequestContext story = const StoryRequestContext()})` — `request_context_builder.dart:79-93` | 非 chat 模式下 `chatPresetPrompt` 返回 `''`（`chat_skill_router.dart:21`） |
| 工具提示 | `ClientToolPrompt.build({required String dateLine, required SearchMode searchMode, required ImageGenMode imageGenMode, ...})` — `lib/domain/chat/client_tool_prompt.dart:8` | 纯函数拼装 |
| 故事 / 角色扮演 | `StoryPromptAssembler.buildSystemPrefix({required String globalSystemPrompt, CharacterCard? character, List<CharacterCard> cast = const [], CharacterCard? speakingAs, required List<WorldInfoEntry> worldInfoPool, required Conversation conversation, required List<ChatMessage> historyPath, bool advancePlot = false, bool ensembleTurn = false, bool directorMode = false, StoryGenerationIntent? intent})` — `story_prompt_assembler.dart:79-92`；虚构写作契约常量 `_fictionWritingContract` — `:60` | 世界书/角色卡注入 |
| 故事 AI 辅助 | `const systemPrompt = '''...'''`（角色卡生成）— `lib/domain/story/story_ai_assist.dart:44` | |
| 学习 / 导师 | `StudyPromptAssembler.tutorSystem({required TutorStyle style, required String topic, String? nodeTitle, String? courseTitle, String notes = ''})` — `lib/domain/study/study_prompt_assembler.dart:10`；`quizGenerateUserPrompt(...)` — `:95`；`cardsFromContextUserPrompt(...)` — `:152`；会话元数据编解码 `encodeSessionNote` — `:167` | 由 `studyControllerProvider` 持有 `const StudyPromptAssembler()`（`study_controller.dart:23`） |
| 长期记忆候选 | `MemoryCandidateService._systemPrompt` — `lib/domain/memory/memory_candidate_service.dart:146` | |
| 科研命令建议 | `ResearchCopilotService.systemPrompt` — `lib/domain/research/research_copilot_service.dart:92` | |
| 生图提示优化 | `ImagePromptOptimizer.systemPrompt` — `lib/domain/media/image_prompt_optimizer.dart:57` | |

### 6.3 用户可编辑的“预设提示词”

- 设置 → 模型 → 「预设提示词」：`ChatSkillsEditor(catalog, onChanged)`（`settings_page.dart:733-746`；`chat_skills_editor.dart:8`）。
- 持久化键：`kSettingsSystemPrompt = 'systemPrompt'`（`settings_storage_keys.dart:15`）、`kSettingsChatSkills = 'chatSkills'`（`:16`）；读取迁移在 `lib/data/settings_storage.dart:242-244`，写入在 `settings_controller.dart:504-511`。

---

## 7. 值得注意的耦合 / 歧义（事实汇总）

1. **底栏集合 ≠ 可见集合**：`ShellTab.navigation` 只含 `chat/tools/settings`（`shell_tab.dart:42`），`AppShell` 也只用它渲染 `NavigationBar`/rail（`app_shell.dart:135`）；`ShellTab.visible(...)` 只在 `ensureVisible` 校验时使用（`:144`）。因此 `terminal/study/studio` 只能经「工具」页进入，开关关闭后对应槽位虽在 `_stackOrder` 中但渲染 `SizedBox.shrink()`。
2. **`openShellTab` 异步生效**：内部 `addPostFrameCallback`（`shell_tab.dart:96`）；任何“调用后立即断言已切页”的代码会失败。多处调用点因此再 `Navigator.pop`（如 `settings_page.dart:1281-1285`）。
3. **`SettingsPage` 既有 root 又有 push 两种用法**：root 时 `asRootTab: true` 隐藏返回箭头（`:392`），从其它页面 push 时 `asRootTab` 默认 false。
4. **`StudioPage` 的 `pickCharacter` 与 `onBack` 组合**：`pickCharacter` 时忽略 `initialTab` 且不创建 `TabController`（`studio_page.dart:47-54`），显示单独的「选择角色开聊」Scaffold（`:97-110`）。
5. **`ChatPage.desktopShell` 双重来源**：壳按 `useRail`（≥840）决定；`ChatPage` 用它区分「宿主侧栏」与「自带侧栏/drawer」（`chat_page.dart:1872`）。抽屉与双栏历史都复用同一 `ChatWorkspaceSidebar`（`:2790-2796`、`:1872-1890`）。
6. **无全局错误处理器**：未注册 `FlutterError.onError` / `PlatformDispatcher.onError`，异步错误只落在各自的 `RecoveryNotice`/SnackBar 路径；崩溃信息依赖平台日志与 `DiagnosticReport`。
7. **`docs/prompts/` 与运行时无关**：目录内只有 M7 需求文档，仓库不存在提示词模板加载管线（§6.1）。
8. **Android 分享是唯一原生 intent 入口**：iOS/macOS 无 Share Extension / URL scheme；OIDC 依赖 `flutter_web_auth_2` 的内部 WebView 与 `expertchat` scheme（`AndroidManifest.xml:86`）。
9. **`shellTabIndexProvider` 是 Deprecated 别名**（`shell_tab.dart:104`），仍指向 `shellTabProvider`；新增代码应直接用 `shellTabProvider`。
10. **`ExpertChatApp` 用可变字段缓存主题**（`_lightTheme/_darkTheme/_themeUi/_themeDensity`，`lib/main.dart:98-129`），只有 `colorTheme/cornerStyle/chatSurface/density` 变化才重建 `ThemeData`；`textScale` 不走重建而走 `MaterialApp.builder`（`:140-146`）。
