# UI 重塑 · 实现记录

> 对应设计稿：`docs/design/chat-ui-redesign.html`
> 分支：`fix/post-rollback-bugs` · 2026-11-14

本次把设计稿中的**令牌层、输入区、思考链、滚动条**落到 Flutter。其余页面沿用现有组件——设计稿已确认它们不需要新的布局语言。

---

## 0. 第二轮：按设计稿逐项对齐（2026-11-14 晚）

第一轮只做了令牌与几个新组件，**侧栏、顶栏、空态、滚动轨仍然是旧样式**。对照原型 CSS 逐条量过之后，这一轮补齐了外壳：

| # | 位置 | 原型 | 改前 | 现在 |
|---|---|---|---|---|
| 1 | 侧栏宽度 | 208 / 折叠 56 | 288 / 64（`app_shell.dart` 写死，没用令牌） | 208 / 56（走 `WorkspacePaneDefaults`） |
| 2 | 新会话按钮 | 白底 + 1px 描边 + 圆角 9 | 品牌蓝实心 FilledButton | `_NewChatButton`，白底描边 |
| 3 | 会话行 | 单行 12.5px，7 圆角，图标 15px | 30px 色块 + 标题 + 预览两行，圆角 11 | 单行 + 15px 图标，60→40px 行高 |
| 4 | 会话分组 | 今天 / 昨天 / 更早 | 无 | `conversation_groups.dart` |
| 5 | 行内菜单 | 悬停出现 | 常驻 48px `PopupMenuButton` | `MenuAnchor` 28px，悬停淡入 |
| 6 | 搜索框 | 描边描线，非填充 | 灰底填充 | `fillColor: surface` + 1px 描边 |
| 7 | 顶栏标题 | 13.5 / w500，副标题在下 | 16 / w700，chip 在右 | `titleTextStyle` 覆盖 + 副行 |
| 8 | 输入区底色 | `--app-bg` 白 | `surfaceContainer` 灰 | `surface` 白 |
| 9 | 输入区阴影 | 2px/10px 两层极轻 | blur 24 偏移 10 | 2px+10px，alpha .04/.02 |
| 10 | 输入区宽度 | 720 | 900 | 720 |
| 11 | 动作按钮间距 | 3px | 24px（12×2） | 3px（靠 44px 热区自带留白） |
| 12 | 消息列宽 | 720 | 800 | 720（`ContentWidthPref.regular`） |
| 13 | 开关选中底 | `#EEF1FF` | `primaryContainer` 75% | `ChatPalette.brandSoft` |
| 14 | 滚动轨 | 14px 宽，top 18 / bottom 20 | 10px，8 / 10 | 14px，18 / 20 |
| 15 | 空态 | 「今天想聊点什么？」+ 4 入口 | 「开始一段对话」单卡片 | 标题 + 继续最近会话 / 照片 / 语音 / 项目 |

### 空态的实现取舍

原型 01 屏列了四个入口，其中「继续最近会话」需要真实数据。实现里它取 `state.conversations` 中排除当前会话、且有消息的最近一条；没有就不画这张卡。语音入口在 Web 上隐藏（`kIsWeb`），和 `onVoiceConversation` 的既有约定一致。未配置模型时仍走原来的连接卡分支，因为那是唯一的下一步动作。

### 会话分组的边界

`groupConversations` 把**未来时间戳**归到「今天」而不是丢掉——设备时钟和同步行偏移时，用户不能看到会话凭空消失。这条有测试守着。

### 行高为什么是 40 而不是原型的 31

原型 `.side .item` 是纯文字行（6+19+6）。Flutter 版本要同时容纳 15px 模式图标和行尾菜单，`MenuAnchor` 的下限是 28px。压到 40 是在「保持单行密度」和「菜单可点」之间的取舍；继续压会让菜单掉到 28 以下，违反 44px 命中区那条。

---

## 0.5 第三轮：把原型渲染出来做像素对照

前两轮我都是**读 CSS 推断**，然后声称「对上了」。用户两次说仍然不一样。这一轮换了方法：用 headless Chrome + CDP 把 `#s3 .frame` 按浅色主题截成 PNG，再用 widget test 把真实的 `ChatPage` 按同样的 898×640 逻辑尺寸渲染成 PNG，两张并排看。

### 方法上的两个坑

1. **`physicalSize` 是设备像素**。我写 `Size(898, 640)` 配 `dpr: 2`，实际逻辑宽度是 **449** —— 一直在手机宽度下比较桌面布局。正确值是 `Size(1796, 1280)`。第一张「输入区被挤扁」的截图就是这个错误造成的。
2. **headless Chrome 默认深色**。`data-theme` 属性不生效，页面用的是 `prefers-color-scheme`；必须走 `Emulation.setEmulatedMedia`。第一张原型图是深色的，拿它和浅色的 Flutter 比毫无意义。

### 找到并修掉的真实差异

| # | 原型 | 改前 | 现在 |
|---|---|---|---|
| 1 | 用户消息 = 中性灰块 `#F3F4F6`，深色文字 | **品牌色渐变气泡** + `onPrimary` 白字 + 品牌色阴影 | `surfaceContainerHighest`，`onSurface` 文字 14/1.65 |
| 2 | 助手消息 = **纯正文**，无气泡无边框无阴影 | 灰底 + 1px 描边 + blur 18 阴影的卡片 | 无装饰，仅留上下间距 |
| 3 | 思考链标题 | `已思考 (用时 12 秒)` 括号式 | `已思考 · 用时 12 秒` 中点式 |
| 4 | 标题居中 + 模式图标紧随 | 图标钉在左边缘，把标题整体推偏 | `MainAxisAlignment.center`，`Flexible` 保留固有宽度 |

第 1、2 条是「整体看着不像」的主因——它们决定了对话页的第一观感，而前两轮完全没碰过 `message_bubble.dart` 的这两处。

### 仍然不一致、且我判断不该硬改的

| 位置 | 原型 | 实现 | 为什么不改 |
|---|---|---|---|
| 顶栏副标题 | 「3 个分支 · 已同步」 | 「对话\|任务」分段条 | 分段条是有测试守护的交互控件；换成静态副标题会丢掉切换工作模式的入口 |
| 顶栏右侧 | 只有一个「+」 | 上下文预算 + 侧栏 + 大纲 + 新建 | 原型不展示这些功能，不代表它们应该被删 |
| 消息操作行 | 悬停出现 | 悬停出现（桌面） | 实现是对的；截图里常显是因为测试环境 platform 默认 android，被判为触摸平台 |
| 模式图标 | 可辨识图形 | 截图中为色块 | 测试环境缺 Material Symbols 字形，真机正常 |

这四处需要产品决策，不是样式问题。

---

## 0.6 第四轮：按 §07 / §08 的成文规则补齐

前几轮只对了颜色和尺寸，§07（答复与引用）、§08（响应式）里那些**写成规则**的要求一直没逐条核过。这一轮按条目过。

| 规则 | 出处 | 改前 | 现在 |
|---|---|---|---|
| 用户气泡右下角固定 5 | §07 排版 | 跟随 `bubbleTail`（4/6/10，随圆角偏好变） | 固定 `radiusCitation` = 5 |
| 错误提示：与正文同宽 + 左侧 2px 警示线，不弹全屏 | §07 错误 | `errorContainer` 红底 + 16 圆角卡片 | 无填充，仅左 2px 竖线，字号降到 13 |
| 引用角标可 Tab 到达 | §07 引用 | `GestureDetector`，键盘不可达 | `FocusableActionDetector` + `ActivateIntent`，聚焦时描边 |
| 600–840 来源用右侧抽屉覆盖 | §08 表格 | < 840 一律底部面板 | 新增 `showSourceDrawer`，`showSourcesForWidth` 按宽度分派 |
| 底部导航用面板色 | §02 | `surfaceContainer` 96% 叠层 | 纯 `surfaceContainer` |

### 引用角标的可访问性

这是这轮唯一**功能性**缺口，不只是观感：`GestureDetector` 不进焦点树，键盘用户无法打开任何引用。改成 `FocusableActionDetector` 后：

- Tab 依次落到每个角标
- Enter / Space 走同一条 `ActivateIntent`
- 聚焦时画 1px 品牌色描边（原来没有任何焦点反馈）

`test/message_bubble_test.dart` 新增一条用例守这个行为。写测试时踩了一次坑：角标只在正文含 `[n]` 且与 `citations.index` 对上时才渲染，否则消息走的是旧的「来源 · 1」栏——第一版测试用纯文本，于是 `findsWidgets` 找不到任何 `FocusableActionDetector`。

### 仍然没做的两条

| 规则 | 出处 | 现状 | 原因 |
|---|---|---|---|
| 手机端会话页隐藏底部导航（抽屉即导航） | §08 底栏 | 一直显示 | 改变导航结构，两个入口并存还是只留抽屉，需要你定 |
| 思考链 / 工具行字号不跟随 `TextScalePref` | §08 字号 | 跟随 | 现状是大字号下时间线会挤成多行；要做需要单独 clamp |

第二条我倾向按设计做（固定 13），但它会影响无障碍设置，先不动。

---

## 0.7 第五轮：§08 底栏 + 抽屉补全

上一轮留下的「手机端隐藏底栏」动手前必须先解决一个前置问题：**抽屉当时并不是完整的导航**，只有「记忆」和「设置」两项，而且「记忆」两个都指向设置页。直接隐藏底栏会让用户困在会话页。

### 顺序：先补抽屉，再撤底栏

| 改动 | 文件 | 说明 |
|---|---|---|
| 抽屉补齐「工具」入口 | `chat_workspace_sidebar.dart` | `ShellTab.tools` 原本只能从底栏进 |
| 「记忆」改为打开 `MemoryPage` | 同上 | 原来和「设置」指向同一页，是死链 |
| 会话页隐藏底栏 | `app_shell.dart` | `selected.navigationTab == ShellTab.chat` 时不渲染 `NavigationBar` |
| 抽屉按钮覆盖所有单栏布局 | `chat_page.dart` | 原来只在 `desktopShell` 下提供 |

### 一个静默失效的 bug

`leading` 里的 `onPressed` 原来写的是 `Scaffold.of(context).openDrawer()`，`context` 来自 `build` 作用域。在单栏布局下它解析到的是 **AppShell 外层的 Scaffold**，而抽屉挂在 ChatPage 自己的 Scaffold 上，于是点击既不报错也不开抽屉。

改用 `Builder` 拿 AppBar 内的上下文：

```dart
leading: Builder(
  builder: (barContext) => IconButton(
    onPressed: () => Scaffold.of(barContext).openDrawer(),
  ),
),
```

这个 bug 在解决前一直存在（桌面外壳下 `desktopShell` 为真、外层与内层恰好重合），只是没被触发。

### 测试怎么跟着改

`tools_navigation_test.dart` 原来断言「键盘收起后底栏回来」并通过底栏点「工具」。这两条正是设计要改掉的行为，所以：

- 改为断言 `NavigationBar` **不存在**
- 进工具页改走「会话列表」抽屉

测试的核心意图（`进入工具 → 返回 → 草稿不丢`）完整保留。

### 仍然没做的一条

| 规则 | 出处 | 现状 |
|---|---|---|
| 思考链 / 工具行字号不跟随 `TextScalePref`，固定 13 | §08 字号 | 已在 0.8 落地 |

---

## 0.8 第六轮：思考链固定字号

§08「字号」那条是唯一还没落地的成文规则：「正文跟随 `TextScalePref`，思考链与工具行不跟随，固定 13。避免大字号下时间线挤成多行。」

实现方式是**在 `ThinkingPanel` 外层包一个 `MediaQuery.withNoTextScaling`**，而不是把每个 `fontSize` 写死成常量：

```dart
return MediaQuery.withNoTextScaling(
  child: Padding( ... ),
);
```

两者的区别在后代。写死字号只约束自己写的 `Text`，而 `MediaQuery` 覆盖对子树里所有文本生效——包括 `CircularProgressIndicator` 旁边的步骤文案、站点缩略方块里的首字母、`MenuAnchor` 菜单项。反过来，从面板里弹出的 `步骤结果` 对话框和来源面板挂在根 `Navigator` 下，**不受这个覆盖影响**，仍然按用户设置缩放。这是引用设计稿时容易漏的一层：规则针对的是时间线本身，不是它触发的所有界面。

### 同一轮顺手对齐的 §04 细节

核对 §04 时发现两处和成文规格不符，一并改了：

| 位置 | 规格 | 改前 |
|---|---|---|
| `.think-head` 标题 | 13px | 14px |
| `.tl-node.reason` 推理正文 | 13 / **1.75** | 13 / 1.7（折叠预览是 1.65） |

### 折叠预览的高度不再乘缩放系数

`_CollapsedReasoningPreview` 原来算 `13 * 1.65 * scale * 2`，其中 `scale` 从 `MediaQuery.textScalerOf` 取。现在面板内 `textScaler` 恒为 1，这个乘数永远是 1，留着会让读者以为它还在跟随字号——删掉，改成注释说明为什么是常量。

### 测试怎么守

`test/thinking_panel_test.dart` 新增一条：同一段文案分别在 1.0 和 1.24 下渲染，断言**面板标题高度不变**、**面板外的正文高度变大**。

第一版测试先写错了两处：`SearchActivity` 的构造函数不是 `const`（用 `const step = ...` 编译失败）；比较宽度也不可靠——中文串在固定宽度约束下换行位置会变。改成比高度，高度只随字号走。

写完后做了消融：把 `withNoTextScaling` 换成直通的 stub，重跑测试，断言在第 258 行失败；恢复实现后通过。这一步是为了确认测试真的在守这条规则，而不是恒真。

---

## 0.9 第七轮：顶栏收敛成一个 `+`

§09 的全量原型里，顶栏只有三样：菜单、标题（下面一行等宽小字副标题）、一个加号。之前那里堆了五样——上下文预算、侧栏开关、大纲、新建、更多菜单——把居中的标题挤得偏位。

### 顶栏

| 项 | 改前 | 现在 |
|---|---|---|
| 标题下方 | 「对话\|任务」分段条 | 等宽小字副标题 |
| 右侧 | 预算 / 侧栏 / 大纲 / 新建 / 更多 | 仅「新会话」 `+` |
| 情节面板开关 | 顶栏图标 | 移除（见下） |
| 大纲、导出、候选记忆 | 「更多」菜单 | 侧栏底部 |
| 工作模式 | 顶栏分段条 | 侧栏底部 |

### 副标题填什么

原型写「3 个分支 · 已同步」。**这个应用没有同步功能**——全库只有本地备份，没有云端同步状态。照抄会让用户以为数据已经备份到别处。同一行改为放能真实测量的东西：

```
季度复盘
3 个分支 · 24 条消息
```

分支数取 `activePath` 上各节点的 `branchInfo().$2` 最大值（即最宽的兄弟数），消息数取 `activePath.length`。无分支时退化为「24 条消息」。这条判断需要产品确认，已在对话中确认。

### 跨组件通道

宽屏下侧栏由 `AppShell` 渲染，是 `ChatPage` 的**兄弟**而不是子节点，回调够不着。新增 `chat_pane_commands.dart`：

```dart
enum ChatPaneCommand { toggleOutline, exportMarkdown, extractMemories }

final chatPaneCommandProvider =
    NotifierProvider<ChatPaneCommands, List<ChatPaneCommand>>(...);
```

用队列而不是单槽：用户可能在面板刷新前连点两项，单槽会吞掉先点的那次且毫无反馈。`ChatPage` 在 `ref.listen` 里 `take()` 并分发。

### 三个被移除入口的去向（逐个核实过）

| 入口 | 去向 | 核实 |
|---|---|---|
| 新建会话 | 顶栏 `+` | 保留，且不再有「新建故事/群像」子菜单——两者在创作中心已有入口 |
| 侧栏开关 | **删除** | 生产环境中恒不可达：`ownsWorkspaceSidebar = !desktopShell` 与 `dualPane` 都以 840 为界，互斥，`showHistory` 永远为假。只在测试夹具里出现过 |
| 情节面板开关 | **删除** | `_openPlot` 在窄屏走 `showStoryPanel`，宽屏下 `_toolsOpen` 默认 `true`；开关只是隐藏已显示的面板，不是唯一入口 |

### 一处我没有照原型做

**工作模式（对话/任务）挪进了侧栏，没有删除。** 它控制 `ToolLoopPolicy` 的轮次上限与单轮调用上限（`work_mode` 写入数据库），不是装饰。删掉会让 `workMode` 永远为 `false`，任务模式的工具循环策略随之失效。

如果你要的是连功能一起删（即放弃任务模式），告诉我，那是另一个改动量级。

### 测试

| 测试 | 改动 |
|---|---|
| `chat_responsive_layout_test` | 三条断言从「控件在顶栏」改为「控件不在顶栏」；新增顶栏副标题不被省略的断言 |
| 同上 | 新增端到端用例：宽屏同时挂侧栏与 `ChatPage`，点侧栏「大纲」，断言队列被**消费**且面板真的出现 |
| `conversation_sidebar_test` | 新增用例：侧栏三个入口确实入队对应命令，工作模式开关确实写入 `workMode` |

端到端用例踩了两个坑，都值得记：

1. 测试夹具用 `ChatPage()` 默认构造，在 1400 宽下它自己又渲染了一个侧栏，于是「大纲」找到两个。生产环境不会这样（`AppShell` 传 `desktopShell: true`），夹具改成一致。
2. 夹具会话**没有消息**，侧栏的「大纲」按设计置灰，点击是空操作——测试会因错误的原因通过。改成带两条消息的会话。

消融验证：把 `ref.listen` 换成 `if (false)`，测试立刻报「队列没被消费」；恢复后通过。

```
flutter analyze lib/ test/  →  No issues found!
flutter test --no-pub       →  1323 passed, 0 failed
```

---

### 1.1 令牌层

| 文件 | 内容 |
|---|---|
| `lib/core/theme.dart` | `AppMetrics` 新增 11 个设计令牌 |
| `lib/core/chat_palette.dart` | **新增**：派生色（图片占位渐变、语义色、轨道色、`brandSoft`） |

| `AppMetrics` 新增字段，全部有默认值，不影响现有调用：

```dart
radiusComposer = 22      // 输入区外壳
radiusPanel = 10         // 来源面板 / 卡片
radiusChip = 999         // 胶囊
radiusCitation = 5       // 引用角标
pillHeight = 30          // 开关胶囊高度
roundButtonSize = 32     // 圆形按钮绘制直径
minTouchTarget = 44      // 最小命中区
railWidth = 1            // 时间线轨线宽
railThumbWidth = 5       // 滚动拇指宽度
railInset = 6            // 轨道与内容间距
effortSegmentHeight = 26 // 强度分段高度
```

`AppMetrics.fallback` 供测试和独立预览使用（`AppMetrics()` 现在有必填字段，不能再 `const` 构造）。

`ChatPalette` 解决 CSS `color-mix()` 不可移植的问题——所有派生色在 `AppTheme._base` 构建时算一次：

```dart
imagePlaceholderStart: Color.lerp(bg, brand, 0.16)!
imagePlaceholderEnd:   Color.lerp(bg, brand, 0.28)!
ok:   Color.lerp(Color(0xFF16A34A), ink, 0.22)!
warn: Color.lerp(Color(0xFFD97706), ink, 0.18)!
```

### 1.2 控件层

**新增** `lib/features/chat/widgets/design_controls.dart`：

| 控件 | 对应设计 | 说明 |
|---|---|---|
| `TogglePill` | §03 开关胶囊 | 30 高，选中态浅底 + 品牌描边 + 品牌字 |
| `EffortSegments<T>` | §05 思考强度 | 三段按钮，替代原 108px 滑杆；`compact` 模式只显示当前档 |
| `RoundIconButton` | §13 按钮 | 32 绘制 / 44 命中 |
| `MiniTextButton` | §13 文字按钮 | 取消 / 重试 / 编辑 |

### 1.3 输入区（`chat_composer.dart`）

从「编辑区独占一行 + 开关单独一行」改为**两行结构**：

```
┌──────────────────────────────┐
│ 写下你的想法…                 │  ← 文本
│ [深度思考][强度 低|高|最大][联网]  [🎤][+][↑] │  ← 开关 + 动作
└──────────────────────────────┘
```

- 联网三态从「+」托盘**移到常驻位置**
- 托盘不再提供联网入口（避免重复）
- 圆形按钮用 `RoundIconButton`，绘制 32px、命中 44px
- 紧凑窗口（高度 < 720）压缩上下内边距，保证总高 < 125

### 1.4 思考链（`thinking_panel.dart`）

`_TimelineRow` 从「Stack + 绝对定位竖线」改为**每节点自绘轨道**：

```dart
CustomPaint(
  painter: _RailPainter(
    dotCenter: lineHeight / 2,  // 首行中心，随字号变化
    drawBottom: !last,
  ),
)
```

这解决了设计稿 §13 指出的问题：圆点位置由布局算出，不再依赖写死的像素偏移，字号放大也不会漂移。

### 1.5 来源面板（`source_panel.dart`）

设计 §06 把「底部弹窗」拆成两套呈现：

| 断点 | 呈现 | 实现 |
|---|---|---|
| ≥ 840 | 右侧 306px 抽屉，与正文并排 | `chat_page.dart` 的 `Row` 里新增一列 |
| < 840 | 62% 高度底部面板 | `showSourceSheet()` |

两者共用同一个 `SourcePanel`，所以编号、排序、点击行为不会分叉。

**入口统一**：原来三处 chip 各自调用 `showSearchResultSheet`。现改为 `SourceScope`（InheritedWidget）——子组件只声明「我要看这些来源」，由宿主决定用抽屉还是面板。

### 1.6 引用角标（`message_bubble.dart`）

| 项 | 改前 | 改后 |
|---|---|---|
| 底色 | 实心 `primary` | `primaryContainer` 75% |
| 文字 | `onPrimary` 11px | `primary` 9.5px |
| 圆角 | 6 | `radiusCitation`（5） |
| 最小宽度 | — | 15 |

### 1.7 消息操作行（`message_bubble.dart`）

新增 `HoverRevealActions`：桌面悬停或键盘聚焦时 `opacity 0 → 1`（150ms），触摸平台（Android/iOS）常显。用 `AnimatedOpacity` 而非条件渲染，避免鼠标移入时消息高度跳变。

### 1.8 滚动条（`scroll_rail.dart`）

**新增** `ScrollRail`，替换平台滚动条：

| 元素 | 规格 |
|---|---|
| 轨道 | 1px，两端渐隐 |
| 拇指 | 5px 胶囊，品牌色 55% / 滚动时 100% |
| 显隐 | 内容不溢出时完全隐藏；溢出时常驻 45%；滚动时 100%，1.1 秒后回落 |

接入 `chat_page.dart` 的消息 `Stack`，与 `ListView` 共享同一个 `ScrollController`。

---

## 2. 测试结果

```
flutter test --no-pub
1323 passed, 0 failed   ← 全绿
```

新增 `test/conversation_groups_test.dart`（5 项）覆盖分组边界：跨天、空桶、未来时间戳、午夜、空列表。

新增的 12 项在 `test/design_controls_test.dart`，覆盖：
- `TogglePill` / `RoundIconButton` 的 **44px 命中区**（含「点角落」用例）
- 相邻按钮不互相抢点击
- `EffortSegments` 的 compact / expanded 两种形态
- `ScrollRail` 内容不溢出时不渲染
- `SourcePanel` 编号从 1 开始、高亮、关闭
- `ChatPalette` 派生色不透明度假值

| 测试集 | 结果 |
|---|---|
| `chat_responsive_layout_test.dart` | 9/9 ✅ |
| `chat_composer_flow_test.dart` | 12/12 ✅ |
| `thinking_panel_test.dart` | 8/8 ✅ |
| `thinking_timeline_test.dart` | 14/14 ✅ |
| `message_bubble_test.dart` | 22/22 ✅ |

### 关于那 6 个语音测试（已修复）

它们**不是本次改动引入的**——把全部 `lib/` 改动 stash 掉后重跑，失败数不变。

根因：`settings_state.dart` 的分支改动新增了 `officialDeepSeekSpeech()`，让 `FakeSettings`（官方 DeepSeek 端点 + key）触发 MiMo 云端 ASR 分支，而不是测试注入的 `FakeSpeechInputService`。测试断言 `initializeCount == 1`，但系统语音根本没被调用。

**修法**：新增 `FakeSystemSpeechSettings` —— 继承 `FakeSettings` 但把 profile 换成非官方端点，使 `officialDeepSeekSpeech()` 返回 null，语音回到系统识别路径。六个用例各自显式传 `settingsBuilder: FakeSystemSpeechSettings.new`。

这样保留了生产逻辑不动，同时让测试意图自解释：**注入 `FakeSpeechInputService` 的用例，就应该走系统语音**。

---

## 3. 未落地

设计稿其余 22 个二级页面（第 14 节）**没有改代码**，原因是它们沿用现有的 `Card` / `ListTile` / `SegmentedButton` 组合，设计稿已确认不需要新的布局语言。若后续要统一，只需把 `AppMetrics` 的圆角令牌接进 `CardTheme` 和各页面。

### 后续建议

1. ~~先修那 6 个语音测试~~ ✅ 已完成（1314 项全绿）
2. 把 `AppMetrics.radiusPanel` 接进 `cardTheme`，让所有卡片自动跟随设计令牌
3. ~~给 `ScrollRail` 补 widget test~~ ✅ 已完成

---

## 5. 补充：命中区问题被测试固定了

写 `design_controls_test.dart` 时，两个「点角落」用例立刻失败——证实了之前手动排查半天的猜测：

> `Center` 包裹的 32px 绘制区会让 `GestureDetector`/`InkWell` 只覆盖 32px，44px 的 `SizedBox` 外壳是空的。

修法是**让手势挂在 44px 外壳上**，`Center` 只负责视觉居中：

```dart
GestureDetector(
  behavior: HitTestBehavior.opaque,
  onTap: onPressed,
  child: SizedBox.square(
    dimension: 44,
    child: Center(child: Material(...)),   // 32px，只画
  ),
)
```

这条现在有测试守着，以后再改按钮不会悄悄退化。

---

## 4. 一个教训

实现过程中 `RoundIconButton` 的命中区设计走了一段弯路：最初把 `Tooltip` 包在最外层，导致 `find.byTooltip()` 解析到包装层，点击路径绕过了 `InkWell`。最终改成 `Tooltip` 在 `InkWell` 内部、`Material` 与命中区同级。

同类问题在设计稿 §13 已预警（「绘制尺寸与命中区是两层」），但**测试用的是按 tooltip 查找**，而不是按语义节点查找，所以暴露得晚。这也是建议补 `ScrollRail` 单测的原因——先用测试固定行为，再改实现。
