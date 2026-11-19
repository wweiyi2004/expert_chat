# 01 · LLM 与网络边界接口清单

> 分支：`fix/post-rollback-bugs`。范围：`lib/domain/llm/*`、`lib/domain/gateway/*`、`lib/data/gateway_config.dart`、`lib/data/provider_profile.dart`、`lib/data/jev_config.dart`，以及 `lib/data/media_api_config.dart` 中与"服务商配置"相关的部分（媒体端点本身见 05 文档）。
> 只记录**对外接口与线路事实**；不复制实现。所有签名照抄源码，标注 `file:line`（相对仓库根）。

---

## 0. 总览

```
UI / 控制器
  └─ ref.read(llmProvider)            core/providers.dart:178
       └─ DeepSeekReasoningGuard       domain/llm/deepseek_reasoning_guard.dart:11
            └─ UsageTrackingLlmProvider domain/llm/usage_tracking_llm_provider.dart:9
                 └─ RoutingLlmProvider  domain/llm/routing_llm_provider.dart:13
                      ├─ OpenAiCompatibleProvider   → POST {baseUrl}/chat/completions
                      ├─ ResponsesApiProvider       → POST {baseUrl}/responses
                      └─ OpenAiCompatibleFilesClient→ POST {baseUrl}/files（仅官方 DeepSeek）
```

`LlmProvider` 是唯一的 LLM 抽象（`domain/llm/llm_provider.dart:440`），共有 5 个实现（3 个装饰/路由层 + 2 个协议客户端），构成一条单向装饰链。调用方（`state/chat/streaming.dart:151` 等）只认识 `Stream<ChatChunk>`。

| 层 | 类 | 职责 | 构造位置 |
|---|---|---|---|
| 守卫 | `DeepSeekReasoningGuard` | 思考超时/超长/无正文的截断与一次非思考重试 | `core/providers.dart:180` |
| 计量 | `UsageTrackingLlmProvider` | 抓取终止 `usage` chunk，写入本地账本 | `core/providers.dart:181` |
| 路由 | `RoutingLlmProvider` | 先补 `file_id`，再按 `useServerWebSearch` 选协议 | `core/providers.dart:182` |
| 协议 | `OpenAiCompatibleProvider` | Chat Completions SSE | `routing_llm_provider.dart:18` |
| 协议 | `ResponsesApiProvider` | Responses API SSE + 托管 `web_search` | `routing_llm_provider.dart:19` |
| 上传 | `OpenAiCompatibleFilesClient` | 官方 DeepSeek Files API | `routing_llm_provider.dart:20` |

其他独立网络客户端（不走 `llmProvider` 链）：`DeepSeekBalanceClient`、`JevClient`、`LongTaskGatewayClient`、`GatewayClient`（内部走 `McpClient`）、`GatewayAuthService`、`ModelConnectionTester`（复用 `llmProvider`）、`OpenAiCompatibleMediaProvider`（媒体，见 05）。

---

## 1. 接口与抽象类

### 1.1 `LlmProvider` — `domain/llm/llm_provider.dart:440`

```dart
abstract class LlmProvider {
  Stream<ChatChunk> streamChat({                        // :441
    required LlmConfig config,
    required List<LlmRequestMessage> messages,
    List<ToolSpec>? tools,
    bool? thinking,
    ReasoningEffort? reasoningEffort,
    String? forceToolName,
    CancelToken? cancelToken,
  });
}
```

语义约定：
- `tools == null || isEmpty` ⇒ 普通对话；`forceToolName` 仅在 `tools` 非空时生效。
- `forceToolName == kToolChoiceRequired`（`'required'`，`llm_provider.dart:415`）⇒ `tool_choice: required`；否则视为函数名。
- `thinking == null` ⇒ 不发送任何思考字段（非 DeepSeek 服务商默认）。
- `cancelToken` 必须能中断连接建立阶段（不仅是流读取阶段）。

### 1.2 实现清单

| 类 | 文件:行 | 构造签名 | 行为要点 |
|---|---|---|---|
| `OpenAiCompatibleProvider implements LlmProvider` | `openai_compatible_provider.dart:13` | `OpenAiCompatibleProvider({Dio? dio, Duration responseHeaderTimeout = const Duration(seconds: 30)})` `:14` | OpenAI 兼容 `/chat/completions`，SSE 单行 `data:` 或跨行合并 |
| `ResponsesApiProvider implements LlmProvider` | `responses_api_provider.dart:17` | `ResponsesApiProvider({Dio? dio, Duration responseHeaderTimeout = const Duration(seconds: 30)})` `:18` | `POST /responses`，`event:`+`data:` 事件；托管 `web_search`、引用、`responseOutputItems` |
| `RoutingLlmProvider implements LlmProvider` | `routing_llm_provider.dart:13` | `RoutingLlmProvider({OpenAiCompatibleProvider? chatCompletions, ResponsesApiProvider? responses, OpenAiCompatibleFilesClient? files})` `:14` | 先 `attachFileIds`；`config.useServerWebSearch ? responses : chat` |
| `UsageTrackingLlmProvider implements LlmProvider` | `usage_tracking_llm_provider.dart:9` | `UsageTrackingLlmProvider({required LlmProvider delegate, required LlmUsageRecorder onUsage})` `:10` | 转发所有 chunk；流结束后对**最后一个非空** `usage` 调 `onUsage(config, usage)` |
| `DeepSeekReasoningGuard implements LlmProvider` | `deepseek_reasoning_guard.dart:11` | `DeepSeekReasoningGuard({required LlmProvider delegate, Duration reasoningTimeout = LlmRequestPolicy.reasoningTimeout, int maxReasoningChars = LlmRequestPolicy.maxReasoningChars, Duration recoveryTimeout = LlmRequestPolicy.recoveryTimeout, int maxRecoveryChars = LlmRequestPolicy.maxRecoveryChars})` `:12` | 非 `config.isDeepSeek` 直接透传；DeepSeek 最多 2 次尝试 |

### 1.3 非 `LlmProvider` 的独立接口/服务

| 类 | 文件:行 | 公开方法（精确签名） |
|---|---|---|
| `OpenAiCompatibleFilesClient` | `openai_compatible_files_client.dart:15` | `Future<List<LlmRequestMessage>> attachFileIds({required LlmConfig config, required List<LlmRequestMessage> messages, CancelToken? cancelToken})` `:26`；`Future<String> uploadDataUrl({required LlmConfig config, required String dataUrl, CancelToken? cancelToken})` `:107`；`Future<String> uploadBytes({required LlmConfig config, required Uint8List bytes, required String filename, required String mimeType, String? purpose, CancelToken? cancelToken})` `:125`；`static String uploadPurposeFor(String filename)` `:101`；`static ({Uint8List bytes, String mimeType, String filename})? parseDataUrl(String dataUrl)` `:169` |
| `DeepSeekBalanceClient` | `deepseek_balance_client.dart:70` | `DeepSeekBalanceClient({Dio? dio})` `:71`；`Future<DeepSeekBalance> fetch({required LlmConfig config, CancelToken? cancelToken})` `:83` |
| `JevClient` | `jev_client.dart:42` | `JevClient({Dio? dio})` `:43`；`void close()` `:46`；`Future<JevChoice> choose({required String apiKey, required String model, required Object state, required String instructions, required Map<String,String> criteria, CancelToken? cancelToken, Duration timeout = const Duration(seconds: 3)})` `:48` |
| `LongTaskGatewayClient` | `long_task_gateway_client.dart:45` | `Future<String> uploadFile({required GatewayConnection connection, required Attachment attachment, required CancelToken cancelToken})` `:59`；`Future<LongTaskSnapshot> create({required GatewayConnection connection, required List<LongTaskInputMessage> messages, required List<String> fileIds, required CancelToken cancelToken, required String clientRequestId, String? instructions})` `:140`；`Future<LongTaskSnapshot> retrieve({required GatewayConnection connection, required String taskId, CancelToken? cancelToken})` `:191`；`Future<void> cancel({required GatewayConnection connection, required String taskId})` `:210`；`Future<void> deleteFile({required GatewayConnection connection, required String fileId})` `:227` |
| `GatewayClient` | `domain/gateway/gateway_client.dart:36` | `GatewayClient({Dio? dio, McpClient? mcp})` `:37`；`Future<GatewayCapabilities> discover({required GatewayConnection connection, CancelToken? cancelToken})` `:41` |
| `GatewayAuthService` | `domain/gateway/gateway_auth_service.dart:57` | `GatewayAuthService({Dio? dio, GatewayAuthBrowser? browser})` `:58`；`Future<GatewayAuthSession> signIn(GatewayConfig config)` `:66`；`Future<GatewayAuthSession> refresh(GatewayConfig config, GatewayAuthSession current)` `:128` |
| `ModelConnectionTester` | `model_connection_tester.dart:8` | `const ModelConnectionTester(LlmProvider provider, {Duration timeout = const Duration(seconds: 20)})` `:9`；`Future<Duration> check(LlmConfig config, {required CancelToken cancelToken})` `:18` |
| `ModelUsageStore` | `model_usage_store.dart:95` | `ModelUsageStore(SharedPreferences prefs)` `:96`；`List<ModelUsageRecord> get records` `:104`；`static String keyFor(String endpoint, String model)` `:111`；`ModelUsageRecord? find({required String endpoint, required String model})` `:114`；`List<ModelUsageRecord> forEndpoint(String endpoint)` `:117`；`ModelUsageRecord totals({String? endpoint})` `:124`；`void record({required String endpoint, required String model, required LlmUsage usage})` `:137`；`Future<void> clear({String? endpoint})` `:163`；`Future<void> flush()` `:175` |
| `LlmRequestPolicy`（静态策略） | `llm_request_policy.dart:5` | 见 §6.1 |
| `ModelCatalog` / `ModelCapabilities` / `KnownModels` | `model_catalog.dart:70/5/50` | 见 §6.2 |

---

## 2. 装配与选择

### 2.1 LLM 链

`core/providers.dart:178`

```dart
final llmProvider = Provider<LlmProvider>((ref) {
  final usageController = ref.read(modelUsageControllerProvider.notifier);
  return DeepSeekReasoningGuard(
    delegate: UsageTrackingLlmProvider(
      delegate: RoutingLlmProvider(),
      onUsage: usageController.record,
    ),
  );
});
```

- `ModelUsageController.record(LlmConfig, LlmUsage)`（`core/providers.dart:153`）→ `ModelUsageStore.record(endpoint: config.baseUrl, model: config.model, usage)`。
- `llmProvider` 是**进程级单例**；`RoutingLlmProvider` 内部三个客户端也各创建一次，Dio 实例不会随配置变化重建。
- 设置页连接测试用 `modelConnectionTesterProvider`（`features/settings/model_setup_page.dart:12`），包同一个 `llmProvider`。

### 2.2 消费者（全部走同一条流）

| 调用点 | 用途 | 传参特征 |
|---|---|---|
| `state/chat/streaming.dart:151` | 主对话/工具循环 | 完整 `LlmRoundRequest`；多轮、工具、`forceToolName`、`cancelToken` |
| `state/study_controller.dart:594` | 学习模式文本补全 | 仅 system+user，无 tools |
| `domain/chat/chat_skill_router.dart:188` | 技能分类器 | `thinking: false`，10s 超时（JEV 路径 3s） |
| `domain/tools/search_orchestrator.dart:91` | 搜索大脑规划 | 工具循环 |
| `domain/tools/vision_tool_executor.dart:104` | 独立视觉 API | `config` 来自 `SettingsState.visionConfig` |
| `domain/memory/memory_candidate_service.dart:206` | 记忆候选 | 无工具 |
| `domain/research/research_copilot_service.dart:142` | 研究副驾 | 无工具 |
| `domain/story/story_ai_assist.dart:334` | 故事 AI 辅助 | 无工具 |
| `domain/media/image_prompt_optimizer.dart:22` | 生图提示词优化 | 无工具 |
| `domain/llm/model_connection_tester.dart:39` | 设置页连通性检查 | `serverWebSearch/forceServerWebSearch/allowReasoningRetry = false`，`thinking: false` |

### 2.3 配置对象如何产生

`SettingsState`（`lib/data/settings_state.dart:30`）是唯一的运行时配置源：

- `LlmConfig get config`（`:297`）= `LlmConfig(baseUrl: baseUrl, apiKey: apiKey, model: model)`，即**活动 profile** + 安全存储中的 Key + `selectedModel ?? chatModel`。
- `LlmConfig get visionConfig`（`:300`）显式注入 `ModelCapabilities(isReasoner:false, supportsTools:false, sendThinkingField:false, supportsVision:true)`。
- 回合级覆盖：`ChatController._configForTurn`（`state/chat_controller.dart:441`）→ `LlmRequestPolicy.selectModel`；随后 `config.copyWith(serverWebSearch: useProviderSearch, forceServerWebSearch: …)`（`state/chat/generation.dart:635`）。
- 搜索大脑配置在 `state/chat/mutations.dart:155` 单独构造：无 Key / 不支持 tools 时返回 `null`，调用方降级为单次搜索。
- 学习模式在 `state/study_controller.dart:585` 单独构造 `LlmConfig`。

---

## 3. 请求/响应数据模型

### 3.1 `LlmConfig` — `llm_provider.dart:13`

| 字段 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `baseUrl` | `String` | 必填 | 不含 `/chat/completions`；尾部 `/` 在发请求时剥掉 |
| `apiKey` | `String` | 必填 | 仅用于 `Authorization: Bearer`，不序列化 |
| `model` | `String` | 必填 | 请求体 `model` |
| `_capabilities` | `ModelCapabilities?` | `null` | `null` 时由 `capabilities` getter 用 `ModelCapabilities.resolve(model)` 推导 |
| `serverWebSearch` | `bool` | `false` | 希望使用托管联网 |
| `forceServerWebSearch` | `bool` | `false` | 联网·强制（`tool_choice: web_search`） |
| `allowReasoningRetry` | `bool` | `true` | `false` 时守卫不得重试（收尾轮/连接测试） |

派生 getter：`capabilities` `:48`、`isReady` `:51`、`isOfficialDeepSeek` `:54`、`isDeepSeek` `:57`、`useServerWebSearch`（`serverWebSearch && capabilities.supportsServerWebSearch`）`:61`；`copyWith` `:64`（显式 `capabilities` 覆盖只在传参时保留，换 model 会重新推导）。

### 3.2 消息与工具

| 模型 | 字段（类型/默认） | 序列化 |
|---|---|---|
| `ToolSpec` `:87` | `name:String`、`description:String`、`parameters:Map<String,dynamic>` | `toJson()` `:100` → `{type:'function', function:{name,description,parameters}}` |
| `ToolCall` `:112` | `index:int`、`id:String?`、`name:String?`、`argumentsJson:String=''` | `toOpenAiJson()` `:125` → `{id?, type:'function', function:{name?, arguments}}` |
| `ToolCallDraft` `:139` | `index:int`、`id/name`、`StringBuffer _arguments` | `merge(ToolCall)` `:147`、`build()` `:153`（缺 id 时生成 `call_${index}_${micros}`）、`static finalize(Map<int,ToolCallDraft>)` `:161`（按 index 排序、丢弃无名片段） |
| `LlmRequestMessage` `:302` | `role:MessageRole`、`content:String`、`reasoningContent:String?`、`toolCallId:String?`、`toolCalls:List<ToolCall>=[]`、`imageDataUrls:List<String>=[]`、`imageFileIds:List<String>=[]`、`documentFileIds:List<String>=[]`、`layoutDocuments:List<LlmLayoutDocument>=[]`、`responseOutputItems:List<Map<String,dynamic>>=[]`、`isToolImageObservation:bool=false` | `fromChatMessage` `:317`；`hasImageParts` `:345`；`hasRichParts` `:347`；`toOpenAiJson({bool includeReasoningContent = true})` `:380` |
| `LlmLayoutDocument` `:278` | `name:String`、`mimeType:String`、`bytes:Uint8List` | `static needsLayoutRecognition(String name)` `:289`（pdf/doc/docx/ppt/pptx） |

`toOpenAiJson` 的分支事实：
- 无富内容 ⇒ `content` 是纯字符串；有富内容 ⇒ parts 数组，顺序为 `text` → `file`(documentFileIds) → `file`(imageFileIds) → `image_url`(imageDataUrls)。
- `reasoning_content` 仅在 `includeReasoningContent` 且非空时发送（调用方按 `capabilities.isReasoner || sendThinkingField` 决定）。
- `tool_call_id`、`tool_calls` 条件发送。

### 3.3 `LlmUsage` — `llm_provider.dart:173`

字段：`inputTokens:int`、`outputTokens:int`、`cachedInputTokens:int=0`、`reasoningTokens:int=0`；`hasValues` `:186`。
解析器：
- `static LlmUsage? fromChatCompletions(dynamic raw)` `:192`：读 `prompt_tokens`、`completion_tokens`、`prompt_tokens_details.cached_tokens`、`completion_tokens_details.reasoning_tokens`；全 0 且无 `total_tokens` ⇒ `null`。
- `static LlmUsage? fromResponses(dynamic raw)` `:213`：`input_tokens`、`output_tokens`、`*_tokens_details`。
- 所有整数 clamp 到 `[0, 2^31]`。

### 3.4 `ChatChunk`（流事件） — `llm_provider.dart:245`

| 字段 | 类型 | 默认 | 来源 |
|---|---|---|---|
| `contentDelta` | `String?` | `null` | Chat `choices[0].delta.content` / Responses `response.output_text.delta.delta` |
| `reasoningDelta` | `String?` | `null` | Chat `delta.reasoning_content` 或 `delta.reasoning` / Responses `response.reasoning_text.delta.delta` |
| `toolCalls` | `List<ToolCall>?` | `null` | Chat `delta.tool_calls[]`；Responses 在终止 chunk 一次性给出完整 `function_call` 列表 |
| `finishReason` | `String?` | `null` | Chat `choices[0].finish_reason`；Responses 归一为 `stop` / `tool_calls` / `max_output_tokens` / `content_filter` / `incomplete` |
| `serverSearchActivity` | `SearchActivity?` | `null` | 仅 Responses（`web_search_call` 阶段） |
| `citations` | `List<Citation>?` | `null` | 仅 Responses（`url_citation` / `action.sources`） |
| `responseOutputItems` | `List<Map<String,dynamic>>?` | `null` | 仅 Responses 终止 chunk，下一次请求需原样回传 |
| `usage` | `LlmUsage?` | `null` | 通常仅终止事件 |

`SearchActivity` / `Citation` 定义在 `lib/data/models.dart`：`Citation` `:307`、`SearchActivityKind` `:356`、`SearchActivityStatus` `:360`、`SearchActivity` `:365`。`MessageRole.wire` 见 `models.dart:155-167`（`system|user|assistant|tool`）。

### 3.5 枚举

- `ReasoningEffort { low, high, max }`（`llm_provider.dart:419`）：`wire == name`；`label` 为 低/高/最大 `:426`；`fromWire` `:432` 把 `medium|xhigh|high` 与未知值统一映射到 `high`。
- `JevFailure { timeout, cancelled, unauthorized, rateLimited, invalidResponse, invalidRequest, unavailable }`（`jev_client.dart:5`）。

### 3.6 Gateway / 长任务模型

`lib/data/gateway_config.dart`：

| 类型 | 位置 | 关键字段（默认） |
|---|---|---|
| `GatewayCapabilityIds` | `:6` | `longTasks='long_tasks'`、`documentEdit='document_edit'`、`documentConvert='document_convert'` |
| `DiscoveredMcpTool` | `:12` | `name`、`description=''`、`inputSchema={}` |
| `CustomMcpServer` | `:40` | `id,name,baseUrl,enabled=true,toolsDiscovered=false,tools=[],serverVersion?,lastError?,localProcess?,computerUse=false,allowForeground=false`；`slug` `:73` |
| `GatewayConfig` | `:159` | `enabled=false`、`baseUrl='http://127.0.0.1:8790'`、`uploadBaseUrl=''`、`authServiceUrl=''`、`oidcClientId='expert-chat'`、`oidcRedirectUri='expertchat://auth/callback'`、`taskModel=''`、`taskPollSeconds=2`、`requestTimeoutSeconds=120`、`capabilitiesDiscovered=false`、`capabilities=[]`、`mcpTools=[]`、`serverVersion?`、`customMcpServers=[]` |
| `GatewayConnection` | `:368` | `config`、`apiToken`、`tokenProvider:Future<String> Function()?`、`localProcess?`、`computerUse=false`、`allowForeground=false`；`resolveApiToken()` `:387` |

`GatewayConfig` 约束：`taskPollSeconds ∈ [1,15]`、`requestTimeoutSeconds ∈ [30,600]`（`:177-180`，`copyWith`/`fromJson` 都 clamp）；`requestTimeout` `:226`；`supports(id)` `:235` 要求 `isConfigured && capabilitiesDiscovered && capabilities.contains(id)`；`connectionForCustom` `:240`。

`long_task_gateway_client.dart`：

| 类型 | 位置 | 字段 |
|---|---|---|
| `LongTaskInputMessage` | `:8` | `role:MessageRole`、`text:String` |
| `LongTaskSnapshot` | `:15` | `id`、`status`、`outputText=''`、`progress=0`、`detail?`、`error?`、`lastEventId=0`；`isPending/isCompleted/isCancelled/isFailed` `:34-37` |
| `LongTaskSnapshot._snapshot` | `:242` | 解析 `{id,status,output_text,progress,detail,error,last_event_id}`；`status` 缺失按 `failed`，`progress` clamp 0..1 |

`domain/gateway/gateway_client.dart`：`GatewayCapabilities`（`:6`）字段 `protocolVersion:int`、`gatewayVersion:String`、`modules:Map<String,Map<String,dynamic>>`、`tools:List<DiscoveredMcpTool>=[]`；`GatewayException`（`:26`）`{message, code='gateway_error'}`。

`domain/gateway/gateway_auth_service.dart`：`GatewayAuthSession`（`:26`）`{accessToken, refreshToken, expiresAt:DateTime, subject, displayName}`，`needsRefresh`（过期前 2 分钟）`:41`；`GatewayAuthException`（`:17`）；`typedef GatewayAuthBrowser` `:10`。

---

## 4. 流协议

### 4.1 Chat Completions（`OpenAiCompatibleProvider`）

线路：`Content-Type: application/json`，`Accept: text/event-stream`，响应为 `text/event-stream`；每行以 `data:` 开头，`data: [DONE]` 结束（用前缀匹配，允许尾随内容）。

解析规则（`openai_compatible_provider.dart:198-262`、`:279-335`）：
1. 空行 = 一个事件结束；连续多行 `data:` 按 SSE 规范以 `\n` 合并后再 `jsonDecode`。
2. 能单行解析的走快路径（真实流基本如此）；解析失败才进入多行缓冲。
3. 空响应/非对象 JSON 被忽略（keep-alive）。
4. 若 200 SSE 中带 `error`（或 `message` 且无 `choices`）⇒ 抛 `Exception('生成失败：<msg>')`。
5. `choices` 缺失 ⇒ 仅产出 `ChatChunk(usage:)`（若有）。
6. `delta.reasoning_content` 优先于 `delta.reasoning`。
7. `finish_reason` 随终止 chunk 下发；调用方负责 `ToolCallDraft` 合并。
8. 内容类型为 `text/html` / `application/xhtml+xml` ⇒ `FormatException`（防止把登录页当空回答）。
9. UTF-8 解码 `allowMalformed: true`，容忍被截断的多字节字符。

### 4.2 Responses API（`ResponsesApiProvider`）

线路：`event:` + `data:` 成对，空行结束事件；`data` 缺失时用 JSON 内的 `type`。

| 事件 | 产出 |
|---|---|
| `response.reasoning_text.delta` | `ChatChunk(reasoningDelta: delta)`（`:385`） |
| `response.output_text.delta` | `ChatChunk(contentDelta: delta)`（`:390`） |
| `response.function_call_arguments.delta` | 累积到 `_FunctionCallDraft.arguments`，**不产出 chunk**（`:395`） |
| `response.function_call_arguments.done` | 补 `arguments/name/call_id`，不产出 chunk |
| `response.output_item.added/.done` | upsert `outputItems`；`function_call` 建草稿；`web_search_call`（done）产出 `serverSearchActivity` 并收集引用；`message` 收集 annotations |
| `response.web_search_call.in_progress/.searching/.completed` | 产出 `serverSearchActivity`（`SearchActivityKind.search`，query 缺失用 `'官方联网搜索'`，completed 时 `resultCount`） |
| `response.completed` | 终止原因 `stop`；产出 `usage` chunk |
| `response.incomplete` | `incomplete_details.reason` → `max_output_tokens` / `content_filter` / `incomplete` |
| `response.failed` | 抛 `Exception(错误消息 ?? 'Responses 请求失败')` |

终态（`:203-233`）：
- 流在终止前结束 ⇒ `Exception('响应流在完成前中断，请重试。')`。
- 出现过 `function_call` 且终态为 `stop` ⇒ 追加一个 `ChatChunk(toolCalls: 全部已解析调用, finishReason:'tool_calls', citations, responseOutputItems)`。
- 否则追加 `ChatChunk(finishReason: 归一原因, citations, responseOutputItems)`。
- 引用按 URL 去重并递增编号；`responseOutputItems` 每次为不可变副本。

### 4.3 两条协议的语义差异（调用方需注意）

| 维度 | Chat Completions | Responses |
|---|---|---|
| 工具声明 | `{type:'function', function:{name,description,parameters}}` | `{type:'function', name, description, parameters}`（扁平） |
| 托管联网 | 无 | 追加 `{type:'web_search'}`；客户端 `web_search` 函数被剔除 |
| `tool_choice: web_search` | 无 | `forceServerWebSearch` 时 `{type:'web_search'}` |
| 思考开关 | `thinking:{type:'enabled'|'disabled'}` + `reasoning_effort` | `reasoning:{effort}`，另在 `sendThinkingField` 时 `output_config:{effort}`；关闭用 `reasoning.effort:'none'` |
| 工具调用下发 | 增量 delta（含 index/id/name/arguments 片段） | 汇总后一次性 `toolCalls` + `responseOutputItems` |
| 引用/搜索活动 | 无 | `citations`、`serverSearchActivity` |

---

## 5. 出站 HTTP 调用清单

### 5.1 Chat Completions — `POST {baseUrl}/chat/completions`

- 构造：`openai_compatible_provider.dart:55`
- 鉴权：`Authorization: Bearer <apiKey>`；`Content-Type: application/json`；`Accept: text/event-stream`
- 请求体：

| 字段 | 条件 | 值 |
|---|---|---|
| `model` | 总是 | `config.model` |
| `stream` | 总是 | `true` |
| `stream_options.include_usage` | 总是 | `true` |
| `messages` | 总是 | `LlmRequestMessage.toOpenAiJson(includeReasoningContent: isReasoner\|\|sendThinkingField)` |
| `thinking` | `thinking != null && sendThinkingField` | `{type:'enabled'\|'disabled'}` |
| `reasoning_effort` | `thinking != null && supportsReasoningEffort` | 思考开：`effort.wire`（默认 `high`）；思考关且 `reasoningCanBeDisabled`：`'none'` |
| `tools` | `canUseTools(config, tools)` | `ToolSpec.toJson()` 列表 |
| `tool_choice` | 同上 | `'required'` / `{type:'function', function:{name}}` / `'auto'` |

- 超时/取消：Dio `connectTimeout 30s`（构造默认 `:20-24`）；响应头等待 `responseHeaderTimeout`（默认 30s，超时即 cancel 内部 token）；流空闲 90s；调用方 token 通过 `whenCancel` 链到内部 `requestToken`（`:119-124`）。
- 错误映射（`_humanizeError` `:376`）：400/401/402/404/422/429 分别给出中文文案，带服务端 `error.message`（截 200 字符 `:462`）；`connectionTimeout/receiveTimeout/sendTimeout/connectionError/badCertificate/unknown` 各一文案；错误体最多读 64 KiB（`:43`）。取消（`CancelToken.isCancel`）静默结束流，不抛错。
- 响应形状：OpenAI `choices[0].delta` + `usage`（解析见 §3.3/§4.1）。

### 5.2 Responses — `POST {baseUrl}/responses`

- 构造：`responses_api_provider.dart:41`；请求体构造 `_buildRequest` `:236`
- 鉴权/头：同 5.1（`Authorization: Bearer`、`Accept: text/event-stream`）
- 请求体：

| 字段 | 条件 | 值 |
|---|---|---|
| `model` | 总是 | `config.model` |
| `stream` | 总是 | `true` |
| `instructions` | 有 system 消息 | system 文本按顺序换行拼接 |
| `input` | 有内容 | 见下表 |
| `reasoning.effort` | `thinking != null` | 开：`effort.wire`（默认 high）；关：`'none'` |
| `output_config.effort` | 开 + `sendThinkingField` | 同上 |
| `tools` | `useServerWebSearch` 或 `canUseTools` | `{type:'web_search'}` + 扁平 function 工具 |
| `tool_choice` | 有 tools | `required` / `{type:'function',name}` / `{type:'web_search'}` / `auto` |
| 兜底 | `input` 与 `instructions` 都空 | `input: ' '` |

- `input` 项映射（`:247-313`）：system → `instructions`（不发 input 项）；user → `{type:'message',role:'user',content}`，富内容 parts 为 `input_text`/`input_file`(documentFileIds)/`input_image`(imageFileIds，`file_id`)/`input_image`(`image_url`)；assistant → 先 `{type:'reasoning',content:[{type:'reasoning_text',text}]}`，再 `function_call` 列表或 `{type:'message',role:'assistant',content:[{type:'output_text',text}]}`；tool → `{type:'function_call_output', call_id, output}`；已有 `responseOutputItems` 的消息直接展开这些项、不再合成。
- 超时/取消/错误映射：与 5.1 同构（`_humanizeError` `:687`，404 文案明确提示"Base URL 可能不支持 Responses"）。错误体同样限 64 KiB。
- 响应形状：SSE 事件表见 §4.2。

### 5.3 DeepSeek Files — `POST {baseUrl}/files`

- 构造：`openai_compatible_files_client.dart:141-149`；**只有** `config.isOfficialDeepSeek` 时 `attachFileIds` 才工作（`:31`）。
- 鉴权：`Authorization: Bearer <apiKey>`，`Accept: application/json`；multipart：`purpose` + `file`（`MultipartFile.fromBytes`，带 filename / contentType）。
- `purpose` 规则：`rich_layout_recognition`（pdf/doc/docx/ppt/pptx）否则 `user_data`（`uploadPurposeFor` `:101`）。
- 期望响应：`{ "id": "file-api-…" }`；`id` 为空 ⇒ `StateError('Files API 未返回 file_id')`。
- 缓存：`_cache` 以 `sha256(apiKey)` + endpoint + purpose + 文件 sha256 为键（`:135-139`），进程内有效，不落盘。
- 失败策略：`attachFileIds` 单张上传失败**回退为原始 data URL / 保留本地解析文本**，不中断回合（`:57`、`:82`）。
- 端点拼接：`'$endpoint/files'`，`endpoint = baseUrl` 仅去尾部 `/`；若用户把 Base URL 写成 `…/v1`，请求会变成 `…/v1/files`（与官方文档的 `https://api.deepseek.com/files` 不同），见 §8。

### 5.4 DeepSeek 余额 — `GET {origin}/user/balance`

- 构造：`deepseek_balance_client.dart:118-126`，强制 scheme/host/port + 路径 `/user/balance`（剥掉 `/v1` 等路径）。
- 前置校验：必须 `isOfficialDeepSeek`，Key 非空（`:87-92`）。
- 鉴权：`Authorization: Bearer`，`Accept: application/json`。
- 超时：connect 15s / receive 15s。
- 响应：`{is_available: bool, balance_infos: [{currency,total_balance,granted_balance,topped_up_balance}]}` → `DeepSeekBalance`（`:38`）/`DeepSeekBalanceInfo`（`:6`）。金额一律 `String`。
- 错误映射：401/402/404/429、各类超时、connectionError、cancel（`:128-154`）。

### 5.5 JEV 技能路由 — `POST https://api.typesafe.ai/v1/systemone`

- 构造：`jev_client.dart:72-96`（端点硬编码，无配置项）。
- 鉴权：`Authorization: Bearer <apiKey>`；`Content-Type: application/json`；`followRedirects: false`。
- 请求体：`{model, state, questions:{skill:{type:'choice', instructions, criteria:{id:描述}}}}`。
- 前置校验：Key/model 非空、`criteria` 非空且 ≤255 项（`:60-65`）。
- 超时：`sendTimeout/receiveTimeout` + `Future.timeout` 均为 `timeout`（默认 3s）；超时主动 cancel 本地 token。
- 响应校验：`answers.skill.type == 'choice'`；`choice ∈ criteria`；`confidence ∈ [0,1]`；`probabilities` 键集合与 criteria 完全一致、每项 ∈ [0,1]、总和与 1 相差 ≤0.01。任一不符 ⇒ `JevFailure.invalidResponse`。
- 错误映射：Dio 超时类 → `timeout`；401/403 → `unauthorized`；429 → `rateLimited`；400/422 → `invalidRequest`；其余 → `unavailable`。异常对象只保留 `JevFailure`，不回显请求头/用户文本（`:15`）。

### 5.6 长任务 Gateway

| 用途 | 方法/路径 | 鉴权 | 请求要点 | 响应/错误 |
|---|---|---|---|---|
| 上传 | `POST {base}/v1/files` | `Authorization: Bearer <resolvedToken>`（空则省略） | multipart `file`；`sendTimeout` 见下 | `{id,name,size_bytes}`（客户端只读 `id`）；空 ⇒ `Exception('…没有返回文件 ID')`；401/404/413/429 有专门文案 |
| 创建 | `POST {base}/v1/tasks` | 同上 + `Content-Type: application/json` | `{prompt, file_ids, client_request_id, model?, instructions?, messages:[{role,text}]}`；`fileIds` 为空直接抛错（`:148`） | `LongTaskSnapshot`；幂等：同 `client_request_id` 返回既有任务（服务端 `main.py:1431-1438`） |
| 查询 | `GET {base}/v1/tasks/{taskId}` | 同上 | — | `LongTaskSnapshot` |
| 取消 | `POST {base}/v1/tasks/{taskId}/cancel` | 同上 | — | 服务端 409（已结束）被吞掉（`:220-224`） |
| 删除文件 | `DELETE {base}/v1/files/{fileId}` | 同上 | 清理用途，任何异常忽略（`:237-239`） | `{deleted:true,id}`（不解析） |

- `base` = `config.normalizedBaseUrl`；上传优先 `config.normalizedUploadBaseUrl`，仅当失败是"无响应"的连接/发送/连接超时/connectionError 时才回退主地址（`:76-104`、`:274-279`）。
- 上传超时：`max(ceil(bytes/8KiB) + 60s, requestTimeout)`，clamp 到 `[30s, 2h]`（`:288-303`）；其余请求 send/receive 都用 `requestTimeout`（30–600s）。
- 轮询：`LongTaskRunner`（`domain/chat/long_task_runner.dart:97`）按 `taskPollSeconds` 轮询 `retrieve`，连续失败后间隔固定 10s 并保留任务（`:218-244`）；**从不调用**服务端的 `/v1/tasks/{id}/events`。
- 服务端响应形状：`{id,status,output_text,progress,detail,error,last_event_id,created_at,updated_at}`（`server/gateway/app/main.py:557-573`）；创建请求模型 `CreateTaskRequest`（`main.py:523-529`），`prompt`/`file_ids` 必填，`client_request_id` ≤200；同账号并发超限返回 429 + `Retry-After: 15`；单文件上限 `GATEWAY_MAX_FILE_MB`（默认 50 MiB）。

### 5.7 Gateway MCP（`GatewayClient` → `McpClient`） — `POST {base}/mcp`

- 端点：`{normalizedBaseUrl}/mcp`（已以 `/mcp` 结尾则不重复追加，`mcp_client.dart:442-445`）。
- 头：`Content-Type: application/json`、`Accept: application/json, text/event-stream`、`MCP-Protocol-Version: 2026-07-28`、`Mcp-Method: <method>`、可选 `Mcp-Name`、可选 `Authorization: Bearer <token>`。
- 体：JSON-RPC `{jsonrpc:'2.0', id:'expert-chat-<n>', method, params}`，`params._meta` 固定带 `protocolVersion`、`clientInfo:{name:'expert-chat', version:'3.5.0'}`、`clientCapabilities:{}`。
- 使用的方法：`server/discover`、`tools/list`（游标分页，防环上限 50）、`tools/call`、`resources/read`（`binary`/`text`）。
- 超时：connect/receive/send 均为 `GatewayConfig.requestTimeout`；`validateStatus: status < 500` 以便读取 4xx 的 JSON-RPC 错误体。
- 错误映射：401/403 → 鉴权失败；404 → "没有提供 /mcp Endpoint"；5xx → 文档服务暂不可用；超时/连接错误单独文案（`gateway_client.dart:89-111`、`mcp_client.dart:418-439`）。
- `GatewayClient.discover` **只经 MCP** 派生能力：`edit_document` → `document_edit`，`convert_document` → `document_convert`（`gateway_client.dart:56-66`）；返回 `protocolVersion: 1`、`gatewayVersion: server.version`。

### 5.8 AuthService（OIDC + PKCE）

| 步骤 | 方法/路径 | 请求 | 响应 |
|---|---|---|---|
| 发现 | `GET {authServiceUrl}/.well-known/openid-configuration` | — | `issuer`、`authorization_endpoint`、`token_endpoint`；issuer 必须与配置地址一致，两个端点必须同 scheme/host/port（`gateway_auth_service.dart:158-191`、`:265-275`） |
| 登录 | 系统浏览器打开 `authorization_endpoint?client_id&redirect_uri&response_type=code&scope=openid profile email offline_access&code_challenge&code_challenge_method=S256&state` | PKCE `S256(verifier)`，verifier 64 随机字节 | 回调 `expertchat://auth/callback?code&state`；state 必须一致 |
| 换/刷新 Token | `POST {token_endpoint}`，`application/x-www-form-urlencoded` | `grant_type=authorization_code` + `client_id/redirect_uri/code/code_verifier`，或 `grant_type=refresh_token` + `client_id/refresh_token/scope` | `{access_token, refresh_token?, id_token?, expires_in?}`；过期时间优先 `expires_in`，其次 JWT `exp`，兜底 10 分钟；`sub`/`preferred_username`/`name` 从 JWT 解出 |
| 安全约束 | AuthService 地址必须 HTTPS（localhost/127.0.0.1/::1 例外）；失败抛 `GatewayAuthException` | — | — |

- 刷新时机：`GatewayAuthSession.needsRefresh`（2 分钟内到期）；拉取失败但尚未真正过期时继续用旧 token（`state/settings_controller.dart:296-330`）。
- 每次 Gateway 请求都通过 `GatewayConnection.resolveApiToken()` 走 `tokenProvider`，因此刷新对调用方透明。

### 5.9 服务端存在但 Flutter 客户端未调用的 Gateway 端点

`server/gateway/app/main.py`：`GET /health`、`GET /v1/health`、`GET /v1/capabilities`、`GET /v1/me`、`GET /v1/tasks/{id}/events`、`/v1/admin/*`（overview/users/tasks/audit）、`GET /admin`（控制台页面）。客户端仅通过 MCP 发现能力，不请求上述 REST 端点——见 §8。

### 5.10 媒体端点（仅列与服务商配置相关的入口）
完整协议见 `docs/interfaces/05-feature-domain-services.md`。与本文件的交叉点只有配置对象 `MediaApiConfig`（`lib/data/media_api_config.dart:6`）和它的协议选择：

| 能力 | 端点模板 | 协议选择 |
|---|---|---|
| 生图 | `{baseUrl}/images/generations`、`{baseUrl}/images/edits` | 固定 OpenAI 兼容 |
| TTS | `{baseUrl}/audio/speech` / `{baseUrl}/chat/completions` / `{baseUrl}/services/aigc/multimodal-generation/generation` / `{baseUrl}/services/audio/tts/SpeechSynthesizer` / `{origin}/v1/tools/tts` | `SpeechApiProtocol`（`:491`），实际使用 `effectiveSpeechProtocol`（`:287`）会把 MiMo / 百炼地址自动升级 |
| ASR | `{origin}/v1/tools/asr`、`{baseUrl}/chat/completions` | 由 `MediaApiConfig` 的模型/地址决定 |

`MediaApiConfig` 字段（`:6-15`）：`baseUrl=''`、`model=''`、`voice=openAiDefaultVoice('alloy')`、`voiceDesignPrompt=''`、`voiceClonePath=''`、`imageSize='1024x1024'`、`speechProtocol=SpeechApiProtocol.openAiAudio`；`isConfiguredWith(String apiKey)` `:262` 要求合法 http(s) URL + 非空 model + 非空 key（**不校验 voice**）。

---

## 6. 策略、守卫与配置面

### 6.1 `LlmRequestPolicy` — `llm_request_policy.dart:5`（纯函数，无 I/O）

常量：`reasoningTimeout=60s`、`maxReasoningChars=12000`、`recoveryTimeout=20s`、`maxRecoveryChars=4000`、`finalAnswerTimeout=20s`、`maxReasoningAttempts=2`。

| 方法 | 签名（行号） | 行为 |
|---|---|---|
| `selectModel` | `:13` | 深度思考且模型不支持 `thinking` 字段 ⇒ 换 reasoner；若换后失去视觉而原模型有视觉且无独立视觉 API ⇒ 保留原模型 |
| `selectEffort` | `:32` | 手动覆盖优先；DeepSeek 散文任务（非工作模式、无已保存覆盖）⇒ `low`；否则用已保存值 |
| `forcedToolChoice` | `:49` | 文档工具优先；图片+搜索同时强制 ⇒ `required`；否则取其一 |
| `canUseTools` | `:59` | `capabilities.supportsTools && tools 非空` |
| `allowToolsThisRound` | `:62` | `enableTools && hasToolSpecs && round < maxRounds - 1`（最后一轮必收口） |
| `forRound` | `:69` | 产出 `LlmRoundRequest`：收尾轮关闭联网/思考/搜索与思考重试；round>0 取消强制联网；强制工具只在 round 0 生效 |
| `reasoningAttempt` | `:107` | 产出 `ReasoningAttemptPolicy`：重试轮关闭联网+思考、超时/字符上限改为 recovery 值；`mayRetry = isDeepSeek && !recovering && allowReasoningRetry` |

数据类：`LlmRoundRequest`（`:141`）`{config, tools, thinking, reasoningEffort, forceToolName}`；`ReasoningAttemptPolicy`（`:156`）`{config, thinking, reasoningEffort, timeout, charLimit, mayRetry}`。

### 6.2 模型能力目录 — `model_catalog.dart`

`ModelCapabilities`（`:5`）字段与默认：`isReasoner`（必填）、`supportsTools`（必填）、`sendThinkingField`（必填）、`supportsVision`（必填）、`supportsReasoningEffort=false`、`reasoningCanBeDisabled=false`、`supportsServerWebSearch=false`。`factory ModelCapabilities.resolve(String model)` `:43` → `ModelCatalog.resolve`。

`KnownModels`（`:50`）：`flash='deepseek-flash'`、`chat='deepseek-v4-flash'`、`reasoner='deepseek-v4-pro'`、`vision='deepseek-v4-flash-vision-exp'`、`all`；以及 `isReasoner/supportsToolCalls/supportsVision` 便捷判断。

`ModelCatalog`（`:70`）：
- `entries`（`:71`）：`deepseek-flash`、`deepseek-v4-flash`、`deepseek-v4-pro`、`deepseek-v4-flash-vision-exp`、`grok-4.3`、`grok-4.5` 显式能力表。
- `normalizeId(model)` `:120`：lowercase + 取 `/` 后最后一段（兼容聚合网关 `vendor/model`）。
- `isOfficialDeepSeekEndpoint(baseUrl)` `:123`：host == `api.deepseek.com` 或以 `.deepseek.com` 结尾。
- `isDeepSeek({baseUrl, model})` `:128`：官方 host 或 model 含 `deepseek`。
- `resolve(model)` `:132`：表命中优先，否则 `_inferCapabilities`（`:135`）按命名启发式推断 reasoner / tools / vision / thinking 字段 / `reasoning_effort` / 托管联网。要点：`deepseek-flash` 不支持托管联网（`serverWebSearch = !deepseekFlash && deepseekV4`，`:223`）；未知模型默认 `supportsTools=false`、`supportsVision=false`；Grok 4.3 支持 `reasoning_effort: none`。

### 6.3 守卫与策略钩子

| 钩子 | 位置 | 触发条件与效果 |
|---|---|---|
| 思考超时 | `deepseek_reasoning_guard.dart:145-158` | 仅在"已产生 reasoning、尚未产出正文/工具、且无进行中的托管搜索"时计时；超时抛内部 `_ReasoningLimit` |
| 思考超长 | `:193-196` | `reasoningChars > charLimit` 且尚无正文/工具调用 ⇒ 中止本次尝试 |
| 无正文收流 | `:203-205` | 流结束仍无正文/工具 ⇒ 视为 `_ReasoningLimit` |
| 一次非思考重试 | `:66-110` | 第一次触发限制且 `mayRetry` ⇒ 产出系统提示 chunk，再发一次 `thinking:false` + recovery 指令；仍失败 ⇒ `StateError('模型仍未输出正文，已停止本次请求。…')` |
| 指令注入 | `:221-242` | 插入/追加到 system 消息；不修改原始 `messages` |
| 取消 | `:162-166`、`:210-216` | 父 token 取消即关闭内部订阅并 cancel 子 token；暂停/恢复透传 |
| 最终答复超时 | `state/chat/streaming.dart:128` | 收尾轮 20s 内无正文 ⇒ 取消请求并提示重试 |
| 用量计量 | `usage_tracking_llm_provider.dart:24-39` | 记录最后一个非空 `usage`；`config.baseUrl + config.model` 为账本键 |
| 本地账本 | `model_usage_store.dart:7/95` | SharedPreferences 键 `modelUsage.v1`；串行写队列；`ModelUsageRecord.totalTokens`、`cacheHitRate`；不含 Key 与正文 |
| 令牌预算 | `domain/context/context_window_manager.dart:68` + `lib/data/context_prefs.dart:1` | `ContextWindowResult manage(List<LlmRequestMessage> messages, ContextPrefs prefs)`（`:133`）；`estimateTextTokens`（ASCII ≈ 4 字符/token，非 ASCII 1:1）、`estimateMessageTokens`、`estimateStoredMessagesTokens`；图片按 1200 token/张；`inputBudgetTokens = clamp(window - reserved, 1024, window)` |
| 任务预算 | `lib/data/task_budget_prefs.dart:6` + `domain/chat/task_budget.dart:6` | `workSeconds`（默认 900，30–3600）、`maxSearches`（默认 192，0–192）、`maxToolCalls`（默认 192）；耗尽后进入"整理答复"而不是硬中断 |
| 工具轮次 | `domain/chat/tool_loop_policy.dart:4` | 聊天 `searchMaxRounds + 1` 轮、每轮 3 次调用；工作模式 24 轮、每轮 8 次；最后一轮禁用工具 |
| 连接测试 | `model_connection_tester.dart:18-83` | 真实短对话探测；20s 超时；**结束时主动取消传入的 `cancelToken`**（`:78-80`） |
| 上传超时预算 | `long_task_gateway_client.dart:288` | 按 8 KiB/s + 60s 估算，clamp 到 30s–2h |

HTTP 层没有通用指数退避重试：唯一的重试是思考守卫的第二次尝试（`maxReasoningAttempts=2`），以及长任务上传的"专用上传地址 → 主地址"回退。

### 6.4 配置键映射

| 设置项 | 存储键（`lib/data/settings_storage_keys.dart` / 代码） | 类型/默认 | 影响 |
|---|---|---|---|
| 服务商列表 | `providerProfiles` (`kSettingsProfiles`) | JSON `ProviderProfile[]` | 活动 profile 的 `baseUrl`/`chatModel`/`reasonerModel`/`models` |
| 活动 profile | `activeProfileId` | String | 选择 `baseUrl`/模型 |
| 模型覆盖 | `selectedModel` | String? | 覆盖 `chatModel`；不在 `models` 中时启动即清除（`settings_storage.dart:235-239`） |
| API Key | 安全存储 `apikey_<profileId>`（`providerApiKeyStorageKey`） | String | → `Authorization: Bearer`；旧键 `llm_api_key` 只读迁移 |
| 旧版单配置 | `baseUrl` / `model` / `llm_api_key` | — | 首次启动迁移为一个 profile（`settings_storage.dart:60-90`） |
| 思考强度 | `reasoningEffort` | String，缺省 → `high` | → `reasoning_effort` / `reasoning.effort`；键存在即视为用户已覆盖 |
| 上下文 | `contextPrefs` | JSON；`enabled=true, contextWindowTokens=256000, reservedOutputTokens=4096, maxHistoryMessages=24` | 上下文预算 |
| 任务预算 | `taskBudget` | JSON；`workSeconds=900,maxSearches=192,maxToolCalls=192` | 工具/时间预算 |
| 搜索 | `searchBackend`、`search_api_key`(secure)、`searchBrainModel`、`searchMaxRounds`(3,1–5)、`searchMaxResults`(8,4–12)、`composerSearchMode`、`composerImageGenMode` | — | 是否启用托管联网（`provider` 后端 + `supportsServerWebSearch`） |
| JEV | `jevConfig`（JSON）、`jev_api_key`(secure) | `{enabled:false, model:'jev-latest', minConfidence:0.6}` | 技能路由；Key 非空 + enabled 才走 JEV |
| Gateway | `expertChatGateway`（JSON `GatewayConfig`） | 见 §3.6 | → `/v1/*` 与 `/mcp` URL、轮询间隔、超时 |
| Gateway Token | `expert_chat_gateway_token`(secure) | String | → `Authorization: Bearer` |
| 自定义 MCP Token | `custom_mcp_token_<serverId>`(secure) | String | 每个 `CustomMcpServer` 独立 Bearer |
| OIDC 会话 | `expert_chat_gateway_oidc_access_token` / `_refresh_token` / `_expires_at` / `_subject` / `_display_name`(secure) | — | 自动刷新后作为 Gateway Bearer |
| 视觉/生图/TTS/ASR | `visionApi`、`imageGenerationApi`、`ttsApi`、`asrApi`（JSON `MediaApiConfig`）+ 对应 `*_api_key`(secure)；TTS 另按协议分槽 `ttsApi.<protocol>` / `tts_api_key.<protocol>` | 见 §5.10 | 独立媒体端点 |
| 官方 DeepSeek 语音复用 | 不落盘（`SettingsState.officialDeepSeekSpeech`，`settings_state.dart:258`） | 动态构造 `MediaApiConfig(baseUrl: config.baseUrl, model:'deepseek-tools', voice:'stella', speechProtocol:deepseekTools)` | 未单独配置语音时复用聊天 Key |

配置字段 → URL 的直接映射：

| 配置 | 派生 URL |
|---|---|
| `LlmConfig.baseUrl` | `{去尾斜杠}/chat/completions`、`{去尾斜杠}/responses`、`{去尾斜杠}/files` |
| `LlmConfig.apiKey` | `Authorization: Bearer` |
| `GatewayConfig.baseUrl` | `{normalized}/v1/files`、`/v1/tasks`、`/v1/tasks/{id}`、`/v1/tasks/{id}/cancel`、`{normalized}/mcp` |
| `GatewayConfig.uploadBaseUrl` | 同上但仅上传，`hasDedicatedUploadBaseUrl` 时才独立 |
| `GatewayConfig.authServiceUrl` | `{normalized}/.well-known/openid-configuration` 与发现文档中的 token 端点 |
| `GatewayConfig.taskModel` | 创建任务的 `model` 字段（空则省略） |
| `GatewayConfig.taskPollSeconds` | 轮询间隔 |
| `GatewayConfig.requestTimeoutSeconds` | Gateway/MCP 请求超时 |
| `GatewayConfig.oidcClientId` / `oidcRedirectUri` | OIDC `client_id` / `redirect_uri`，回调 scheme 用于浏览器回调 |

---

## 7. 数据模型速查：`ProviderProfile` / `ProviderPreset` / `JevConfig`

`lib/data/provider_profile.dart`：

- `ProviderProfile`（`:10`）：`id`（缺省 UUID v4）、`name`、`baseUrl`、`chatModel`、`reasonerModel`、`models:List<String>=[]`。`toJson` 明确**不含 API Key**（Key 在安全存储按 `apikey_<id>` 存）。`fromJson` 中 `reasonerModel` 回退 `chatModel`，`name` 回退 `'未命名'`。
- `ProviderPresetGroup { china('国内'), global('国际'), local('本地') }`（`:82`）。
- `ProviderPreset`（`:91`）：`name, baseUrl, chatModel, reasonerModel, models, group=global, hint=''`；`toProfile()` `:112`；`matchesQuery(String)` `:120`（name/baseUrl/模型/hint 全字段子串匹配）。
- `ProviderPreset.presets`（`:131`）：37 个内置预设，国内 16（DeepSeek、Kimi、GLM、百炼、豆包、千帆、混元、MiniMax、SiliconFlow、StepFun、Yi、百川、星火、无问芯穹、302.AI、PPIO）、国际 17（百炼国际、Grok、OpenAI、OpenRouter、Gemini、Groq、Together、Fireworks、Mistral、Perplexity、NVIDIA NIM、Cerebras、Deepinfra、Hugging Face、GitHub Models、Novita、Cohere）、本地 4（Ollama、LM Studio、vLLM、llama.cpp）。默认预设 DeepSeek 使用 `https://api.deepseek.com` + `KnownModels.chat/reasoner`。

`lib/data/jev_config.dart`：

- `JevConfig`（`:4`）：`enabled=false`、`model='jev-latest'`、`minConfidence=0.6`；`copyWith`/`normalized()`（模型去空、置信度 clamp 0..1，非有限值回 0.6）；`toJson`/`fromJson`/`static decode(String?)`（损坏数据回默认值）。

---

## 8. 耦合、重复与歧义（事实记录）

1. **两份几乎重复的错误处理**：`OpenAiCompatibleProvider._humanizeError/_extractApiMessage/_messageFromMap/_clipErrorMessage`（`openai_compatible_provider.dart:376-467`）与 `ResponsesApiProvider` 的同名方法（`responses_api_provider.dart:687-775`）逐行同构，仅 404 文案不同；`_tryDecodeJson` 也各写一份。改文案需改两处。
2. **同一 `file_id` 两种线路形状**：Chat 用 `{'type':'file','file_id':…}`（`llm_provider.dart:387-388`，文档与图片同形），Responses 用 `{'type':'input_file','file_id':…}` / `{'type':'input_image','file_id':…}`（`responses_api_provider.dart:271-273`）。`OpenAiCompatibleFilesClient` 只产出 id，不关心形状。
3. **路由层总是先跑 `attachFileIds`**（`routing_llm_provider.dart:36`），即使目标协议是 Responses；该方法内部又用 `isOfficialDeepSeek` 二次把关，所以对聚合网关无副作用，但存在一次无谓遍历（早期返回前已判 `isOfficialDeepSeek`，代价接近零）。
4. **Capability 双源**：`ModelCatalog.entries` 显式表 + `_inferCapabilities` 启发式共同决定能力，两处都编码 DeepSeek/Grok 规则；`KnownModels` 又保留一层别名常量。新增模型必须同时考虑三处。
5. **能力发现路径不一致**：服务端提供 `GET /v1/capabilities`、`GET /v1/me`（`server/gateway/app/main.py:1282/1305`），Flutter 的 `GatewayClient.discover` 却只通过 MCP `server/discover` + `tools/list` 推导（`gateway_client.dart:41-87`），客户端的 `GatewayCapabilities.protocolVersion` 是硬编码 `1`，`gatewayVersion` 取自 MCP `serverInfo.version`。
6. **事件接口闲置**：服务端 `/v1/tasks/{id}/events` 支持 `after`/`limit` 增量拉取（`main.py:1504-1530`），客户端从不调用；`LongTaskSnapshot.lastEventId` 只保存不消费。
7. **`deepseek-flash` 与 `deepseek-v4-flash` 的托管联网能力相反**：前者显式表 `supportsServerWebSearch=false`（`model_catalog.dart:72-78`），后者为 `true`（`:79-86`），启发式也复用 `!deepseekFlash && deepseekV4`（`:223`）；两处注释都提到 "V4.1 Flash ignores built-in web_search"。
8. **`/files` URL 拼接不剥 `/v1`**：`OpenAiCompatibleFilesClient.uploadBytes` 仅去尾斜杠（`:133`），而 `DeepSeekBalanceClient` 会强制 origin+`/user/balance`；同一 `baseUrl` 在三个客户端里的路径处理策略不同。
9. **`stream_options.include_usage` 无条件发送**（`openai_compatible_provider.dart:65`），代码注释承认部分网关会拒绝该字段；没有做能力门控或 400 重试。
10. **`ModelConnectionTester.check` 会取消调用方传入的 token**（`model_connection_tester.dart:78-80`），这是有意的清理，但与其它 API "只监听取消、不主动取消父 token" 的约定相反，调用方不能复用该 token。
11. **`LlmRequestMessage.copyWith` 不能改 `reasoningContent` / `toolCalls` / `responseOutputItems` / `isToolImageObservation`**（`llm_provider.dart:349-367`），只支持 content 与三种附件字段；需要改这些字段的调用方必须重建对象。
12. **JEV 端点与超时硬编码**：`https://api.typesafe.ai/v1/systemone` 与默认 3s（`jev_client.dart:74/55`），配置层只有 model/minConfidence/enabled，无法指向自建网关。
13. **`isOfficialDeepSeek` 判定过宽**：`host.endsWith('.deepseek.com')`（`model_catalog.dart:125`）会把任意 `*.deepseek.com` 视为官方，进而允许余额查询与 Files API 上传；余额 URL 又会丢掉路径，指向该 host 的 `/user/balance`。
14. **`ResponsesApiProvider` 对无终止事件的流直接抛错**（`:203-205`），而 Chat Completions 在流自然结束且无 `[DONE]` 时会静默接受；同一网络异常在两条路径上的最终表现不同。
15. **两份 `ChatChunk.finishReason` 归一逻辑不同**：Responses 会把 `max_output_tokens`/`content_filter` 原样透出，Chat 则原样透出服务端字符串；上层 `state/chat/streaming.dart` 只按 `tool_calls`/`stop` 区分，其余值没有明确消费方。
