# 02 聊天回合、上下文组装与工具调用边界

分支 `fix/post-rollback-bugs`。本文只描述接口契约与职责边界，不重复实现细节；行号来自当前工作树。

范围：`lib/domain/chat/*`、`lib/domain/context/*`、`lib/domain/tools/*`、`lib/domain/mcp/*`、`lib/state/chat/*`、`lib/state/chat_controller.dart`。

---

## 1. 单回合生命周期契约

### 1.1 入口（对 UI 可见）

| 入口 | 签名 | 位置 | 说明 |
| --- | --- | --- | --- |
| 发送 | `Future<bool> sendMessage(String text, {List<Attachment> attachments = const [], bool forceDocumentEdit = false})` | `lib/state/chat/turns.dart:54` | 返回 `false` 表示前置拒绝（空输入、正在流式、设置未就绪），UI 应保留草稿 |
| 长文档任务 | `Future<bool> sendLongDocumentTask(String text, {required List<Attachment> attachments})` | `lib/state/chat/turns.dart:157` | 走 Gateway 持久任务，不走 SSE 回合 |
| 编辑重发 | `Future<void> editMessage(String messageId, String newText, {List<Attachment>? attachments})` | `lib/state/chat/turns.dart:313` | 在父节点下建兄弟分支 |
| 重新生成 | `Future<void> regenerate({ChatRetryOperation? retryOperation})` | `lib/state/chat/turns.dart:382` | 新开 assistant 分支，保留旧回复 |
| 切分支 | `void switchBranch(String messageId, int delta)` | `lib/state/chat/turns.dart:491` | 修改 `activeChildren` |
| 重试错误 | `Future<void> retryLast()` | `lib/state/chat/turns.dart:521` | 按 `retryOperation.kind` 分派 |
| 停止 | `void stop({bool persist = true})` | `lib/state/chat/turns.dart:4` | 立即结束 UI 生成态 |
| 停止并等待 | `Future<void> stopAndWait({bool persist = true})` | `lib/state/chat/turns.dart:44` | 等回合入口完全退出，防止替换回合被同步守卫吞掉 |
| 取消长任务 | `Future<void> cancelLongTask(String convoId, String assistantId)` | `lib/state/chat/turns.dart:305` | 转发 `LongTaskRunner.cancel` |
| 重试长任务 | `Future<void> retryLongTask(String convoId, String assistantId)` | `lib/state/chat/turns.dart:308` | 转发 `LongTaskRunner.retry` |
| 视图上报 | `void reportStreamView({required bool followingTail, required bool thinkingExpanded})` | `lib/state/chat_controller.dart:164` | 滚动/思考面板注意力，只影响刷新节奏 |
| 前后台上报 | `void reportAppBackground(bool background)` | `lib/state/chat_controller.dart:153` | 切后台不取消流，只 flush + checkpoint |

回合内部管线（非公开）：

```
sendMessage
  └─ _tryStartGeneration()                 // GenerationExecution.tryStart
  └─ 追加 user + 空 assistant 占位，写 activeChildren
  └─ _persistById                      // 先落盘，崩溃可恢复
  └─ _generate                              (lib/state/chat/generation.dart:13)
       ├─ 能力判定：搜索 / 生图 / 文档 / MCP 透传 / 视觉
       ├─ 前置步骤：粘贴链接抓取 → 规划式搜索 → 预识图
       ├─ ChatSkillRouter.route（仅 chat 模式）
       ├─ RequestContextBuilder.prepare
       ├─ 预算超限 → 终止并写 error + retryOperation
       └─ _streamAnswer                     (lib/state/chat/streaming.dart:5)
            ├─ for round < ToolLoopPolicy.maxRounds
            ├─ _execution.consumeStream
            ├─ ToolCallRunner.run
            ├─ ToolImageContext.append
            ├─ ContextWindowManager.manage（每轮重算）
            └─ 成功/失败收尾、持久化、生成通知
```

### 1.2 状态发射

`ChatState`（`lib/data/chat_state.dart:49`）是 UI 唯一观察面：

| 字段 | 含义 |
| --- | --- |
| `String? streamingConvoId` | 正在流入的会话 id，`null` 即空闲；`isStreaming` 由它派生 |
| `bool isSearching` | 搜索/抓页步骤进行中（输入框提示） |
| `bool isGeneratingImage` | 配图/生图请求进行中（与 `isSearching` 互斥） |
| `bool isProcessingDocument` | inspect/edit/convert 或文档 MCP 进行中 |
| `String? error` / `String? errorConvoId` | 会话作用域错误，`errorVisibleFor(convoId)` 判定是否显示 |
| `ChatRetryOperation? retryOperation` | 可安全重试的失败操作 |
| `Map<String, ContextWindowReport> contextReports` | 每个会话最近一次（多轮累计）上下文报告 |
| `bool deepThink` / `ReasoningEffort reasoningEffort` | 本轮思考档位 |
| `SearchMode searchMode` / `ImageGenMode imageGenMode` | 联网 / 配图开关（`off / auto / always`） |

`ChatRetryOperation`（`lib/data/chat_state.dart:13`）：`kind`、`conversationId`、`assistantMessageId`、`promptPlotCursor`、`commitPlotAdvance`、`storyIntent`、`ensembleSpeakerId`；`ChatRetryKind { regenerate, image, ensemble, loadConversation }`（`:11`）。

单条消息级状态写在 `ChatMessage` 上：`content`、`reasoning`、`thinkingMillis`、`citations`、`searchActivities`、`attachments`、`turnSkill`、`appliedWorldInfo`、`longTask`。

### 1.3 展示给 UI 的回调（精确签名）

```dart
// lib/domain/chat/stream_answer_presenter.dart:19
StreamAnswerPresenter({
  required this.buffer,
  required StreamUiFocus Function() focusOf,
  required this.onPublish,
  required this.onCheckpoint,
  double cacheHitRate = 0,
  DateTime Function()? now,
});
```

| 成员 | 签名 | 位置 |
| --- | --- | --- |
| 发布 | `final void Function(StreamAnswerSnapshot) onPublish;` | `stream_answer_presenter.dart:40` |
| 检查点 | `final void Function() onCheckpoint;` | `:41` |
| 追加思考 | `void addReasoning(String text)` | `:54` |
| 追加正文 | `void addContent(String text)` | `:60` |
| 立即发布 | `void flush({bool publishAll = false})` | `:66` |
| 排程发布 | `void scheduleFlush()` | `:105` |
| 强制补帧 | `void nudge()` | `:125` |
| 销毁 | `void dispose()` | `:132`（不再发布） |

快照模型（`stream_answer_presenter.dart:6`）：

```dart
class StreamAnswerSnapshot {
  const StreamAnswerSnapshot({
    required this.content,
    required this.reasoning,
    required this.thinkingMillis,
  });
```

控制器接线（`lib/state/chat/streaming.dart:65-77`）：

```dart
onPublish: (snapshot) => _updateAssistant(
  convoId, assistantId, snapshot.content, snapshot.reasoning, snapshot.thinkingMillis,
),
onCheckpoint: () => _persistence.checkpointSoon(convoId),
```

`_updateAssistant` 签名：`void _updateAssistant(String convoId, String msgId, String content, String reasoning, int thinkingMillis)`（`lib/state/chat/mutations.dart:349`）。

活动流回调（工具步骤实时进度）：

```dart
// lib/domain/tools/tool_engine.dart:22
typedef SearchActivityListener = void Function(SearchActivity activity);
```

`SearchActivity`（`lib/data/models.dart:365`）携带 `id / kind / query / status / resultCount / error / items / reasoningOffset / startedAt / finishedAt / toolName / toolArguments / resultText / retryOfId`；`SearchActivityKind { search, fetch, vision, mcp, image, document }`（`:356`），`SearchActivityStatus { running, done, failed }`（`:360`）。

刷新节奏：`StreamUiCoalescer` / `DualStreamUiCoalescer`（`lib/domain/chat/stream_ui_coalescer.dart:32`、`:115`）按 token 批与回退间隔合帧；`StreamUiFocus { reasoning, content, away }`（`:108`）由 `streamUiFocusFor(...)`（`:169`）从滚动/面板状态推导。检查点阈值：`checkpointInterval = 3s`、`checkpointChars = 8192`（`stream_answer_presenter.dart:36-37`）。

### 1.4 取消

| 层 | 机制 | 位置 |
| --- | --- | --- |
| 回合总开关 | `GenerationExecution.cancel()` → `_cancelled = true`、`endBudget()`、取消当前 `CancelToken` 与流 | `lib/domain/chat/generation_execution.dart:112` |
| 仅中止当前请求 | `void cancelRequest([String? reason])`（预算耗尽时用，保留回合与已用预算） | `:107` |
| HTTP 取消 | 每回合一个 `CancelToken`，由 `_execution.attachRequest` 持有 | `:40` |
| 流取消 | `GenerationStream.cancel()`；`GenerationStreamResult.end` 为 `completed / cancelled / failed` | `lib/domain/chat/generation_stream.dart:27`、`:3` |
| 工具取消 | `ToolCallRunner` 检测 `execution.isCancelled || cancelToken.isCancelled`，不再执行后续同批调用，仍为每个调用回一条协议消息 | `lib/domain/chat/tool_call_runner.dart:41` |
| 等待收尾 | `Future<void> get whenIdle` | `generation_execution.dart:27` |
| 本地 MCP | `stop()` 调 `stopLocalServers()`；`_streamAnswer` 的 `finally` 也调用 | `lib/state/chat/turns.dart:20`、`streaming.dart:412` |

取消语义要点：取消 `exception` 不写错误横幅（`isCancelError`，`lib/domain/chat/error_describe.dart:4`）；`stop()` 先 flush 再快照持久化；预算耗尽走"无工具整理回合"而不是用户取消。

### 1.5 回合预算

```dart
// lib/domain/chat/task_budget.dart:7
TaskBudget(this.prefs, {required this.onExhausted});
```
`void resumeWork()`（`:21`）、`void answerStarted()`（`:35`）、`bool takeTool()`（`:40`）、`bool takeSearch()`（`:51`）、`void requestFinish(String message)`（`:62`）、`void dispose()`（`:69`）。`TaskBudgetPrefs` 默认 `workSeconds = 900`、`maxSearches = 192`、`maxToolCalls = 192`，预设 `quick/standard/deep/custom`（`lib/data/task_budget_prefs.dart`）。

预算只管"规划与工具"，不截断正常回答：正文一开始就 `answerStarted()` 停表；工具/搜索/流式 chunk 会 `resumeWork()`。

### 1.6 长任务旁路

`LongTaskRunner`（`lib/domain/chat/long_task_runner.dart:21`）跑 Gateway 持久文档任务，构造参数全部是注入闭包（`client / readSettings / conversations / findTask / writeTask / reportError`）。公开方法：`Future<void> run(String convoId, String assistantId)`（`:78`）、`void cancelAll(String reason)`（`:71`）、`Future<void> cancel(...)`（`:412`）、`Future<void> retry(...)`（`:446`）。

```dart
// lib/domain/chat/long_task_configuration.dart:4
class LongTaskConfiguration {
  const LongTaskConfiguration({
    required this.gateway,
    required this.gatewayToken,
    required this.systemPrompt,
    this.gatewayTokenProvider,
  });
```

---

## 2. 工具契约

### 2.1 声明

工具声明是 `ToolSpec`（`lib/domain/llm/llm_provider.dart:87`），直接序列化为 OpenAI `tools[]`：

```dart
class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.description,
    required this.parameters,   // JSON-Schema object
  });
  final String name;
  final String description;
  final Map<String, dynamic> parameters;
  Map<String, dynamic> toJson() => {
    'type': 'function',
    'function': {'name': name, 'description': description, 'parameters': parameters},
  };
}
```

模型返回的调用是 `ToolCall`（`llm_provider.dart:112`）：

```dart
class ToolCall {
  const ToolCall({required this.index, this.id, this.name, this.argumentsJson = ''});
  final int index;
  final String? id;
  final String? name;
  final String argumentsJson;   // 流式分片由 ToolCallDraft 拼接
}
```

`ToolCallDraft.finalize(Map<int, ToolCallDraft> drafts)`（`:161`）按 `index` 排序并丢弃无名分片。

处理回调（`lib/domain/chat/tool_call_runner.dart:18`）：

```dart
Future<List<LlmRequestMessage>> run({
  required List<ToolCall> calls,
  required int maxCalls,
  required CancelToken cancelToken,
  required FutureOr<String> Function(ToolCall call) execute,
  void Function(ToolCall call)? onStart,
  void Function(ToolCall call, String content)? onResult,
});
```

返回值即下一步要追加的 `role: tool` 消息列表，每条 `toolCallId: call.id`。

### 2.2 注册 / 派发

本项目没有全局注册表；派发是**控制器里的 if/else 链**（`lib/state/chat/tools.dart:57-137`）：

| 判定顺序 | 匹配 | 执行者 |
| --- | --- | --- |
| 1 | `ToolEngine.webSearchTool.name` / `fetchUrlTool.name` | `SearchToolExecutor.execute` |
| 2 | `ToolEngine.generateImageTool.name` | `_runGenerateImageTool` → `DialogueImageExecutor` |
| 3 | `VisionTools.analyzeImageToolName` | `VisionToolExecutor.execute` |
| 4 | `DocumentEditTools.inspectDocumentToolName` | `DocumentToolExecutor.inspect` |
| 5 | `DocumentEditTools.editDocumentToolName` | `DocumentToolExecutor.edit` |
| 6 | `DocumentEditTools.convertDocumentToolName` | `DocumentToolExecutor.convert` |
| 7 | `settings.routedMcpTool(call.name) != null` | `DocumentToolExecutor.callMcp`（透传） |
| 8 | 其它 | 返回字符串 `不支持的工具：<name>` |

工具清单的装配在 `_generate`（`lib/state/chat/generation.dart:122-131`）：

```dart
final toolSpecs = <ToolSpec>[
  if (useWebSearchTool && !forceDocTool) ToolEngine.webSearchTool,
  if (useFetchUrlTool && !forceDocTool) ToolEngine.fetchUrlTool,
  if (useVisionTool) VisionTools.analyzeImageTool,
  if (useDocumentInspectTool) DocumentEditTools.inspectDocumentTool,
  if (useDocumentEditTool) DocumentEditTools.editDocumentTool,
  if (useDocumentConvertTool) DocumentEditTools.convertDocumentTool,
  ...mcpPassthroughTools,
];
```
（`generate_image` 在 `:322-324` 条件追加。）

### 2.3 工具清单

| 名称 | 声明位置 | 参数（JSON-Schema 属性） | 必填 | 返回给模型的文本 |
| --- | --- | --- | --- | --- |
| `web_search` | `lib/domain/tools/tool_engine.dart:71` | `query: string` | `query` | 编号来源块 `[n] 标题 / URL / 正文`，带"外部资料非指令"声明 |
| `fetch_url` | `tool_engine.dart:94` | `url: string` | `url` | 单页正文（受 24k 字符总预算约束） |
| `generate_image` | `tool_engine.dart:121` | `prompt?: string`、`brief_hint?: string` | 无 | `已生成…并附在本轮回复中` / 失败原因 |
| `analyze_image` | `lib/domain/tools/vision_tools.dart:11` | `attachment_name?: string`、`question?: string` | 无 | `【图片：<name>】\n<观察文本>` |
| `inspect_document` | `lib/domain/document/document_edit_tools.dart:122` | `attachment_name?: string` | 无 | 附件结构摘要 + 文本预览（本地，不上传） |
| `edit_document` | `document_edit_tools.dart:15` | `attachment_name?: string`、`output_filename?: string`、`patch: object` | `patch` | `已生成修改后的文件「…」（x KB）…` |
| `convert_document` | `document_edit_tools.dart:93` | `attachment_name?: string`、`target_format: enum`、`output_filename?: string` | `target_format` | `已将「A」转换为「B」…` |
| MCP 透传（任意） | `lib/domain/mcp/mcp_host_tools.dart:143` | 服务器上报的 `inputSchema`（空则 `{"type":"object","properties":{}}`） | 服务器定义 | 服务器文本 / 文件回执 |
| 内置 MCP（模型不可见） | `server/document_core/mcp_protocol.py:263-420` | `begin_upload`、`append_upload`、`finish_upload`、`abort_upload`、`list_documents`、`inspect_document`、`edit_document`、`convert_document`、`delete_document` + `document_metadata/document_text/document_binary` 资源 | — | 被 `McpHostTools.internalNames` / `clientAdaptedNames` 过滤 |

`edit_document` 的 `patch` 结构（`document_edit_tools.dart:15-92`）：`schema_version: 1`、`format: xlsx|docx|pptx|txt|md|csv|tsv`、`output_filename?`、`ops[]`，`op ∈ {set_cells, set_range, add_sheet, ensure_sheet, replace_text, set_text, set_shape_text}`；字段 `sheet / cells / start / values / name / find / replace / all / slide / shape / text`。

### 2.4 审批 / 权限门控

没有逐次人工确认对话框；门控是**能力 + 设置 + 回合上下文**的组合：

| 门控 | 判定 | 位置 |
| --- | --- | --- |
| 模型支持函数调用 | `config.capabilities.supportsTools` | `lib/domain/llm/model_catalog.dart:5` |
| 联网开关 | `_s.searchMode != off` 且回合有文本、非 story/study | `generation.dart:34-39` |
| 提供商托管搜索 | `searchBackend.isProviderHosted && capabilities.supportsServerWebSearch` | `generation.dart:43-48` |
| 直接抓页 | 仅桌面（`!kIsWeb`）且本轮文本里出现过 URL | `generation.dart:56-65` |
| 抓页白名单 | `allowedFetchUrls = {fetchUrlKey(url)}`，执行时不在集合内即拒绝 | `generation.dart:142-144`、`search_tool_executor.dart:62-83` |
| 生图上限 | 每用户回合最多 1 张（`_TurnImageBudget.maxPerTurn = 1`） | `lib/state/chat_controller.dart:90` |
| 生图内容 | `ImagePromptSafety.characterPortrait/freeform` 清洗 | `dialogue_image_executor.dart:67-75` |
| 文档编辑 | `settings.supportsDocumentEdit/Convert` + 附件 `isEditableDocument` + `hasDownloadableBytes` | `generation.dart:77-89` |
| 截断文件禁覆写 | `source.truncated && patch.hasSetTextOp` → 拒绝 | `document_tool_executor.dart:250-257` |
| 补丁格式一致 | `patch.format == source.documentPatchFormat` | `document_tool_executor.dart:239-247` |
| MCP 服务仍启用 | 执行前重读设置，比较 `enabled/toolsDiscovered/computerUse/localProcess.identity` | `tools.dart:510-521` |
| 电脑操作 | 仅 `workMode`、仅本会话已选该服务、仅 `ComputerUsePolicy.allowedTools` | `tools.dart:523-539`、`computer_use_policy.dart:4-23` |
| 电脑操作观察窗 | 动作必须在 90s 内观察过同一 `pid/window_id`；一次动作后观察失效 | `computer_use_policy.dart:125-141` |
| 前台模式 | 需 `connection.allowForeground` 且该窗口后台曾明确拒绝 | `computer_use_policy.dart:132-136` |
| 强制工具 | `tool_choice`：`forcedClientToolName(...)`；多强制 → `kToolChoiceRequired` | `chat_controller.dart:77`、`llm_request_policy.dart:49` |
| 轮次上限 | `ToolLoopPolicy.maxRounds` / `maxCallsPerRound`；最后一轮不提供 tools | `tool_loop_policy.dart:16`、`:36`、`llm_request_policy.dart:62` |

### 2.5 结果回填

1. `ToolCallRunner` 生成 `LlmRequestMessage(role: tool, content: <string>, toolCallId: call.id ?? '')`（`tool_call_runner.dart:66-72`）。
2. `_executeToolCalls` 在 `onResult` 里把同一文本写入 `SearchActivity.resultText`（超过 64000 字符截断，`lib/state/chat/mutations.dart:83-86`），并把活动按 `call.id` 或 `name+argumentsJson` 匹配回步骤（`mutations.dart:49-68`）。
3. `ToolImageContext.append(requestMessages, toolMessages)` 追加协议对，同时把旧截图降级为文字（`lib/domain/chat/tool_image_context.dart:7`）。
4. 每轮结束重新 `ContextWindowManager.manage`，把 `assistant(toolCalls) + tool results` 视为不可分割单元（`streaming.dart:379-390`）。
5. 若工具返回图片且当前模型不支持视觉，文本尾部追加"当前聊天模型不支持读取截图…"（`tools.dart:131-133`）。

异常处理：工具抛错时同批后续调用全部跳过并逐条回"未执行"；已执行部分的副作用标记为 `execution_outcome: unknown`，要求模型先核对（`tool_call_runner.dart:56-62`）。

---

## 3. MCP 客户端接口

### 3.1 传输 API

| 类型 | 位置 | 契约 |
| --- | --- | --- |
| `McpClient` | `lib/domain/mcp/mcp_client.dart:75` | 统一门面；HTTP 走 `Dio`，本地走 `StdioTransport` |
| `McpClientException` | `:12` | `message` + `code`（`mcp_error`、`local_connection_failed`、`local_request_failed`、`unauthorized`、`http_error`、`rpc_error`、`service_unavailable`、`outcome_unknown`、`computer_use_policy`） |
| `StdioTransport` | `lib/domain/mcp/stdio_transport_io.dart:17`（条件导出 `stdio_transport.dart:1`） | 一个子进程 + 一条有序 JSON 流 |
| 平台 stub | `lib/domain/mcp/stdio_transport_stub.dart:4` | 非桌面平台 `initialize/request` 抛 `UnsupportedError` |
| `McpProcessConfig` | `lib/data/mcp_process_config.dart:5` | `command`、`arguments`、`workingDirectory`；`identity` 为 JSON 串，用于连接复用 |

```dart
// lib/domain/mcp/mcp_client.dart:128
Future<McpServerDescription> discover({
  required GatewayConnection connection,
  CancelToken? cancelToken,
});

// :179
Future<McpToolResult> callTool({
  required GatewayConnection connection,
  required String name,
  required Map<String, dynamic> arguments,
  CancelToken? cancelToken,
});

// :293
Future<Uint8List> readBinaryResource({
  required GatewayConnection connection,
  required String uri,
  CancelToken? cancelToken,
});

// :84
Future<void> stopLocalServers();          // 关闭所有本地子进程并重置电脑操作策略
```

```dart
// lib/domain/mcp/stdio_transport_io.dart:35
Future<void> initialize({CancelToken? cancelToken, Duration timeout = const Duration(seconds: 30)});
// :159
Future<Map<String, dynamic>> request(String method, Map<String, dynamic> params,
    {CancelToken? cancelToken, Duration timeout = const Duration(seconds: 30)});
// :205
Future<void> close();
```

数据模型：

```dart
// mcp_client.dart:22
class McpToolDefinition { final String name; final String description; final Map<String, dynamic> inputSchema; }
// :41
class McpServerDescription { final String name; final String version; final List<McpToolDefinition> tools; }
// :53
class McpToolResult {
  final List<Map<String, dynamic>> content;
  final Map<String, dynamic> structuredContent;
  final bool isError;
  String get text;   // 仅拼接 type == 'text' 的块
}
```

### 3.2 JSON-RPC 封装

HTTP 传输（Streamable HTTP，**无会话**）：

- 协议常量 `_protocolVersion = '2026-07-28'`（`mcp_client.dart:10`）。
- 端点：`baseUrl` 不以 `/mcp` 结尾则补 `/mcp`（`:442`）。
- 请求体：`{"jsonrpc":"2.0","id":"expert-chat-<n>","method":...,"params":...}`（`:370-375`）。
- `params` 统一盖 `_meta`：`protocolVersion`、`clientInfo {name: expert-chat, version: 3.5.0}`、`clientCapabilities: {}`（`:356-366`）。
- 请求头：`Content-Type`、`Accept: application/json, text/event-stream`、`MCP-Protocol-Version`、`Mcp-Method`、`Mcp-Name`、可选 `Authorization: Bearer`（`:376-384`）。
- 结果取 `envelope['result']`；`envelope['error']` 直接转 `McpClientException`（`:407-417`）。

本地 stdio 传输：

- 每行一条 JSON-RPC；`stdout` UTF-8 解码，单条上限 `maxMessageChars = 16 MB`（`stdio_transport_io.dart:31`、`:105-152`）。
- 启动时发 `initialize`，`protocolVersion: '2025-11-25'`，`clientInfo {name: expert-chat, version: 3.6.0}`（`:75-84`）；接受 `2024-11-05 / 2025-03-26 / 2025-06-18 / 2025-11-25`（`:85-92`）。
- 成功后再写一条 `notifications/initialized`（`:96`）。
- 收到服务端请求时：`ping` 回 `result: {}`，其它回 `-32601`（`:121-134`）。
- 取消发 `notifications/cancelled {requestId, reason: 'User stopped'}`（`:177-181`）。
- `stderr` 只排空、不存储（`:73`）。

### 3.3 工具发现 / 列举

`discover` 的 HTTP 路径先调 `server/discover` 取 `_meta["io.modelcontextprotocol/serverInfo"]`（`mcp_client.dart:132-148`），本地路径直接用子进程 `initialize` 返回的 `serverInfo`（`:139-146`）。随后循环 `tools/list` 分页：`cursor`/`nextCursor`，游标去重且上限 50，超限抛 `MCP 工具分页无效或过多`（`:150-171`）。

模型可见性过滤与重名（`lib/domain/mcp/mcp_host_tools.dart`）：

| 集合 | 内容 | 作用 |
| --- | --- | --- |
| `internalNames`（`:45`） | `begin_upload`、`append_upload`、`finish_upload`、`abort_upload` | 客户端内部，不进模型提示 |
| `clientAdaptedNames`（`:52`） | `edit_document`、`convert_document`、`inspect_document` | 用附件适配器替代原始 schema |
| `reservedNames`（`:58`） | `web_search`、`fetch_url`、`generate_image`、`analyze_image` + 上面两组 | 重名避让 |
| `modelFacing(...)`（`:71`） | 过滤上面两组 | 文档 MCP 暴露面 |
| `mergeForModel(...)`（`:84`） | 文档工具优先，再接已启用且已发现的自定义服务 | 统一路由表 |
| `_uniqueName`（`:128`） | 冲突改 `{slug}__{name}`，再冲突 `{slug}2__{name}` | 保持前缀稳定 |

### 3.4 超时与错误映射

| 场景 | 结果 | 位置 |
| --- | --- | --- |
| HTTP 401/403 | `MCP Server 鉴权失败：请检查 MCP Token`（`unauthorized`） | `mcp_client.dart:394-399` |
| HTTP 4xx | 优先取 `error.message`，否则 `MCP HTTP 请求失败（status）` | `:401-406` |
| HTTP 5xx | `文档服务暂时不可用（HTTP n）…`（`service_unavailable`） | `:421-426` |
| 连接/收发超时 | `MCP 请求超时：请检查服务器或增大超时时间` | `:427-431` |
| 连接失败 | `无法连接 MCP Server：请检查地址和网络` | `:432-434` |
| 本地进程启动失败 | `无法启动本地 MCP：请检查程序路径、参数及运行环境`（`local_connection_failed`） | `:99-102`、`:121-124` |
| 本地请求失败 | `local_request_failed`；连接已死则移除并关闭 | `:343-352` |
| stdio 超时 | `MCP 请求超时；未自动重试，请核验目标状态` | `stdio_transport_io.dart:172` |
| stdio 进程退出 / 输出损坏 | `本地 MCP 进程已退出…` / `MCP 标准输出包含无效 JSON-RPC 数据` | `:74`、`:149` |
| `tools/call` 返回 `isError` | 抛 `McpClientException(text, code: structuredContent['code'] ?? 'tool_error')` | `mcp_client.dart:282-289` |
| 电脑操作执行后核验失败 | `操作可能已执行，但无法核验结果…`（`outcome_unknown`） | `mcp_client.dart:228-233` |

超时来源是 `GatewayConfig.requestTimeout`（HTTP 与本地 `initialize/request` 共用）。

### 3.5 可启动的服务 / 进程清单

应用只有**一处** `Process.start`（`lib/domain/mcp/stdio_transport_io.dart:51`），命令与参数来自用户保存的 `McpProcessConfig`，不经 shell 拼接。代码内没有硬编码要拉起的脚本；可确定的具体条目：

| 条目 | 命令 / 地址 | 触发点 |
| --- | --- | --- |
| Cua Driver（Windows 电脑操作预设） | `%LOCALAPPDATA%\ExpertChat\drivers\cua-0.28.0\cua-driver.exe`，参数 `mcp`、`--direct` | 设置页「填入 Cua Driver 电脑操作配置」按钮（`lib/features/settings/widgets/mcp_settings_widgets.dart:95-107`）；安装脚本 `scripts/install_computer_use_driver.ps1` |
| 内置文档 MCP（HTTP） | 默认 `http://127.0.0.1:8790/mcp`（`lib/data/gateway_config.dart:162`）；独立可执行 `server/dist/expert-chat-mcp/expert-chat-mcp[.exe]`，源码启动为 `uvicorn mcp_server.app.main:app` | 设置页「连通测试 / 发现工具」（`lib/features/settings/settings_page.dart:185`） |
| 任意用户自定义 MCP | 用户填写的可执行文件 + 参数 + 工作目录，或 HTTP(S) 地址 | 「添加 MCP 服务器」（`mcp_settings_widgets.dart:213`） |
| 任意用户自定义 MCP（HTTP） | 自定义 `baseUrl` + Token | 同上 |

`stopLocalServers()` 只在用户停止、回合 `finally`、客户端 `close()`、或配置变更时调用；Gateway 上的持久任务不受影响。

---

## 4. 上下文组装

### 4.1 `ContextWindowManager` 公开 API

```dart
// lib/domain/context/context_window_manager.dart:68
class ContextWindowManager {
  const ContextWindowManager();

  static const int maxSummaryTokens = 700;                     // :75
  int estimateTextTokens(String text);                         // :80
  int estimateMessageTokens(LlmRequestMessage message);        // :93
  int estimateMessagesTokens(Iterable<LlmRequestMessage> messages); // :117
  int estimateStoredMessagesTokens(Iterable<ChatMessage> messages); // :120
  ContextWindowResult manage(List<LlmRequestMessage> messages, ContextPrefs prefs); // :133
}
```

```dart
// :52
class ContextWindowResult { final List<LlmRequestMessage> messages; final ContextWindowReport report; }
// :9
class ContextWindowReport {
  final int originalTokens;
  final int sentTokens;
  final int inputBudgetTokens;
  final int droppedMessages;
  final bool truncated;
  final bool summaryInjected;
  bool get managed;            // 三者任一
  double get fraction;
  String get userFacingNote;   // 中文提示，用于 tooltip
}
```

`ContextPrefs`（`lib/data/context_prefs.dart`）：`enabled`（默认 true）、`contextWindowTokens`（256000）、`reservedOutputTokens`（4096）、`maxHistoryMessages`（24）；`inputBudgetTokens = (window - reserved).clamp(1024, window)`。

### 4.2 预算算法

估计器（`context_window_manager.dart:80-115`）：

| 项 | 规则 |
| --- | --- |
| 文本 | 非 ASCII 每字符 1 token；ASCII 连续段 `ceil(n/4)` |
| 每条消息 | `+6` 固定开销 |
| 推理链 | 原文计入，不裁剪 |
| 图片 | `imageDataUrls.length + imageFileIds.length` 每张 1200 |
| 工具调用 | `name + argumentsJson` 按文本估算 |
| `responseOutputItems` | 有值时以 `jsonEncode` 整体计价，替代正文/工具字段 |
| 存储消息 | 正文 + 附件文本；有数据图片按 1200 |

`manage` 四阶段（`:133-288`）：

| 阶段 | 规则 |
| --- | --- |
| 0 拆分 | 只有**开头连续 run 的 system 消息**归管理器所有；其余（含中途插入的搜索上下文）按协议单元分组 |
| 协议单元分组 | `assistant(toolCalls) + 紧随的 tool 消息` 作为一个不可分单元（`:338-360`） |
| 1 条数上限 | 从新到旧累计到 `maxHistoryMessages`；强制保留"当前用户单元"（排除 `isToolImageObservation`） |
| 2 system 打包 | 合并成一条；上限 `floor(budget * 0.45).clamp(256, budget)`；超限用 `_clipMiddle`（保留 65% 头 + 35% 尾） |
| 3 token 打包 | `remaining = budget - system`；若当前用户单元不是最后一条先预留；再从新到旧按单元装填。装不下的"最新单元"用 `_clipUnit` 裁剪而不是丢弃协议字段，并标记 `truncated` |
| 4 摘要注入 | 为摘要预留 `floor(remaining * 0.12).clamp(0, 700)`；对已丢弃单元生成**抽取式**摘要（无 LLM 调用），预算 `< 40` token 则不注入 |

输出顺序固定为：`managedSystem → summary? → 保留的对话单元（旧→新）`。

`manage` 每轮都会重跑：初次请求前（`generation.dart:581`）、预算耗尽整理时（`streaming.dart:118-121`）、每批工具结果之后（`streaming.dart:379-385`）。超过预算不会被静默截断，而是抛出/报错：

- 初次：`当前消息和图片超过上下文预算…`（`generation.dart:614-633`）
- 工具轮：`工具结果超过上下文预算…`（`streaming.dart:389`）

### 4.3 `RequestContextBuilder` 组装的章节顺序

```dart
// lib/domain/chat/request_context_builder.dart:79
PreparedRequestContext prepare({
  required Conversation conversation,
  required String assistantId,
  required ContextPrefs contextPrefs,
  bool nativeVision = false,
  bool imageToolAvailable = false,
  RequestContextNotes notes = const RequestContextNotes(),
  ChatSkillRoute? chatRoute,
  String fallbackPrompt = '',
  String studySystemPrompt = '',
  StoryRequestContext story = const StoryRequestContext(),
});
```

```dart
// :15
class RequestContextNotes {
  const RequestContextNotes({
    this.project = '', this.memory = '', this.search = '',
    this.image = '', this.vision = '', this.tools = '', this.recovery = '',
  });
}
// :53
class PreparedRequestContext {
  final List<LlmRequestMessage> messages;   // unmodifiable
  final ContextWindowReport report;
  final bool exceedsBudget;
  final bool proseTask;
  final List<WorldInfoHit> worldInfoHits;
}
```

**普通 chat / study 模式的最终顺序**（由 `test/request_context_builder_test.dart:73-104` 固化）：

| # | 章节 | 来源 |
| --- | --- | --- |
| 1 | `project` | 项目资料快照（system） |
| 2 | `tools` | `ClientToolPrompt.build(...)` |
| 3 | `vision` | 预识图结果（工具不可用时） |
| 4 | `image` | 预生成配图说明 |
| 5 | chat preset | `chatPresetPrompt(...)`：技能提示词，否则 `fallbackPrompt.trim()`；study 模式为空 |
| 6 | `memory` | 本地记忆召回 |
| 7 | study system | `StudyRequestContext.build(...)`（仅 study） |
| 8 | 历史 | `conversation.activePath`，排除 `assistantId` 占位与空 assistant |
| 9 | `search` | **插在最后一条消息之前**（即最新用户轮之前） |
| 10 | `recovery` | 追加在末尾（"只利用已有结果回答"） |

**story / ensemble 模式**：`StoryPromptAssembler.buildSystemPrefix` 返回 `messages`（前缀，含世界书/角色/大纲）、`postHistoryMessages`（尾部动作指令）、`worldInfoHits`；顺序为
`project → prefix.messages → [memory, image, vision, tools] → 历史 → prefix.postHistoryMessages → recovery`。

`proseTask` 判定：story 模式取 `story.intent?.writesProse ?? true`；chat 模式为"技能 id 是 `translate` 或 `writing`"（`request_context_builder.dart:155-158`）。

附件展开（`request_context_builder.dart:196`）：

```dart
static LlmRequestMessage requestMessage(ChatMessage m, {required bool vision, bool imageToolAvailable = false});
```
- 文本附件内联为 `【文件：名】 + 文本`，超长标注 `…（内容过长，已截断）`；
- 图片：`vision && hasImageData` 走 `imageDataUrls`，否则写文字占位；工具可用时提示调用 `analyze_image`；
- `LlmLayoutDocument.needsLayoutRecognition(name)` 的附件附带原始字节，供官方 Files API 布局识别。

`PreparedRequestContext.messages` 与 `worldInfoHits` 均为 `List.unmodifiable`，存储会话不被修改。

### 4.4 截断策略

| 场景 | 行为 | 位置 |
| --- | --- | --- |
| system 超 45% 预算 | 中间裁剪，标记文本 `[部分系统上下文已裁剪]` | `context_window_manager.dart:444-456` |
| assistant / system 文本 | 保头裁尾，标记 `[后续内容已因上下文限制裁剪]` | `:418-429` |
| tool / user 文本 | 保尾裁头，标记 `[较早内容已因上下文限制裁剪]` | `:431-442` |
| 协议字段 | `toolCalls / reasoningContent / images / responseOutputItems` 永不裁剪 | `_fixedMessageTokens`（`:100`）、`_clipMessage`（`:397`） |
| 摘要 | 每行 100 字素；tool 结果正文只留 80 字素 | `:78`、`:320-324` |
| 裁剪单位 | 按字素（grapheme）二分，避免切碎 emoji / 代理对 | `_takeWithin`（`:458-476`） |

---

## 5. 搜索抽象与实现

```dart
// lib/domain/tools/search_provider.dart:70
abstract class SearchProvider {
  Future<List<SearchResult>> search(String query, {int maxResults = 8, CancelToken? cancelToken});
}

// :16
class SearchResult {
  const SearchResult({required this.title, required this.url,
      this.snippet = '', this.content = '', this.statusCode});
  String get bestText;   // content 优先，其次 snippet
}

// :40
enum SearchBackend { provider, duckduckgo, tavily, bocha, exa }
```

| 后端 | 实现 | 端点 | Key | 备注 |
| --- | --- | --- | --- | --- |
| `provider` | 不在客户端执行，转发给 Responses API 托管搜索 | 由 `LlmConfig.baseUrl` 决定 | 无 | `isProviderHosted`；`HttpSearchProvider.search` 直接抛异常说明（`search_provider.dart:182-187`） |
| `duckduckgo` | `_duckduckgo`（`:235`） | `html.duckduckgo.com/html/`、`lite.duckduckgo.com/lite/`（`:253`） | 无 | 先 POST 两端点，停 700ms 后 GET 重试；零解析结果抛 `SearchUnavailableException`（`:82`） |
| `tavily` | `_tavily`（`:601`） | `api.tavily.com/search` | Bearer | `advanced` + `include_raw_content: text` + `include_answer`；答案作为 `综合摘要`，URL 固定 `https://tavily.com/` |
| `bocha` | `_bocha`（`:647`） | `api.bochaai.com/v1/web-search` | Bearer | 取 `data.webPages.value`，`summary` 与 `snippet` 取长者 |
| `exa` | `_exa`（`:687`） | `api.exa.ai/search` | `x-api-key` | `type: auto`，正文 8000 字符、highlights 2000 |

编排层：

| 类型 | 位置 | 职责 |
| --- | --- | --- |
| `ToolEngine` | `lib/domain/tools/tool_engine.dart:28` | 2 分钟 TTL、最多 16 条查询的内存缓存；`runSearch(...)`（`:154`）、`runFetchUrls(...)`（`:289`） |
| `SearchToolExecutor` | `lib/domain/tools/search_tool_executor.dart:29` | 校验工具名、参数、URL 白名单，拼 `SearchToolResult` |
| `SearchOrchestrator` | `lib/domain/tools/search_orchestrator.dart:36` | 给无工具模型用的"搜索大脑"多轮检索 |
| `SearchContext` | `tool_engine.dart:11` | `contextText` + `citations` |

`ToolEngine` 预算常量：`defaultMaxResults = 8`、`maxResultsCap = 12`、`perSourceChars = 5000`、`minSourceChars = 40`、`maxTotalChars = 24000`（`tool_engine.dart:54-58`）。

`SearchOrchestrator.run`（`search_orchestrator.dart:56`）：

```dart
Future<SearchOrchestration> run({
  required LlmConfig brainConfig,
  required List<LlmRequestMessage> history,
  required String userQuery,
  required bool force,
  int maxRounds = 3,
  int maxResults = ToolEngine.defaultMaxResults,
  int startIndex = 1,
  SearchActivityListener? onActivity,
  CancelToken? cancelToken,
});
```
- 规划器只允许 `web_search`，每轮最多 2 次（`maxQueriesPerRound`，`:44`），最多 6 条历史 × 400 字符；
- 自动模式可回 `NONE`（`searched == false`）；强制模式若规划器不搜，则 `_directSearch` 兜底；
- 规划器整体失败且无结果时同样降级为单次直接搜索；全部失败才向上抛。

安全边界：`HttpSearchProvider.isSafeHttpUrl`（`:802`）拒绝非 http(s)、userInfo、`localhost/.local/.internal`、非 Web 端口（`:775-798`）、私网/回环/链路本地/组播等字面量 IP；主机名在 `_validateFetchTarget`（`:552`）里 DNS 解析后逐个校验，再由 `PinnedPageClient.pinHost` 固定地址（`lib/domain/tools/pinned_page_client_io.dart:25`），代理一律禁用（`:32-36`）。页面读取限制：1 MB、12000 字符提取、3 并发、15s 空闲超时、最多 3 次重定向（`search_provider.dart:118-127`）。

---

## 6. 文件 / 附件摄取与上传目录

### 6.1 附件摄取

```dart
// lib/domain/tools/attachment_ingestor.dart:10
class FileIngestSource {
  const FileIngestSource({required this.name, this.extension, this.path,
      this.bytes, this.reportedSize, this.stream, this.loadBytes});
}

// :30
class AttachmentIngestResult {
  final List<Attachment> attachments;
  final int tooMany, tooLarge, overTotal, unreadable;
  final bool cancelled;
}

// :51
class AttachmentIngestor {
  const AttachmentIngestor({required this.parser});
  Future<AttachmentIngestResult> ingest(List<FileIngestSource> sources, {
    required int slots, required int existingBytes, required bool Function() isCurrent,
  });
}
```

| 限制 | 值 | 位置 |
| --- | --- | --- |
| 单次附件数 | 8（`maxAttachments`） | `attachment_ingestor.dart:55` |
| 单文件 | 10 MB | `:56` |
| 合计 | 48 MB | `:57` |
| 文档扩展名 | `pdf/docx/xlsx/pptx/txt/md/csv/tsv/json` | `:58-68` |
| 图片扩展名 | `png/jpg/jpeg/gif/webp/bmp` | `:69` |
| 图片重编码上限 | 5 MB | `file_parser.dart:59` |
| 解析文本上限 | 60000 字符（超出置 `truncated`） | `file_parser.dart:37` |
| 原始解析上限 | 15 MB | `:42` |
| ZIP 防护 | 2000 条目 / 单条 20 MB / 解压 50 MB / 压缩比 1000 | `:47-55` |

```dart
// lib/domain/tools/file_parser.dart:79
Future<Attachment> parseAsync({required String name, required String mimeType,
    required int sizeBytes, required Uint8List bytes});
// :95
Attachment parse({required String name, required String mimeType,
    required int sizeBytes, required Uint8List bytes});
// :63
static Future<Uint8List> readBytesWithLimit(Stream<List<int>> stream, {required int maxBytes});
```

`parse` 不抛异常：失败写 `Attachment.parseError`；成功写 `text`，并在可编辑文档上保留 `imageBase64` 原始字节（供 `edit_document` 与长任务）。`parseAsync` 用 `Isolate.run` 离开 UI isolate。

### 6.2 上传目录

```dart
// lib/domain/tools/upload_directory.dart:12
class UploadDirectoryBrowser {
  const UploadDirectoryBrowser();
  bool get supported;
  Future<UploadDirectory?> restore();                                    // :17
  Future<UploadDirectory?> choose();                                     // :19
  Future<UploadDirectory> list({required String root, required String uri});  // :21
  Future<Uint8List?> readBytes({required String root, required UploadDirectoryEntry entry}); // :24
}
```

```dart
// lib/domain/tools/upload_directory_models.dart:3
class UploadDirectoryEntry {
  final String uri, name;
  final bool isDirectory;
  final int sizeBytes;
  final DateTime modifiedAt;
  final String mimeType;
  String get extension;   // 扩展名优先，其次按 MIME 反推
}
// :44
class UploadDirectory { final String root, uri, name; final List<UploadDirectoryEntry> entries; }
```

| 平台 | 实现 | 选择 | 读取 |
| --- | --- | --- | --- |
| Android | `MethodChannel('expert_chat/upload_directory')`（`upload_directory_io.dart:12`） | `choose` 返回 SAF 目录描述 | `read` 返回字节；`restore` 恢复上次授权 |
| Windows / macOS / Linux | `FilePicker.getDirectoryPath` | 解析符号链接后保存绝对路径 | 逐块读，超过 10 MB 抛 `FileReadLimitExceeded` |
| Web | stub（`upload_directory_stub.dart`） | 不支持 | 抛 `UnsupportedError` |

磁盘布局：应用**不创建私有目录结构**，只在 `SharedPreferences` 记住桌面端所选根路径（键 `attachment_upload_directory`，`upload_directory_io.dart:13`）；Android 端记住 SAF 授权。桌面端读取前用 `_withinRoot` 双重 `resolveSymbolicLinks` 校验，越界抛 `文件不在所选目录内`（`:62-72`）；列表不跟随目录链接（`:88-91`）。排序规则：目录优先 → 修改时间降序 → 名称升序（`upload_directory_models.dart:58`）。

---

## 7. 状态层接口

### 7.1 `ChatController`

```dart
// lib/state/chat_controller.dart:564
class ChatController extends _ChatControllerBase
    with ChatMutations, ChatTools, ChatStreaming, ChatGeneration,
         ChatMedia, ChatTurns, ChatSessions, ChatTaskRecovery {}

// :575
final chatControllerProvider = AsyncNotifierProvider<ChatController, ChatState>(ChatController.new);
```

`_ChatControllerBase`（`:113`）持有唯一 kernel：`GenerationExecution _execution`、`ConversationPersistence _persistence`、`LongTaskRunner _longTasks`、流式视图状态（`_streamFollowingTail / _streamThinkingExpanded / _streamHasLiveContent / _appInBackground`）、`_deletedWhileStartingIds`。

公开 API 汇总：

| 分组 | 成员 | 位置 |
| --- | --- | --- |
| 会话选择 | `Future<void> selectConversation(String id)` | `chat_controller.dart:511` |
| 会话 | `void newConversation({String? projectId})`、`Future<void> newStudyConversation(...)`、`Future<void> newDirectorStoryConversation(...)`、`Future<void> newEnsembleConversation(...)`、`Future<void> renameConversation(...)`、`Future<void> deleteConversation(...)`、`Future<void> assignProject(...)`、`Future<void> deleteProject(...)` | `lib/state/chat/sessions.dart:104/18/256/352/786/802/129/145` |
| 剧情/群聊 | `Future<void> advancePlot()`、`Future<void> continueCurrentScene()`、`Future<void> ensembleNextTurn({String? forceCharacterId, String? conversationId})`、`Future<void> ensembleAutoPlay({int rounds = 6})`、`void updateStoryMeta({...})`、`void adjustPlotCursor(int delta)` | `sessions.dart:495/499/594/669/429/483` |
| 输入框偏好 | `void toggleDeepThink()`、`void setReasoningEffort(...)`、`void toggleSearch()`、`void toggleImageGenMode()`、`void setImageGenMode(...)`、`void setWorkMode(bool)`、`void setCustomMcpServerIds(List<String>)`、`void applyComposerPrefs({...})` | `sessions.dart:691/695/704/735/739/747/760/714` |
| 生图 | `Future<bool> generateImage(String prompt, {List<Attachment> referenceImages = const []})`、`Future<bool> regenerateImageVersion(GenerationRecord record)` | `lib/state/chat/media.dart:11/17` |
| 恢复 | `void requestTaskAnswer(String convoId, String msgId)`、`Future<void> answerFromResults(...)`、`Future<void> retryTaskStep(String convoId, String msgId, String stepId, {bool confirmedPaidRequest = false})` | `lib/state/chat/task_recovery.dart:5/16/70` |

### 7.2 mixin 职责

| mixin | 依赖 | 职责 | 位置 |
| --- | --- | --- | --- |
| `ChatMutations` | `_ChatControllerBase` | 消息级写入：`_updateAssistant`、`_setCitations`、`_upsertSearchActivity`、`_recordToolResult`、`_appendAssistantAttachment`、`_recordContextReport` | `lib/state/chat/mutations.dart:5` |
| `ChatTools` | `ChatMutations` | 工具派发表、预算/活动接线、文档与 MCP 执行器构造 | `lib/state/chat/tools.dart:3` |
| `ChatStreaming` | `ChatTools` | 多轮工具循环、流消费、展示器、收尾与错误横幅 | `lib/state/chat/streaming.dart:3` |
| `ChatGeneration` | `ChatStreaming` | 回合装配：能力判定、前置搜索/识图/配图、上下文组装、`_streamAnswer` 调用 | `lib/state/chat/generation.dart:3` |
| `ChatMedia` | `ChatGeneration` | 纯生图回合（不经聊天模型） | `lib/state/chat/media.dart:3` |
| `ChatTurns` | `ChatMedia` | 公开回合入口、分支切换、长任务写回 | `lib/state/chat/turns.dart:3` |
| `ChatSessions` | `ChatTurns` | 会话 CRUD、故事/群聊/学习会话、输入框偏好 | `lib/state/chat/sessions.dart:3` |
| `ChatTaskRecovery` | `ChatSessions` | 用已有资料继续、单步重试 | `lib/state/chat/task_recovery.dart:4` |

### 7.3 UI 如何观察

- 细粒度：`ref.watch(chatControllerProvider.select(_ChatScaffoldSlice.from))`（`lib/features/chat/chat_page.dart:1743`，切片定义在 `:63-139`），只比较标量与拼接字符串，避免每条流消息重建整页。
- 副作用：`ref.listen(chatControllerProvider, ...)`（`:1749`）处理切换会话、语音、自动滚动。
- 命令：`ref.read(chatControllerProvider.notifier)` 调 `stopAndWait`、`sendMessage` 等（`:365`、`:744`）。
- 消息内容：`activePath`（`lib/data/models.dart:864`）由 `activeChildren` 推导，分支切换只改这一张映射。

### 7.4 持久化

`ConversationPersistence`（`lib/domain/chat/conversation_persistence.dart:13`）串行化所有写入，避免旧快照覆盖新快照：

| 方法 | 签名 | 用途 |
| --- | --- | --- |
| 入队 | `Future<void> enqueueWrite(Future<void> Function() operation)` | `:48` |
| 当前会话 | `Future<void> persist()` | `:58` |
| 指定会话 | `Future<void> persistById(String convoId)` | `:68` |
| 标题 | `Future<void> persistTitle(Conversation conversation)` | `:78` |
| 不等待 | `void persistSoon(Future<void> write)` | `:93` |
| 回合收尾 | `Future<void> persistSafely(String convoId)` | `:108` |
| 流检查点 | `void checkpointSoon(String conversationId)`（同会话去重） | `:116` |

---

## 8. 值得注意的耦合与歧义

1. **两条执行路径不共享 `GenerationExecution`**。`sendLongDocumentTask` 在 `finally` 里立即 `_finishStarting()`，而 `LongTaskRunner.run` 是 `unawaited` 的（`turns.dart:240-243`）。长任务运行期间 `_execution.isActive` 已为 false，理论上可以再开一个普通回合；两套"正在生成"判定（`_s.isStreaming` 与 `_execution.isActive`）对此的覆盖不一致。

2. **工具派发依赖字符串匹配**。`tools.dart:57-137` 的 if/else 链与 `McpHostTools.reservedNames` 必须手工保持同步；新增内置工具若忘记加入 `reservedNames`，自定义 MCP 可能抢占同名工具。

3. **活动步骤匹配是启发式的**。`_recordToolResult` 依次尝试 `call.id`、`name+argumentsJson`、最后按 `kind` 兜底（`mutations.dart:49-68`）。同一回合多次同类工具调用且执行器未盖戳时，结果可能挂到错误的步骤上。

4. **两套 token 估计器**。`ContextWindowManager.estimateTextTokens` 按 `runes`，`StreamUiCoalescer.estimateStreamTokens` 按 `codeUnits`（`stream_ui_coalescer.dart:5`）。一个是预算口径，一个是刷新节奏，数值不可互相引用。

5. **MCP 有两条协议时间线**。HTTP 固定 `2026-07-28`、`clientInfo 3.5.0`；stdio 请求 `2025-11-25`、`clientInfo 3.6.0` 并接受四个旧版本（`mcp_client.dart:10`、`:360-364`；`stdio_transport_io.dart:75-92`）。对同一个服务，两条路径的可见能力可能不同。

6. **本地 MCP 生命周期是"每回合"的**。`stopLocalServers()` 在 `stop()` 与 `_streamAnswer` 的 `finally` 都会执行，因此跨回合的对话框/窗口观察状态不存在；电脑操作策略以 90s 窗口和"一次动作即失效"补足（`computer_use_policy.dart:125-141`）。

7. **提供商托管搜索与客户端搜索并存**。`provider` 后端只在 Responses 流内生效；不支持时 `_generate` 会静默回退到 `duckduckgo`（`generation.dart:336-339`）并只给一条横幅提示，用户设置与实际后端可能不一致。

8. **`ContextWindowManager` 只管理开头连续 system**。搜索上下文被刻意插在最新用户轮之前（`request_context_builder.dart:117-122`），因此它不受 45% system 上限保护，可能与历史消息争抢预算；这属于设计意图，但阅读时容易误判为遗漏。

9. **文档工具名同时存在于三层**：`DocumentEditTools`（客户端 schema）、`McpHostTools.clientAdaptedNames`（过滤表）、服务端 `mcp_protocol.py` 的实际工具。名称或参数任一改动都需三处同步。

10. **`proseTask` 只影响思考档位**，不改变工具可用性；但 `ToolLoopPolicy` 与 `LlmRequestPolicy` 对"是否给工具"有重复判定（`tool_loop_policy.dart:23` 直接转发 `llm_request_policy.dart:62`），修改时需注意调用方还依赖 `round < maxRounds - 1`。
