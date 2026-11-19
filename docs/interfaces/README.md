# Expert Chat 接口梳理 · 总索引

> 代码基线：`fix/post-rollback-bugs`（v3.6.1+4109）
> 梳理时间：2026-11-14
> 范围：Flutter 客户端 `lib/`（311 个 `.dart`，不含 codegen）+ Python 服务端 `server/`（30 个 `.py`，含测试，不含 `.venv` / `dist`）

本目录只记录**接口契约与边界事实**：抽象类与实现的精确签名、跨进程协议、持久化格式、配置面、以及已知的耦合与歧义。实现细节留在源码，不在此重复。

---

## 1. 分册索引

| 分册 | 主题 | 行数 | 主要覆盖路径 |
|---|---|---|---|
| [01-llm-and-network.md](01-llm-and-network.md) | LLM 抽象层、双协议流、全部出站 HTTP | 523 | `lib/domain/llm/`、`lib/domain/gateway/`、`lib/data/provider_profile.dart` |
| [02-chat-turn-and-tools.md](02-chat-turn-and-tools.md) | 回合生命周期、工具派发、MCP 客户端、上下文预算 | 817 | `lib/domain/chat/`、`lib/domain/tools/`、`lib/domain/mcp/`、`lib/domain/context/`、`lib/state/chat/` |
| [03-persistence-and-settings.md](03-persistence-and-settings.md) | 仓储接口、Drift v16、设置键、备份与恢复、磁盘布局 | 820 | `lib/data/`、`lib/data/db/`、`lib/state/settings_controller.dart` |
| [04-server-contracts.md](04-server-contracts.md) | Python 侧 HTTP 端点、鉴权、MCP 工具 schema、部署变量 | 564 | `server/gateway/`、`server/mcp_server/`、`server/document_core/`、`server/doc_edit/`、`server/edge/`、`server/authservice/` |
| [05-feature-domain-services.md](05-feature-domain-services.md) | 媒体、语音、科研 SSH、学习、创作、记忆、更新等服务边界 | 580 | `lib/domain/{media,speech,research,study,story,memory,document,share,update,export,notify,cache,support,html,clipboard,errors}/`、`lib/state/*_controller.dart` |
| [06-app-shell-and-ui.md](06-app-shell-and-ui.md) | 启动装配、导航、Widget 构造契约、平台通道 | 465 | `lib/main.dart`、`lib/core/`、`lib/features/`、平台工程 |

合计 3769 行，69 条耦合/歧义事实记录（01:15、02:10、03:12、04:12、05:10、06:10）。

---

## 2. 系统分层全景

```
进程入口  lib/main.dart  main()
             │ ① Windows 语义树 Binding  ② installAtomicWindowsPreferences
             │ ③ SharedPreferences + AppDatabase 并行
             │ ④ FullBackupService.recoverPending()
             │ ⑤ 遗留 JSON → Drift 迁移 + StudyRepository.ensureMigrated()
             ▼
        ProviderScope(overrides: sharedPrefsProvider, appDatabaseProvider)
             ▼
UI 层  features/**  ── 无路由表；home = AppShell，其余一律 Navigator.push
             │           Riverpod 3（AsyncNotifier / Notifier）+ 局部 ChangeNotifier
             ▼
状态层  state/**  (chat_controller + 8 mixin、settings、study、research、memory、character、world_info)
             │
             ▼
领域层  domain/**
    ├ llm      LlmProvider 装饰链 ──► 外部模型 API
    ├ chat     GenerationExecution / ToolCallRunner / ContextWindowManager
    ├ tools    ToolSpec 派发 + 搜索 / 文件 / 视觉 / 文档执行器
    ├ mcp      McpClient（HTTP Streamable）+ StdioTransport（本地进程）
    └ media / speech / research / study / story / memory / document / update / ...
             │
             ▼
数据层  data/**  (仓库接口 + Drift/JSON 双实现、设置、备份)
             │
             ▼
存储     <Documents>/expert_chat.sqlite、shared_preferences、安全存储、素材目录、memories/*.md

外部系统
    ├ 用户配置的 OpenAI 兼容 / Responses API 服务商
    ├ JEV 路由 api.typesafe.ai
    ├ GitHub Releases（更新）、Shorebird（OTA）
    └ server/  Python：独立 mcp_server（主链路，默认 127.0.0.1:8790/mcp）
                        gateway + authservice + doc_edit（旧多账户部署，保留兼容）
```

---

## 3. 跨册关键链路

### 3.1 一次普通对话回合

| 步骤 | 接口 | 分册 |
|---|---|---|
| UI 触发 | `ChatTurns.sendMessage(...)` | 02 §1.1 |
| 开工判定 | `_tryStartGeneration()` → `GenerationExecution` | 02 §1.4 |
| 组装上下文 | `ChatController._configForTurn` → `RequestContextBuilder` → `ContextWindowManager.manage` | 01 §2.3、02 §4 |
| 调模型 | `ref.read(llmProvider).streamChat(LlmRoundRequest)` → `Stream<ChatChunk>` | 01 §1.1、§4 |
| 工具循环 | `ToolCallRunner` → `tools.dart` 派发 → 各执行器 | 02 §2 |
| 回填 | `LlmRequestMessage(role: tool)` + `ToolImageContext.append` | 02 §2.5 |
| 展示 | `StreamAnswerPresenter.onPublish(StreamAnswerSnapshot)` | 02 §1.3 |
| 落盘 | `ConversationPersistence` 写队列 → `DriftConversationRepository` | 02 §7.4、03 §1.1 |

### 3.2 文档编辑链路（唯一跨进程业务闭环）

```
ChatPage 附件
  └ DocumentEditTools（客户端 schema：patch ops）
       └ DocumentServiceClient
            ├ begin_upload → append_upload(1 MiB) → finish_upload   [仅独立 mcp_server]
            ├ tools/call: edit_document / convert_document
            └ resources/read: document_binary → 落盘素材
                 └ server/mcp_server/app/main.py → document_core.operations
```

契约三方同步点：`lib/domain/document/document_patch.dart` ↔ `server/document_core/operations.py` ↔ `server/document_core/mcp_protocol.py`。三处预算常量当前一致（04 §7.2 已核对）。

### 3.3 启动依赖装配

`lib/core/providers.dart` 共 36 个 `Provider`。**两个必须由 `main()` 覆盖**：`sharedPrefsProvider`（`:51`）、`appDatabaseProvider`（`:67`）——默认实现会新建实例或抛错，不覆盖会导致迁移与仓储看到不同连接（06 §1.1）。

LLM 单例链（`core/providers.dart:178`）：

```
DeepSeekReasoningGuard → UsageTrackingLlmProvider → RoutingLlmProvider
    ├ OpenAiCompatibleProvider      POST {baseUrl}/chat/completions
    ├ ResponsesApiProvider          POST {baseUrl}/responses
    └ OpenAiCompatibleFilesClient   POST {baseUrl}/files（仅官方 DeepSeek）
```

---

## 4. 单一真源清单（改动时必须同步的位置）

| 契约 | 真源 | 副本 / 同步点 | 分册 |
|---|---|---|---|
| 内置工具名 | `lib/state/chat/tools.dart` 派发链 | `lib/domain/mcp/mcp_host_tools.dart` 的 `reservedNames` | 02 §8.2 |
| 文档工具名 | `server/document_core/mcp_protocol.py` | `DocumentEditTools`（客户端 schema）、`McpHostTools.clientAdaptedNames` | 02 §8.9、04 §3.2 |
| 补丁上限 / 转换矩阵 | `server/document_core/operations.py` | `document_patch.dart`、`document_convert.dart` | 04 §7.2 |
| 模型能力 | `lib/domain/llm/model_catalog.dart` 显式表 | `_inferCapabilities` 启发式 + `KnownModels` 别名 | 01 §8.4 |
| Schema 版本 | `AppDatabase.schemaVersion = 16` | `BackupMigrations.currentSchema`、导出字段 | 03 §7.9 |
| 设置键 | `lib/data/settings_storage_keys.dart` | 另有 7 类键在别处定义（`taskBudget` 字面量、研究/更新/学习/上传目录等领域键） | 03 §3.2、§7.7 |
| 能力 ID | `lib/data/gateway_config.dart` | 服务端 `/v1/capabilities`、MCP 工具名推导 | 01 §8.5、04 §7.2 |

---

## 5. 已确认的跨层缺陷（按影响排序）

以下均有源码位置，分册内为完整论述。

| # | 问题 | 证据 | 影响 | 分册 |
|---|---|---|---|---|
| 1 | **长任务能力在 MCP 模式下恒不可用**：`GatewayClient.discover` 只从 `tools/list` 推导 `document_edit`/`document_convert`，从不注入 `long_tasks` | `gateway_client.dart:41-87`；`settings_state.dart:159`；`turns.dart:179`；服务端 `main.py:1282` 提供 `/v1/capabilities` 但客户端不调用 | 连接 MCP Server 后 `supportsLongTasks == false`，长文档入口被禁用 | 01 §8.5、04 §7.2、04 §8.2 |
| 2 | **两套文档 MCP 实现互不兼容**：Gateway 4 工具 / 独立 server 9 工具，`file_id` 命名相同但表不同（`files` vs `documents`+`uploads`） | `gateway/app/main.py:1139-1153`、`mcp_server/app/main.py:379-398` | 部署切换后已上传文档无法迁移；Gateway 无上传工具 | 04 §8.1、04 §7.2 |
| 3 | **`inspect_document` 三处定义不同**，App 只在本地生成描述，模型永远看不到服务端实现 | `document_tool_executor.dart:162-201`、`mcp_host_tools.dart:52-56`、`mcp_protocol.py` | 第三方 Host 与服务端行为不一致 | 04 §7.2、§8.3 |
| 4 | **`saveAll` 删除语义**：会删除不在入参中的会话；`messagesLoaded == false` 的占位会话必须走 `saveConversation` | `drift_conversation_repository.dart:240-246`、`:339` | 调用方混淆两者会丢历史 | 03 §7.2 |
| 5 | **工具活动匹配是启发式的**：依次按 `call.id` → `name+argumentsJson` → `kind` 兜底 | `mutations.dart:49-68` | 同回合多次同类调用可能挂错步骤 | 02 §8.3 |
| 6 | **`Resource_limit` 在直接调用 `operations` 时变 HTTP 500** | `doc_edit/app/main.py:202-206` | 库调用者与 HTTP 入口行为不同 | 04 §8.5 |
| 7 | **`GATEWAY_AUTH_MODE=legacy` 且未设 token 时无鉴权**，任何访问者获得 `bootstrap_admin` 身份 | `gateway/app/auth.py:71-79` | 容器部署必须显式配 token | 04 §8.7 |
| 8 | **`stream_options.include_usage` 无条件发送**，无能力门控或 400 重试 | `openai_compatible_provider.dart:65` | 部分聚合网关可能拒绝 | 01 §8.9 |
| 9 | **两份逐行同构的错误处理**（Chat / Responses），改文案需改两处 | `openai_compatible_provider.dart:376-467`、`responses_api_provider.dart:687-775` | 维护成本 | 01 §8.1 |
| 10 | **无全局错误处理器**，异步错误只落各自 UI 路径 | 未注册 `FlutterError.onError` / `PlatformDispatcher.onError` | 崩溃信息仅依赖平台日志 | 06 §7.6 |
| 11 | **`recoveredStorage` 是写入旁路**，损坏列原样保留并优先复用 | `drift_conversation_repository.dart:265-289` | 修复某列须显式清空对应键 | 03 §7.3 |
| 12 | **`SettingsPage` 有 root / push 两种用法**，`asRootTab` 决定返回箭头 | `settings_page.dart:392` | 复用须显式传参 | 06 §7.3 |

---

## 6. 外部依赖与协议版本

| 项 | 取值 | 位置 |
|---|---|---|
| MCP HTTP 协议版本 | `2026-07-28`（固定） | `mcp_client.dart:10` |
| MCP stdio 协议版本 | 请求 `2025-11-25`，接受 4 个旧版本 | `stdio_transport_io.dart:75-92` |
| MCP 请求体上限 | Gateway 5 MiB / 独立 server 2 MiB | `gateway/app/main.py:1159`、`mcp_server/app/main.py:404` |
| MCP 默认地址 | `http://127.0.0.1:8790/mcp` | `gateway_config.dart:162` |
| 备份容器 | `ECBACKUP` + 长度 + SHA-256，schema v16 | `backup_codec.dart:10`、`app_database.dart:237` |
| Drift | 11 表 / 10 索引 / v2–v16 逐版本迁移 | 03 §2 |
| Python 服务 | gateway 23 路由、doc_edit 3 路由、mcp_server 走 MCP 协议无 REST 路由 | 04 §1 |

---

## 7. 维护约定

新增或修改接口时，按以下顺序更新本目录：

1. **先改对应分册**的签名表（保留 `file:line`），再改代码或同批提交。
2. 新增**跨进程**契约（HTTP / MCP / 磁盘格式）→ 同时更新 04，并在 §3「跨册关键链路」补一条。
3. 新增**持久化键或表** → 更新 03 §2 / §3.2，并检查 §4 备份白名单是否要纳入。
4. 新增**内置工具** → 更新 02 §2.3，并同步 `McpHostTools.reservedNames`（§4 单一真源表）。
5. 新发现的耦合/歧义 → 追加到对应分册末章；若跨层影响，登记到本文 §5。

不记录：布局像素、纯实现细节、可被 `dart doc` 覆盖的注释性内容。
