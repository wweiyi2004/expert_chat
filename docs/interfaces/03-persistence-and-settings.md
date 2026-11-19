# 03 · 本地持久化、仓库与设置

> 代码基线：`fix/post-rollback-bugs`。仅覆盖本地存储边界；LLM/MCP/网络层见其他分册。
> 所有签名均按源码原文抄录，括号内为 `文件:行号`。

---

## 1. 仓库接口与实现

### 1.1 会话（Conversation）

| 类型 | 位置 | 说明 |
| --- | --- | --- |
| `abstract class ConversationRepository` | `lib/data/conversation_repository.dart:141` | 会话持久化抽象 |
| `abstract interface class ConversationMetadataRepository` | `lib/data/conversation_repository.dart:165` | 仅元数据写入（重命名） |
| `mixin ConversationRepositoryViaLoadAll` | `lib/data/conversation_repository.dart:170` | 用 `loadAll` 派生按需读 API（测试/旧实现） |
| `class JsonConversationRepository` | `lib/data/conversation_repository.dart:241` | 单文件 JSON 旧实现 |
| `class DriftConversationRepository` | `lib/data/drift_conversation_repository.dart:19` | 生产实现（SQLite） |

`ConversationRepository` 精确签名（`lib/data/conversation_repository.dart:141-161`）：

```dart
abstract class ConversationRepository {
  Future<List<Conversation>> loadAll();                              // :142
  Future<void> saveAll(List<Conversation> conversations);            // :143
  Future<void> saveConversation(Conversation conversation);          // :147
  Future<void> deleteConversation(String id);                        // :150
  Future<List<ConversationSummary>> loadSummaries();                 // :153
  Future<Conversation> loadConversation(String id);                  // :156
  Future<List<SearchHit>> searchMessages(String query);              // :160
}
```

```dart
abstract interface class ConversationMetadataRepository {            // :165
  Future<void> renameConversation(String id, String title, DateTime updatedAt); // :166
}
```

`DriftConversationRepository` 额外公开（非接口）：
```dart
Future<List<Conversation>> search(String query)                      // :419（仅加载命中行）
```

`JsonConversationRepository`：`JsonConversationRepository({File? file})`（`:244`），文件为
`<ApplicationSupport>/conversations.json`（`:256-260`）；不可解码时抛
`JsonHistoryCorruptedException`（`:230`），写入前把损坏文件改名为
`conversations.json.corrupt-<millis>`（`:312-320`）。无树元数据的历史记录由
`migrateLegacyJsonToDrift()`（`lib/data/legacy_conversation_migration.dart:15`）线性重建后导入，
成功后才清空 JSON（`:33-34`）。

辅助类型：

| 类型 | 位置 | 关键点 |
| --- | --- | --- |
| `ConversationSummary` | `conversation_repository.dart:11` | 列表行；`fromConversation(…, {bool? hasActiveLongTask})` `:35`；`toPlaceholder()` `:86`（`messagesLoaded=false`） |
| `SearchHit` | `conversation_repository.dart:115` | `convoId/messageId/snippet/title` |
| `const conversationSearchLimit = 200` | `conversation_repository.dart:112` | 交互搜索命中上限 |
| `searchSnippetAround(content, index, queryLen)` | `conversation_repository.dart:129` | 片段截取（前后 16/36 字符） |

### 1.2 角色 / 世界书 / 项目 / 生图 / 素材 / 学习 / 记忆

| 仓库 | 位置 | 公开签名 |
| --- | --- | --- |
| `CharacterRepository` | `lib/data/character_repository.dart:6` | `Future<List<CharacterCard>> loadAll()` `:11`；`Future<CharacterCard?> getById(String id)` `:18`；`Future<void> save(CharacterCard card)` `:25`；`Future<void> delete(String id)` `:44` |
| `WorldInfoRepository` | `lib/data/world_info_repository.dart:8` | `Future<List<WorldInfoEntry>> loadAll()` `:13`；`Future<List<WorldInfoEntry>> loadByIds(Iterable<String> ids)` `:23`；`Future<void> save(WorldInfoEntry entry)` `:36`；`Future<void> delete(String id)` `:54` |
| `ProjectRepository` | `lib/data/project_repository.dart:16` | 见下 |
| `GenerationRepository` | `lib/data/generation_repository.dart:13` | 见下 |
| `LibraryRepository` | `lib/data/library_repository.dart:14` | 见下 |
| `StudyRepository` | `lib/data/study_repository.dart:21` | 见下 |
| `MemoryStore`（抽象） | `lib/data/memory_repository.dart:8` | `Future<String?> read()` `:9`；`Future<void> write(String markdown)` `:10`；`Future<String> locationLabel()` `:11` |
| `MemoryRepository` | `lib/data/memory_repository.dart:62` | 见下 |

`ProjectRepository`（`project_repository.dart`）：
```dart
Future<List<Project>> list()                                                   // :24
Future<Project?> get(String id)                                                // :28
Future<String> save({String? id, required String name,
                     required String instructions,
                     required List<String> fileIds})                           // :31
Future<List<String>> fileIds(String id)                                        // :80
Future<Map<String, int>> fileCounts()                                          // :87
Future<List<LibraryItem>> linkedFiles(String id)                               // :100
Future<void> delete(String id)                                                  // :110
Future<ProjectContext> context(String id)                                      // :116
```
约束：`static const maxFiles = 20`、`maxContextChars = 32000`（`:21-22`）；`save` 校验
`name 1–80 字 / instructions ≤8000 / 去重后 ≤20 份`（`:37-42`），资料必须为
`LibraryItemKind.file`（`:64-66`）。

`GenerationRepository`（`generation_repository.dart`）：
```dart
static String providerOrigin(String url)                                       // :17
Future<List<GenerationRecord>> list({String? libraryItemId})                   // :26
Future<GenerationRecord?> get(String id)                                       // :35
Future<String> record({required Attachment output, required MediaApiConfig config,
                       required String originalPrompt, required String sentPrompt,
                       String? revisedPrompt, required String conversationId,
                       required String messageId, String? parentGenerationId,
                       List<ImageEditReference> references = const []})        // :39
Future<List<Attachment>> references(GenerationRecord record)                    // :110
```

`LibraryRepository`（`library_repository.dart`）：
```dart
Future<String> get folderPath                                                  // :21
Future<List<LibraryItem>> list({LibraryItemKind? kind})                        // :23
Future<LibraryItem?> getById(String id)                                        // :33
Future<LibraryItem> importBytes({required String name,
                                 required String mimeType,
                                 required Uint8List bytes})                    // :41
Future<void> touch(String id)                                                   // :109
Future<void> delete(String id)                                                  // :114
Future<Uint8List?> readBytes(LibraryItem item)                                  // :123
Future<Attachment?> toAttachment(LibraryItem item)                              // :126
```
`importBytes` 以 SHA-256 去重（`:58-70`），串行化写入（`_imports` 队列 `:19,46-51`）。

`StudyRepository`（`study_repository.dart`）：
```dart
Future<void> ensureMigrated()                                                  // :29
Future<StudyLibrary> load()                                                     // :31
Future<void> save(StudyLibrary library)                                         // :36
Future<StudyLibrary> update(StudyLibrary Function(StudyLibrary current) mutate) // :47
Future<StudySessionMeta?> getSession(String conversationId)                     // :59
```
`update` 在单个 SQLite 事务内做读-改-写（`:52-56`）。旧 `SharedPreferences` 键
`studyLibrary.v1`（`:11`）迁移后置位 `studyLibrary.drift.v1 = true`（`:12,102`）并删除旧键（`:104`）。

`MemoryRepository`（`memory_repository.dart`）：
```dart
MemoryRepository(this._store, {this._codec = const MemoryMarkdownCodec()})      // :63
Future<void> flush()                                                            // :69
Future<T> withMaintenance<T>(Future<T> Function() action)                       // :73
Future<MemoryDocument> load({bool refresh = false})                             // :85
Future<String> locationLabel()                                                  // :110
Future<MemorySaveResult> add({required String content, String? projectId,
    String? sourceConversationId, String? sourceMessageId, String? sourceRole,
    bool pinned = true})                                                        // :112
Future<MemoryReplaceResult> replace({required Iterable<String> replacedIds,
    required String content, String? projectId, String? sourceConversationId,
    String? sourceMessageId, String? sourceRole})                                // :157
Future<MemoryImportMergeResult> mergeImport({required Iterable<MemoryEntry> additions,
    required Iterable<MemoryImportReplacement> replacements})                    // :226
Future<void> update(String id, {required String content, required bool pinned})  // :297
Future<void> delete(String id)                                                  // :324
Future<MemoryRecall> recall(String query, {String? projectId,
    int maxItems = 8, int maxChars = 4000})                                     // :343
```
写操作经 `_writeQueue` 串行化（`:398-402`；`_save` `:404` 每次 `revision + 1`）。
所有返回结构：`MemorySaveResult` `:14`、`MemoryReplaceResult` `:21`、`MemoryImportReplacement` `:35`、
`MemoryImportMergeResult` `:45`。

### 1.3 仓库装配（Riverpod）

`lib/core/providers.dart`：

| Provider | 行 | 值 |
| --- | --- | --- |
| `sharedPrefsProvider` | `:51` | 在 `main` 覆盖 |
| `secureStorageProvider` | `:55` | `const FlutterSecureStorage()` |
| `appDatabaseProvider` | `:67` | `AppDatabase()`，`main` 用同一实例覆盖 |
| `driftConversationRepositoryProvider` | `:74` | `DriftConversationRepository` |
| `conversationRepositoryProvider` | `:80` | 绑定到 drift 实现的 `ConversationRepository` |
| `memoryStoreProvider` | `:110` | `MemoryFileStore(prefs)` |
| `fullBackupServiceProvider` | `:133` | `FullBackupService(db, LibraryFileStore(), MemoryStore, prefs, BackupJournal())` |

---

## 2. Drift / SQLite

`lib/data/db/app_database.dart` 定义 schema；`app_database.g.dart` 为生成代码。
数据库通过 `driftDatabase(name: 'expert_chat')` 打开（`app_database.dart:362`），
即 `getApplicationDocumentsDirectory()/expert_chat.sqlite`（drift_flutter 0.3.0 默认）。
`schemaVersion = 16`（`:237`）。

### 2.1 表结构

**`projects`**（`:168`，行类 `Project`）主键 `{id}`

| SQL 列 | Dart | 类型 | 可空 | 默认 |
| --- | --- | --- | --- | --- |
| `id` | id | TEXT | NOT NULL | — |
| `name` | name | TEXT | NOT NULL | — |
| `instructions` | instructions | TEXT | NOT NULL | `''` |
| `created_at` | createdAt | DateTime | NOT NULL | — |
| `updated_at` | updatedAt | DateTime | NOT NULL | — |

**`conversations`**（`:7`）主键 `{id}`，`project_id → projects.id ON DELETE SET NULL`（`:8-12`）

| SQL 列 | Dart | 类型 | 可空 | 默认 |
| --- | --- | --- | --- | --- |
| `project_id` | projectId | TEXT | NULL | — |
| `id` | id | TEXT | NOT NULL | — |
| `title` | title | TEXT | NOT NULL | `'新对话'` |
| `updated_at` | updatedAt | DateTime | NOT NULL | — |
| `active_children_json` | activeChildrenJson | TEXT | NULL | — |
| `mode` | mode | TEXT | NOT NULL | `'chat'` |
| `character_id` | characterId | TEXT | NULL | — |
| `world_info_ids_json` | worldInfoIdsJson | TEXT | NULL | — |
| `outline` | outline | TEXT | NOT NULL | `''` |
| `author_note` | authorNote | TEXT | NOT NULL | `''` |
| `plot_cursor` | plotCursor | INTEGER | NOT NULL | `0` |
| `participant_ids_json` | participantIdsJson | TEXT | NULL | — |
| `venue` | venue | TEXT | NOT NULL | `''` |
| `next_speaker_index` | nextSpeakerIndex | INTEGER | NOT NULL | `0` |
| `local_cast_json` | localCastJson | TEXT | NULL | — |
| `target_total_chars` | targetTotalChars | INTEGER | NOT NULL | `0` |
| `custom_mcp_server_ids_json` | customMcpServerIdsJson | TEXT | NULL | — |
| `work_mode` | workMode | BOOLEAN | NOT NULL | `false` |

**`messages`**（`:50`）主键 `{id}`，`convo_id → conversations.id ON DELETE CASCADE`

| SQL 列 | Dart | 类型 | 可空 | 默认 |
| --- | --- | --- | --- | --- |
| `id` | id | TEXT | NOT NULL | — |
| `convo_id` | convoId | TEXT | NOT NULL | — |
| `parent_id` | parentId | TEXT | NULL | — |
| `role` | role | TEXT | NOT NULL | — |
| `content` | content | TEXT | NOT NULL | — |
| `reasoning` | reasoning | TEXT | NOT NULL | `''` |
| `model` | model | TEXT | NULL | — |
| `thinking_millis` | thinkingMillis | INTEGER | NOT NULL | `0` |
| `attachments_json` | attachmentsJson | TEXT | NULL | — |
| `citations_json` | citationsJson | TEXT | NULL | — |
| `created_at` | createdAt | DateTime | NOT NULL | — |
| `seq` | seq | INTEGER | NOT NULL | `0` |
| `speaker_id` | speakerId | TEXT | NULL | — |
| `speaker_name` | speakerName | TEXT | NULL | — |
| `kind` | kind | TEXT | NOT NULL | `'text'` |
| `search_activities_json` | searchActivitiesJson | TEXT | NULL | — |
| `applied_world_info_json` | appliedWorldInfoJson | TEXT | NULL | — |
| `long_task_json` | longTaskJson | TEXT | NULL | — |
| `turn_skill_json` | turnSkillJson | TEXT | NULL | — |

**`character_cards`**（`:86`，行类 `CharacterCardRow`）主键 `{id}`：
`id, name, description(''), personality(''), scenario(''), first_mes(''),
example_dialogs(''), system_prompt(''), created_at, updated_at`（均 TEXT/DateTime NOT NULL）。

**`world_info_entries`**（`:104`，行类 `WorldInfoEntryRow`）主键 `{id}`：
`id, title, keys_json('[]'), content(''), always_on(false), enabled(true),
priority(0), created_at, updated_at`。

**`study_entities`**（`:123`，行类 `StudyEntityRow`）主键 `{kind, id}`：
`kind, id, payload_json, sort_index(0), updated_at`。`kind ∈ {course,node,card,wrong}`（`study_repository.dart:14-17`）。

**`study_sessions`**（`:137`，行类 `StudySessionRow`）主键 `{conversation_id}`，
`conversation_id → conversations.id ON DELETE CASCADE`：
`conversation_id, path, tutor_style, topic(''), course_id(NULL), node_id(NULL), created_at`。

**`library_items`**（`:153`，行类 `LibraryItemRow`）主键 `{id}`：
`id, name, kind, mime_type, size_bytes(0), relative_path, sha256, created_at, last_used_at`。

**`project_files`**（`:178`）复合主键 `{project_id, library_item_id}`，两列均为
`ON DELETE CASCADE` 外键。

**`generation_records`**（`:187`）主键 `{id}`：`id, library_item_id(NULL, → library_items.id
ON DELETE SET NULL), conversation_id(NULL), message_id(NULL), parent_generation_id(NULL),
original_prompt, optimized_prompt, revised_prompt(NULL), model, provider_host, image_size,
references_json('[]'), created_at`。

**`backup_imports`**（`:211`，行类 `BackupImport`）主键 `{id}`：`id, committed_at`。
仅由恢复事务写入，用于区分"已提交恢复"与"中断事务"。

### 2.2 索引（`beforeOpen`，`:317-359`）

| 索引 | 表 | 列 |
| --- | --- | --- |
| `idx_conversations_project_updated` | conversations | `(project_id, updated_at DESC)` |
| `idx_conversations_updated_at` | conversations | `(updated_at DESC)` |
| `idx_generations_created` | generation_records | `(created_at DESC)` |
| `idx_generations_library` | generation_records | `(library_item_id)` |
| `idx_messages_created_at` | messages | `(created_at DESC, id DESC)` |
| `idx_messages_convo_id_seq` | messages | `(convo_id, seq)` |
| `idx_character_cards_updated_at` | character_cards | `(updated_at DESC)` |
| `idx_world_info_priority` | world_info_entries | `(priority DESC, updated_at DESC)` |
| `idx_study_entities_kind_updated` | study_entities | `(kind, updated_at DESC)` |
| `idx_study_sessions_course_node` | study_sessions | `(course_id, node_id)` |

同时 `beforeOpen` 执行 `PRAGMA foreign_keys = ON`（`:319`）。

### 2.3 迁移策略

`MigrationStrategy.onUpgrade` 为逐版本 `if (from < N)` 链（`app_database.dart:241-316`）：

| 版本 | 变更 |
| --- | --- |
| v2 | messages.parent_id、conversations.active_children_json；并按 `seq` 回填线性 `parent_id`（`:242-257`） |
| v3 | conversations 的 mode/characterId/worldInfoIdsJson/outline/authorNote/plotCursor；建 character_cards、world_info_entries |
| v4 | conversations.participantIdsJson/venue/nextSpeakerIndex；messages.speakerId/speakerName |
| v5 | conversations.localCastJson |
| v6 | messages.kind |
| v7 | messages.searchActivitiesJson |
| v8 | messages.appliedWorldInfoJson |
| v9 | conversations.targetTotalChars |
| v10 | 建 study_entities、study_sessions |
| v11 | messages.longTaskJson |
| v12 | messages.turnSkillJson |
| v13 | conversations.customMcpServerIdsJson |
| v14 | conversations.workMode |
| v15 | 建 library_items |
| v16 | 建 projects；conversations.projectId；project_files；generation_records；backup_imports |

无 `onCreate` 自定义逻辑（drift 默认建表）；所有索引通过 `CREATE INDEX IF NOT EXISTS` 在
每次打开时补齐，因此新装与已迁移库走同一路径。

### 2.4 DAO / 查询面

无独立 DAO 类，全部查询内联在仓库中。除第 1 节列出的仓库外，直接 SQL 出现在：

- `DriftConversationRepository.searchMessages`：手工 `customSelect` JOIN
  `messages`+`conversations`，`lower(content) LIKE ? ESCAPE '\'`，`LIMIT 200`（`:119-127`）。
- `FullBackupService`：`SELECT * FROM "<table>"`（`full_backup_service.dart:70`）、
  `PRAGMA table_info("<table>")`（`:153`）、`INSERT INTO "<table>" ...`（`:387-390`）。
- `AppDatabase.beforeOpen`：索引与 PRAGMA（`:317-359`）。

会话写入是差量 upsert：`_writeConversation` 先比表头字段，再按
`_matchesStoredMessage`（`:374-403`）逐条比较，仅把新增/变化行放入单个 `batch`
（`:364-371`）；`!messagesLoaded` 直接返回，不触碰消息表（`:339`）。时间戳比较按秒精度
（`_matchesStoredTimestamp` `:409-411`）。未知 `kind` 视为匹配，避免把新版本写入值降级（`:390-395`）。

---

## 3. 设置

### 3.1 模型

`SettingsState`（`lib/data/settings_state.dart:30`）字段（均为 final，`copyWith` `:312`）：

| 字段 | 类型 | 默认 |
| --- | --- | --- |
| `profiles` | `List<ProviderProfile>` | `const []` |
| `activeProfileId` | `String?` | `null` |
| `apiKey` | `String` | `''`（安全存储） |
| `selectedModel` | `String?` | `null` |
| `themeMode` | `ThemeMode` | `ThemeMode.system` |
| `searchBackend` | `SearchBackend` | `duckduckgo` |
| `searchApiKey` | `String` | `''`（安全存储） |
| `searchBrainModel` | `String?` | `null` |
| `searchMaxRounds` / `searchMaxResults` | `int` | 3 / 8（范围 1–5 / 4–12，`:20-25`） |
| `taskBudget` | `TaskBudgetPrefs` | `const TaskBudgetPrefs()` |
| `searchMode` / `imageGenMode` | `SearchMode` / `ImageGenMode` | `auto` / `auto` |
| `reasoningEffort` | `ReasoningEffort` | `high` |
| `hasReasoningEffortOverride` | `bool` | `false` |
| `systemPrompt` | `String` | `''` |
| `chatSkills` | `ChatSkillCatalog` | `const ChatSkillCatalog([])` |
| `jevConfig` / `jevApiKey` | `JevConfig` / `String` | `const JevConfig()` / `''` |
| `ui` | `UiPrefs` | `const UiPrefs()` |
| `visionApi`, `imageGenerationApi`, `ttsApi`, `asrApi` | `MediaApiConfig` | `const MediaApiConfig()` |
| `visionApiKey` … `asrApiKey` | `String` | `''`（安全存储） |
| `context` | `ContextPrefs` | `const ContextPrefs()` |
| `gateway` | `GatewayConfig` | `const GatewayConfig()` |
| `gatewayToken` / `gatewayLegacyToken` | `String` | `''` |
| `gatewayAuthSession` | `GatewayAuthSession?` | `null`（运行期注入） |
| `gatewayTokenProvider` | `Future<String> Function()?` | `null`（运行期注入，不落盘） |
| `customMcpTokens` | `Map<String,String>` | `const {}` |
| `memoryEnabled` | `bool` | `false` |
| `researchModeEnabled` | `bool` | `false` |
| `studyModeEnabled` / `creationModeEnabled` | `bool` | `true` / `true` |

计算属性（只读，不落盘）：`active` `:271`、`baseUrl` `:279`、`model` `:280`、
`reasonerModel` `:284`、`effectiveSearchBrainModel` `:288`、`config` `:297`、
`gatewayConnection` `:237`、`visionConfigured` `:242`、`canAttachImages` `:246` 等。

### 3.2 持久化键

`lib/data/settings_storage_keys.dart` 为全部键的单一来源。

**SharedPreferences（明文）**

| 键常量 | 实际键 | 类型 | 默认 / 读点 |
| --- | --- | --- | --- |
| `kSettingsProfiles` | `providerProfiles` | JSON 数组字符串 | 空；`settings_storage.dart:430` |
| `kSettingsActiveProfile` | `activeProfileId` | String | 首个 profile；`:53` |
| `kSettingsSelectedModel` | `selectedModel` | String | 无；`:235`（不在 profile.models 内则删除） |
| `kSettingsThemeMode` | `themeMode` | int（枚举 index） | `ThemeMode.system`（越界回退）；`:312-318` |
| `kSettingsSearchBackend` | `searchBackend` | String | `duckduckgo`；`:260` |
| `kSettingsSearchBrainModel` | `searchBrainModel` | String | 无；`:264` |
| `kSettingsSearchMaxRounds` | `searchMaxRounds` | int | 3，clamp 1–5；`:266` |
| `kSettingsSearchMaxResults` | `searchMaxResults` | int | 8，clamp 4–12；`:269` |
| `kSettingsComposerSearchMode` | `composerSearchMode` | String | `auto`；`:271` |
| `kSettingsComposerImageGenMode` | `composerImageGenMode` | String | `auto`；`:274` |
| `kSettingsReasoningEffort` | `reasoningEffort` | String | `high`；存在性决定 `hasReasoningEffortOverride`（`:280`） |
| `kSettingsSystemPrompt` | `systemPrompt` | String | `''`；`:242` |
| `kSettingsChatSkills` | `chatSkills` | JSON 数组字符串 | 工厂目录；`:243`（读取后按需回写规范化结果 `:249-251`） |
| `kSettingsJevConfig` | `jevConfig` | JSON 对象字符串 | `const JevConfig()`；`:283` |
| `kSettingsUiPrefs` | `uiPrefs` | JSON 对象字符串 | `const UiPrefs()`；`:320-328` |
| `kSettingsVisionApi` / `kSettingsImageGenerationApi` / `kSettingsTtsApi` / `kSettingsAsrApi` | `visionApi` / `imageGenerationApi` / `ttsApi` / `asrApi` | JSON 对象字符串 | 空配置；`:330-345` |
| `ttsApi.<protocol>` | 同左 | JSON 对象字符串 | 按 TTS 协议独立槽；`:64-65` |
| `kSettingsContextPrefs` | `contextPrefs` | JSON 对象字符串 | `const ContextPrefs()`；`:399-407` |
| `kSettingsGateway` | `expertChatGateway` | JSON 对象字符串 | 由旧键迁移；`:347-357` |
| `kSettingsMemoryEnabled` | `memoryEnabled` | bool | `false`；`:301` |
| `kSettingsResearchModeEnabled` | `researchModeEnabled` | bool | `false`；`:302` |
| `kSettingsStudyModeEnabled` | `studyModeEnabled` | bool | `true`；`:304` |
| `kSettingsCreationModeEnabled` | `creationModeEnabled` | bool | `true`；`:306` |
| `taskBudget`（字面量，未常量化） | `taskBudget` | JSON 对象字符串 | 首装 `standard` 预设，老装 `custom`；`:42-49` |
| `kSettingsProfilesCorruptBackup` | `providerProfiles.corrupt` | String（原始损坏载荷） | 解析失败时写入；`:442` |
| `kSettingsLegacyBaseUrl` / `kSettingsLegacyModel` | `baseUrl` / `model` | String | 仅迁移读；`:60,65` |
| `kSettingsLegacyDocumentService` / `kSettingsLegacyLongTaskGateway` | `documentService` / `longTaskGateway` | JSON 对象字符串 | 仅迁移读；`:370-396` |

**安全存储（flutter_secure_storage）**

| 键常量 | 实际键 | 用途 |
| --- | --- | --- |
| `providerApiKeyStorageKey(id)` | `apikey_<profileId>` | 各 provider 的 API Key（`:59`） |
| `kSettingsLegacyApiKeySecure` | `llm_api_key` | M1 单配置旧键，迁移后删除（`:54`） |
| `kSettingsSearchApiKeySecure` | `search_api_key` | 搜索后端 Key |
| `kSettingsJevApiKeySecure` | `jev_api_key` | Jev Key |
| `kSettingsVisionApiKeySecure` 等 | `vision_api_key` / `image_generation_api_key` / `tts_api_key` / `asr_api_key` | 媒体 Key |
| `ttsApiProfileSecureKey(p)` | `tts_api_key.<protocol>` | 按协议镜像（`:67-68`） |
| `kSettingsGatewayTokenSecure` | `expert_chat_gateway_token` | Gateway 旧式 token |
| `kSettingsGatewayOidc{AccessToken,RefreshToken,ExpiresAt,Subject,DisplayName}Secure` | `expert_chat_gateway_oidc_*` | OIDC 会话（`:32-40`） |
| `customMcpTokenStorageKey(id)` | `custom_mcp_token_<id>` | 自定义 MCP Bearer（`:31`） |
| `kSettingsLegacyLongTaskGatewayTokenSecure` / `kSettingsLegacyDocumentServiceTokenSecure` | `long_task_gateway_token` / `document_service_token` | 仅迁移读 |

**在 `settings_storage_keys.dart` 之外定义的持久化键**（同属设置/偏好域）：

| 位置 | 键 | 类型 |
| --- | --- | --- |
| `director_story_setup_draft.dart:106` | `directorStorySetupDraftV1` | JSON 对象字符串（schema v1） |
| `research/research_prefs.dart:11-13` | `researchSshProfiles` / `researchAiContextLines` / `researchBlockCtrlC` | JSON 数组 / int（20/36/50/100，默认 36） / bool（默认 true） |
| `research_prefs.dart:42-44` | `research_ssh_pw_<id>` / `research_ssh_key_<id>` / `research_ssh_ph_<id>` | 安全存储 |
| `model_usage_store.dart:7` | `modelUsage.v1` | JSON 字符串 |
| `update/update_prefs.dart:10` | `update_skipped_version` | String |
| `tools/upload_directory_io.dart:12` | `attachment_upload_directory` | String（仅非 Android） |
| `study_repository.dart:11-12` | `studyLibrary.v1` / `studyLibrary.drift.v1` | JSON / bool |

### 3.3 读写入口

`SettingsStorage`（`lib/data/settings_storage.dart:23`）：
```dart
SettingsStorage({required this.prefs, required this.secure,
                 required this.authService, required this.freshGatewayToken}) // :24
Future<SettingsState> load()                                                  // :35
static ThemeMode readThemeMode(SharedPreferences prefs)                       // :312
static UiPrefs readUiPrefs(SharedPreferences prefs)                           // :320
static MediaApiConfig readMediaApi(SharedPreferences prefs, String key)       // :330
static MediaApiConfig? readMediaApiOrNull(SharedPreferences prefs, String key)// :334
static GatewayConfig? readGateway(SharedPreferences prefs)                    // :347
static GatewayConfig migrateLegacyGateway(SharedPreferences prefs)            // :359
static ContextPrefs readContextPrefs(SharedPreferences prefs)                 // :399
static bool isLegacyDeepSeek(ProviderProfile p)                               // :411
static bool isDeepSeekMissingVision(ProviderProfile p)                        // :417
static bool isDeepSeekMissingFlash(ProviderProfile p)                         // :423
static ({List<ProviderProfile> profiles, bool corrupt}) readProfiles(SharedPreferences prefs) // :427
static Future<void> writeProfiles(SharedPreferences prefs, List<ProviderProfile> profiles)    // :447
Future<GatewayAuthSession?> readGatewayAuthSession()                          // :455
Future<void> persistGatewayAuthSession(GatewayAuthSession session)            // :478
Future<void> clearGatewayAuthSession()                                        // :503
```

`SettingsController`（`lib/state/settings_controller.dart:29`，`AsyncNotifier<SettingsState>`）
为唯一写入者；`build() => _storage.load()`（`:40`）。公开方法：

| 方法 | 行 | 落盘位置 |
| --- | --- | --- |
| `setMemoryEnabled` / `setResearchModeEnabled` / `setStudyModeEnabled` / `setCreationModeEnabled` | `:42/:51/:60/:69` | prefs bool |
| `apply({Object? selectedModel = SettingsState.unchanged, ThemeMode? themeMode})` | `:85` | `selectedModel` 字符串 / `themeMode` int |
| `setUiPrefs` | `:109` | `uiPrefs` JSON |
| `setApiKey` / `setProfileApiKey` | `:117/:133` | 安全存储（按 profile 串行） |
| `setTaskBudget` | `:123` | `taskBudget` JSON |
| `setSearchBackend` / `setSearchApiKey` / `setSearchBrainModel` / `setSearchMaxRounds` / `setSearchMode` / `setImageGenMode` / `setReasoningEffort` / `setSearchMaxResults` | `:160/:168/:176/:187/:195/:204/:213/:225` | prefs / 安全存储 |
| `setGatewayConfig` / `setGatewayToken` / `signInGateway` / `signOutGateway` / `setGatewayCapabilities` | `:233/:259/:273/:286/:332` | `expertChatGateway` JSON + OIDC 安全存储 |
| `addCustomMcpServer` / `updateCustomMcpServer` / `setCustomMcpEnabled` / `setCustomMcpDiscovered` / `setCustomMcpError` / `deleteCustomMcpServer` / `setCustomMcpToken` | `:345/:383/:412/:420/:434/:437/:450` | 写回 `expertChatGateway` + `custom_mcp_token_<id>` |
| `setJevConfig` / `setJevApiKey` | `:477/:488` | prefs JSON / 安全存储（串行） |
| `setChatSkills` / `setSystemPrompt` | `:504/:515` | `chatSkills` + `systemPrompt` |
| `setContextPrefs` | `:524` | `contextPrefs` JSON |
| `setMediaApiConfig(MediaApiKind, MediaApiConfig)` / `setMediaApiKey(MediaApiKind, String)` / `selectTtsProvider(SpeechApiProtocol, MediaApiConfig)` | `:531/:557/:587` | 媒体槽 JSON + 安全存储；TTS 双写协议槽 |
| `saveVerifiedConnection`（带回滚） / `selectProfile` / `addProfile` / `updateProfile` / `deleteProfile` | `:628/:700/:717/:735/:756` | profiles JSON + 安全存储 |
| `exportSettingsJson()` / `importSettingsJson(String)` | `:801/:882` | 见 §4.3 |

`saveVerifiedConnection`（`:628-697`）先记录旧 key 与三个 prefs 键，失败时独立回滚每个字段，
全部回滚失败才抛"配置未能完整保存"（`:684`）。

### 3.4 存储后端与原子写

| 平台 | 偏好后端 | 机制 |
| --- | --- | --- |
| Windows | `AtomicWindowsPreferencesStore`（`lib/data/atomic_windows_preferences_io.dart:35`） | ①写唯一临时文件 `shared_preferences.json.tmp.<pid>.<micros>.<seq>` 并 `flush`；②`MoveFileExW(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)` 单次替换（`:86-115`）；③失败重试 3 次（OS 5/32/33）（`:134-149`）；写操作经 `_pending` 串行（`:124-170`） |
| 其他平台 | 插件默认 SharedPreferences | 由 `installAtomicWindowsPreferences()` 仅在 Windows 且实例恰为 `SharedPreferencesWindows` 时替换（`:18-30`） |
| 所有平台 | `FlutterSecureStorage`（无自定义 options，`core/providers.dart:56`） | 平台默认 |

启动顺序（`lib/main.dart:52-67`）：`installAtomicWindowsPreferences()` →
`SharedPreferences.getInstance()`（与 `AppDatabase()` 并发）→ `FullBackupService.recoverPending()`
→ 并行 `migrateLegacyJsonToDrift()` 与 `StudyRepository.ensureMigrated()` → `runApp`。
任一步抛错则渲染 `StartupErrorApp`（`:78-82`）。

其他原子写：

- 记忆 Markdown：`MemoryFileStore.write`（`memory_file_store_io.dart:56-87`）写 `.tmp` →
  原文件改名 `.bak` → `.tmp` 改名主文件 → 删除 `.bak`；异常时从 `.bak` 恢复。读取时若主文件缺失
  且无 `.tmp` 在途，则把 `.bak` 复位（`:36-50`）。
- 恢复日志：`.tmp` + `rename`（`backup_journal_io.dart:25-27`），已存在日志时拒绝覆盖（`:23`）。
- 素材库：`writeAsBytes(flush: true)`（`library_file_store_io.dart:52`），无临时文件替换。

---

## 4. 备份 / 恢复契约

### 4.1 容器格式

`lib/data/backup_codec.dart`：

| 项 | 值 |
| --- | --- |
| 魔数 | `ECBACKUP`（8 字节 ASCII，`:10`） |
| 头部 | 44 字节：magic(8) + `uint32` JSON 长度(4) + SHA-256(32)（`:11,18-22`） |
| 载荷 | UTF-8 JSON（未压缩、未加密） |
| 上限 | `maxBytes = 128 MiB`（`:8`）；超出则 `FormatException` |
| 版本 | `version = 1`（`:9`），写入 payload 的 `version` 字段 |

`encode`/`decode`：`static Uint8List encode(Map<String, dynamic> payload)`（`:13`）、
`static Map<String, dynamic> decode(Uint8List bytes)`（`:26`）。校验顺序：长度 → 魔数 →
声明长度与实际长度一致 → SHA-256 → `version == 1`。

### 4.2 JSON schema

`FullBackupService.exportBackup()`（`full_backup_service.dart:63-107`）产出：

```json
{
  "version": 1,
  "schemaVersion": 16,
  "createdAt": "<UTC ISO-8601>",
  "tables": { "<table>": [ { "<column>": <string|number|null> } ] },
  "files":  { "<library_item.id>": "<base64 bytes>" },
  "memory": "<Markdown>",
  "preferences": { "<key>": <string|bool|number> }
}
```

- `tables` 恰为 `tableNames`（`:31-42`）：`projects, character_cards, world_info_entries,
  library_items, conversations, messages, study_entities, study_sessions, project_files,
  generation_records`。**不含** `backup_imports`。
- 行值为漂移生成的 SQL 原值；日期以 drift 默认序列化落入 JSON。
- 生成在单个 `db.transaction` 内；每表行数累加后校验 `maxRecords = 100000`（`:30,71-72`）；
  累计近似字节超限即抛（`:75-77,89-92`）。
- `files` 逐条复算 SHA-256 与 `size_bytes`，任一不符即整体拒绝，不产出不完整备份（`:82-94`）。

**包含**：上述 10 张表、素材库字节、`memory/global.memory.md` 全文、`preferenceKeys` 白名单。
**排除**（显式白名单 `preferenceKeys`，`:46-61`）：安全存储中的任何密钥/token、provider profiles、
Gateway/端点配置、SSH 凭据、`providerProfiles`、`modelUsage.v1`、`attachment_upload_directory`、
`research*`、`directorStorySetupDraftV1`、`studyLibrary.*` 标记、更新跳过版本等。
注意白名单内含 `searchMaxRounds` / `searchMaxResults` / `composerSearchMode` /
`composerImageGenMode` / `reasoningEffort` / `systemPrompt` / `chatSkills` / `memoryEnabled` /
`studyModeEnabled` / `creationModeEnabled` / `themeMode` / `uiPrefs` / `contextPrefs` / `taskBudget`。

### 4.3 版本兼容

`BackupMigrations`（`lib/data/backup_migrations.dart`）：

| 项 | 值 |
| --- | --- |
| `currentSchema` | 16（`:4`） |
| `supportedSchemas` | `{15, 16}`（`:5`） |
| 拒绝 | `source < 1`、`source > target`、`target != 16`、`source ∉ {15,16}`（`:20-32`） |
| v15→v16 | 校验表集合恰为 `_v15Tables`（7 张表，`:6-14`）；为每条 conversation 补 `project_id: null`；补空 `projects` / `project_files` / `generation_records`（`:35-60`） |
| 同版本 | 原样返回（`:33`） |

规则：绝不通过丢弃未知字段/表来"凑兼容"；转换后仍执行 §4.4 全量校验。

预览：`BackupPreview`（`full_backup_service.dart:507`）暴露 `sourceSchemaVersion`（`:510`）、
`targetSchemaVersion`（`:511`）、`requiresUpgrade`（`:512`）、`count(table)`（`:513`）、
`memories`（`:514`，解码 Markdown 计数）、`createdAt`（`:518`）。

### 4.4 校验

`_validate(payload)`（`full_backup_service.dart:119-249`）依次检查：

1. 顶层字段集合恰为 `{version, schemaVersion, createdAt, tables, files, memory, preferences}`（`:120-131`）。
2. `schemaVersion == db.schemaVersion`（`:132-134`）。
3. 表名集合与 `tableNames` 完全一致；preferences 键是白名单子集（`:141-149`）。
4. 每行字段集合等于表列集合、值仅 `String|num|null`；`PRAGMA table_info` 校验 NOT NULL 与 TEXT/INTEGER 类型（`:151-176`）。
5. 主键非空、无重复（`:167,177-180`）。
6. 所有 `*_json` 字段可解析：对象型为 `{active_children_json, long_task_json, turn_skill_json, payload_json}`，
   其余为数组（`:181-194`）。
7. `messages` 的 `parent_id` 必须存在且同 `convo_id`，分支不得成环（`:197-217`）。
8. `library_items` 与 `files` 一一对应，`size_bytes` 与 SHA-256 校验（`:218-228`）。
9. preferences 值类型：`*Enabled` 为 bool，`{themeMode, searchMaxRounds, searchMaxResults}` 为 int，
   其余为 String（`:229-248`）。

### 4.5 恢复（additive）语义

`restoreCopies(BackupPreview preview, {bool restorePreferences = false})`
（`full_backup_service.dart:251`）：

1. 重新 `_validate`；若存在未处理恢复日志则拒绝（`:256-257`）。
2. **ID 全量重映射**：`remap(id) => idMap.putIfAbsent(id, _uuid.v4)`（`:259`），所有 `id` 与
   `*_id` 列换新；`*_json` 内 `id`/`Id`/`Ids` 键、`*_ids_json`、`references_json` 一并重映射
   （`:288-328`, `_remapJson` `:483-505`）。
3. 特殊 JSON 处理：`custom_mcp_server_ids_json → '[]'`（端点绑定不可移植，`:291-293`）；
   `long_task_json` 非终态一律改为 `cancelled`，并清空 `baseUrl/uploadBaseUrl/providerProfileId/
   taskId/remoteFileIds`（`:294-311`）；`active_children_json` 重映射键与值（`:312-319`）。
   `library_items.relative_path` 按新 id 重算（`:274`）。
4. 记忆合并：只重映射 `- [id:…]` 与 `source_*_id/project_id` 元数据行，`revision` 递增；
   现有 Markdown 原样保留，导入条目追加在后（`:333-362`）。
5. 先写 undo 日志（`BackupJournal.write`，`:372`），内容：
   `{id, memory: 旧全文, files: [新 staged 相对路径], preferences: {键: 旧值}}`（`:366-371`）。
6. 写素材文件 → 单事务内 `INSERT` 所有行 → 写记忆 → 写偏好 → 插入 `backup_imports` 提交标记
   （`:373-405`）。异常则 `recoverPending()` 后 `rethrow`（`:406-409`）。
7. 成功后清理日志与标记，清理失败被吞掉（下次启动继续，`:412-414`）。

**结果**：现有数据永不覆盖，每次导入都生成新副本（新 UUID）；素材字节复制而非引用。

### 4.6 恢复日志与回滚

`BackupJournal`（`backup_journal_io.dart`）位于
`<ApplicationSupport>/restore-journal.json`（`:12`）。

`recoverPending()`（`full_backup_service.dart:417-449`）：
若 `backup_imports` 中存在日志 id ⇒ 已提交，仅清日志/标记；否则回滚：
先校验 `undo['files']` 全部为合法素材路径（`validateLibraryPath`，`:425-428`），恢复旧记忆与旧偏好，
再逐路径删除素材 —— **但若该路径已被活跃 DB 行引用则保留**（`:438-443`）。

Web 平台：`BackupJournal` 为空实现（`backup_journal_stub.dart`），`BackupFile.save/pick`
抛 `UnsupportedError`（`backup_file_stub.dart`）。

### 4.7 设置快照（另一种导出物）

`SettingsBundle`（`lib/data/settings_bundle.dart`）：`format = "expert-chat-settings"`，
`version = 1`，文件名 `expert-chat-settings.json`，上限 1 MiB（`:10-13`）。
`decode` 允许 UTF-8 BOM（`:24-37`），校验 `format` 与 `version ≤ currentVersion`（`:50-60`）。
导出内容见 `SettingsController.exportSettingsJson`（`settings_controller.dart:801-879`）：
profiles（含明文 apiKey）、selectedModel、themeMode、search、imageGenMode、taskBudget、
reasoningEffort、systemPrompt、jev、chatSkills、ui、vision/imageGeneration/tts/ttsProfiles/asr、
context、gateway（含 token）、customMcpTokens、四个功能开关。**该文件含明文密钥**。
导入（`importSettingsJson` `:882`）会删除导入清单之外的旧 profile 与其 key（`:910-914`），
并把带 `localProcess` 的自定义 MCP 强制置为停用（`:1121-1135`）。

---

## 5. 磁盘布局

| 路径 | 平台 | 写入方 | 内容 |
| --- | --- | --- | --- |
| `<Documents>/expert_chat.sqlite`（+ `-wal`/`-shm`） | 全部 | drift_flutter 默认 | 主数据库 |
| `<ApplicationSupport>/shared_preferences.json` | Windows | `AtomicWindowsPreferencesStore` | 偏好（原子替换） |
| `<ApplicationSupport>/conversations.json` | 全部（仅遗留） | `JsonConversationRepository` | M1 JSON 历史；迁移后清空 |
| `<ApplicationSupport>/restore-journal.json` | 非 Web | `BackupJournal` | 恢复 undo 日志 |
| `<ApplicationSupport>/memories/global.memory.md`（另有 `.tmp`、`.bak` 临时/备份副本） | 非 Web | `MemoryFileStore` | 长期记忆 Markdown |
| `<Documents 或 ExternalStorage>/ExpertChat/素材/images/<id>.<ext>` | 非 Web | `LibraryFileStore` | 图片素材（`:31`） |
| `<…>/ExpertChat/素材/files/<id>.<ext>` | 非 Web | `LibraryFileStore` | 文档素材 |
| `<ApplicationSupport>/tts-voice-packs/<file>` | 非 Web | `custom_tts_voice_installer.dart:51-59` | 内置音色样本 |
| `<ApplicationSupport>/tts-voice-clone/user-voice.{mp3,wav}` | 非 Web | `media_api_settings_card.dart:405-414` | 用户克隆样本（≤ ~7 MB） |
| `<ApplicationSupport>/code-preview-webview/` | Windows | `local_html_surface_native.dart:30` | WebView2 用户数据目录 |
| `<tmp>/expert_chat_preview_<sha256>.html` | 桌面 | `html_preview_launcher_io.dart:25-30` | 外链预览；由 `AppCacheService` 仅按该前缀清理（`app_cache_service_io.dart:13-48`） |
| `<tmp>/expert-chat-asr/recording-<n>.wav` | 非 Web | `mimo_speech_input_service.dart:146-158` | 录音临时文件 |
| `<tmp>/expert-chat-tts/speech-<req>-<chunk>.<ext>` | 非 Web | `text_to_speech_service_io.dart:683-693` | TTS 分块音频 |
| `<tmp>/expert-chat-share-<millis>.md` | 移动 | `chat_page.dart:428-433` | 分享用临时 Markdown |
| `<tmp>/ota`（Android）/ `<Downloads>` | Android/桌面 | `update_downloader_io.dart:116-129` | 更新包 |
| 用户选择路径 | 桌面/移动 | `FilePicker.saveFile` | 对话 `.md`、记忆 `.md`、设置 `.json`、`.ecbackup` |

Web 平台：`LibraryFileStore` 退化为进程内 `Map`（`library_file_store_stub.dart`），记忆存
`memory.global.markdown` 偏好键（`memory_file_store_stub.dart`）。

**路径解析 API**

```dart
String libraryRelativePath(String id, String fileName, bool image)  // lib/data/library_paths.dart:3
String validateLibraryPath(String path)                              // lib/data/library_paths.dart:15
```
`libraryRelativePath` 要求 id 匹配 `^[a-zA-Z0-9_-]+$`，扩展名限 `[a-z0-9]{1,8}`，否则 `bin`；
`validateLibraryPath` 只接受 `^(images|files)/[a-zA-Z0-9_-]+\.[a-z0-9]{1,8}$`，并统一为 `/`。
素材目录根本身由 `LibraryFileStore.rootPath`（`library_file_store_io.dart:16-32`）解析：
Android 优先 `getExternalStorageDirectory()`，回退 `getApplicationDocumentsDirectory()`；其余平台
用 Documents，再拼 `ExpertChat/素材`。

---

## 6. 序列化契约

### 6.1 会话 / 消息（`lib/data/models.dart`）

`Conversation.toJson` `:980` / `fromJson` `:1004`：

| 键 | 类型 | 备注 |
| --- | --- | --- |
| `id` | String | 缺省生成 UUIDv4 |
| `recoveredStorage` | Map<String,String> | 可选，仅当非空 |
| `title` | String | 默认 `'新对话'` |
| `updatedAt` | ISO-8601 | 缺失→now，损坏→epoch（`_parseStoredTime` `:507`） |
| `activeChildren` | Map<String,String> | 键为父 id 或 `''`（`kRootKey` `:708`） |
| `projectId` | String? | 可选 |
| `messages` | List\<ChatMessage\> | 全部节点 |
| `mode` | String | `chat/story/ensemble/study`（`ConversationMode.fromWire`） |
| `characterId` | String? | 可选 |
| `participantIds` | List\<String\> | 可选 |
| `localCast` | List\<CharacterCard\> | 可选 |
| `worldInfoIds` | List\<String\> | 可选 |
| `customMcpServerIds` | List\<String\> | 可选 |
| `outline` / `authorNote` / `venue` | String | 空串省略 |
| `plotCursor` / `nextSpeakerIndex` / `targetTotalChars` | int | 0 省略 |
| `workMode` | bool | 仅 `true` 写出 |

`ChatMessage.toJson` `:643` / `fromJson` `:668`：`id`、`recoveredStorage`（可选）、`role`（wire 字符串）、
`parentId`（可选）、`content`、`reasoning`（始终写）、`model`（可选）、`thinkingMillis`、
`speakerId`/`speakerName`（可选）、`kind`（非 `text` 才写）、`attachments`、`citations`、
`searchActivities`、`appliedWorldInfo`、`longTask`、`turnSkill`、`createdAt`（ISO）。

子对象：
- `Attachment.toJson` `:280`：`id, name, mimeType, sizeBytes, text, truncated, parseError?, imageBase64?, remoteUrl?`
- `Citation.toJson` `:321`：`index, title, url, snippet`
- `SearchActivityItem` `:343`：`title, url?`
- `SearchActivity` `:450`：`id, kind, query, status, resultCount, startedAt?, finishedAt?,
  toolName?, toolArguments?, resultText?, retryOfId?, error?, items?, reasoningOffset?`
  （`fromJson` 把残留 `running` 读成 `failed` 并附中断说明，`:477-485`）
- `LongTaskState` `:111`：`status, providerProfileId, providerName, baseUrl, uploadBaseUrl?,
  model, taskId?, remoteFileIds?, progress, lastEventId, detail?, error?, startedAt, updatedAt`；
  兼容旧键 `responseId → taskId`（`:139`）
- `WorldInfoHit`（`domain/story/story_prompt_assembler.dart:27`）：`id, title, alwaysOn`
- `TurnSkillMark`（`chat_skill.dart:18`）：`id, name, source`

### 6.2 角色 / 世界书（`lib/data/story_models.dart`）

| 模型 | 键 |
| --- | --- |
| `CharacterCard.toJson` `:78` | `id, name, description, personality, scenario, firstMes, exampleDialogs, systemPrompt, createdAt, updatedAt` |
| `WorldInfoEntry.toJson` `:152` | `id, title, keys(List\<String\>), content, alwaysOn, enabled, priority, createdAt, updatedAt` |
| `ConversationMode` `:6` | `wire = name`；`fromWire` 未知→`chat` |

### 6.3 学习（`lib/data/study_models.dart`）

| 模型 | 键 |
| --- | --- |
| `StudyLibrary.toJson` `:598` | `version: 1, courses[], nodes[], cards[], wrongItems[], sessions[]` |
| `StudyCourse` `:143` | `id, title, sourceType, sourceSummary, status, createdAt, updatedAt` |
| `StudyNode` `:215` | `id, courseId, parentId, title, orderIndex, kind, explainCache, mastery?, progress` |
| `StudyQuizItem` `:271` | `id, stem, type, options[], answerKey, answerText, explanation, difficulty, nodeId?, courseId?, createdAt` |
| `StudyWrongItem` `:403` | `id, quizSnapshot(object), userAnswer, missCount, status, lastMissedAt` |
| `StudyCard` `:488` | `id, front, back, hint, ease, intervalDays, repetitions, dueAt, lastReviewedAt?, courseId?, nodeId?, quizItemId?, suspended, createdAt` |
| `StudySessionMeta` `:546` | `conversationId, path, tutorStyle, topic, courseId?, nodeId?, createdAt` |

wire 映射：`StudyNodeProgress.inProgress → 'in_progress'`（`:31-43`）；`StudyQuizType.boolType → 'bool'`
（`:73-85`）；其余 `wire = name`。

### 6.4 项目 / 素材 / 生图

这些模型没有 `toJson`：项目、素材、生图记录直接走 drift 行类
（`Project` `app_database.g.dart:159`、`LibraryItemRow` `:4770`、`GenerationRecord` `:5672`）。
`LibraryItem`（`library_models.dart:3`）为内存模型，字段与 `library_items` 列一一对应。
`GenerationRecord.referencesJson` 为数组，元素
`{libraryItemId, sha256, name}`（`generation_repository.dart:78-82`）。

### 6.5 设置模型

| 模型 | 位置 | 顶层键 |
| --- | --- | --- |
| `UiPrefs` | `ui_prefs.dart:388` | `textScale, density, messageStyle, markdownStyle, contentWidth, colorTheme, styleVersion(=2), cornerStyle, chatSurface, liveMarkdown, ttsSpeed, ttsAutoEmotion, ttsVoicePackId` |
| `ContextPrefs` | `context_prefs.dart:35` | `enabled, contextWindowTokens, reservedOutputTokens, maxHistoryMessages`（读取时 clamp 4096–2e6 / ≥512 / 4–64） |
| `TaskBudgetPrefs` | `task_budget_prefs.dart:48` | `preset, workSeconds, maxSearches, maxToolCalls`（clamp 30–3600 / 0–192 / 0–192） |
| `JevConfig` | `jev_config.dart:28` | `enabled, model, minConfidence` |
| `MediaApiConfig` | `media_api_config.dart:419` | `baseUrl, model, voice, voiceDesignPrompt, voiceClonePath, imageSize, speechProtocol` |
| `ProviderProfile` | `provider_profile.dart:54` | `id, name, baseUrl, chatModel, reasonerModel, models[]`（不含 apiKey） |
| `GatewayConfig` | `gateway_config.dart:299` | `enabled, baseUrl, uploadBaseUrl, authServiceUrl, oidcClientId, oidcRedirectUri, taskModel, taskPollSeconds, requestTimeoutSeconds, capabilitiesDiscovered, capabilities[], mcpTools[], serverVersion?, customMcpServers[]` |
| `CustomMcpServer` | `gateway_config.dart:117` | `id, name, baseUrl, enabled, toolsDiscovered, tools[], localProcess?, computerUse?, allowForeground?, serverVersion?, lastError?` |
| `McpProcessConfig` | `mcp_process_config.dart:15` | `command, arguments[], workingDirectory` |
| `SshProfile` | `research/ssh_profile.dart:53` | `id, name, host, port, username, authType, trustedHostKeyFingerprint?, lastUsedAt?`（无密码） |
| `DirectorStorySetupDraft` | `director_story_setup_draft.dart:53` | `version(=1), premise, requirements, styleIds[], beatCount, targetTotalChars, strictReview, generatedDraft?, generationFingerprint?, savedAt` |

### 6.6 记忆 Markdown（`domain/memory/memory_codec.dart`）

```markdown
---
schema: 1
scope: global
revision: <int>
updated_at: <ISO-8601>
---

# Expert Chat 长期记忆

> 由 Expert Chat 管理。每条内容均由用户手动保存或确认。

- [id:<uuid>] <单行内容>
  - pinned: <true|false>
  - created_at: <ISO>
  - updated_at: <ISO>
  - source_conversation_id: <id>   (可选)
  - source_message_id: <id>        (可选)
  - source_role: <role>            (可选)
  - project_id: <id>               (可选)

```
`encode` `:15` / `decode` `:55`。解码宽松：只识别 `^- \[id:(…)\] (.*)$` 与 `^  - ([a-z_]+):\s?(.*)$`，
畸形行跳过；`pinned` 仅显式 `false` 视为按需（`:94`）；缺失时间→epoch（`:118-119`）。
导入器 `MemoryTransferService`（`memory_transfer.dart:62`）额外要求包含标题与 `schema: 1`（`:76-79`），
上限 2 MiB / 1000 条（`:67-68`），并做 ID 格式与内容安全校验（`memory_safety.dart`，
`maxContentChars = 1200`）。

---

## 7. 值得注意的耦合与歧义

1. **两套会话仓库并存**：`JsonConversationRepository` 仍保留 `saveAll` 语义并被
   `migrateLegacyJsonToDrift` 用作迁移源；生产读路径全走 drift。JSON 写入是整文件覆盖，无原子替换。
2. **`saveAll` 的删除语义**：`DriftConversationRepository.saveAll` 会删除不在入参中的会话（`:240-246`），
   而 `saveConversation` 不会；`messagesLoaded == false` 的占位会话必须走后者（`:339`）。
   调用方混淆两者会丢历史。
3. **`recoveredStorage` 是写入旁路**：未知/损坏的 JSON 列被原样保存并在下次写入时优先复用
   （`_writeConversation` `:265-289`、`_attachmentsJson` 等 `:523-561`）。这保证不丢数据，
   但也意味着"修复"某列必须显式清空 `recoveredStorage` 对应键。
4. **百分比/整数类型**：备份校验要求 TEXT 列值为 String、INTEGER 列为 int（`full_backup_service.dart:171-175`），
   而导出直接用 drift 的 `row.data`；若未来某列改为 REAL，导入校验需同步。
5. **完整备份不含设置中的敏感项**：`preferenceKeys` 是正向白名单，新增设置项默认不进入备份；
   同时 `custom_mcp_server_ids_json` 在恢复时被强制清空，`long_task_json` 被改为 `cancelled`。
6. **两套"配置导出"**：`.ecbackup`（不含密钥，additive 恢复）与 `expert-chat-settings.json`
   （含明文密钥，覆盖式导入）语义完全相反，均出现在设置页，需要区分。
7. **`settings_storage_keys.dart` 不是唯一键源**：`taskBudget`（`settings_storage.dart:42-48`、
   `settings_controller.dart:128`）与若干领域键（§3.2 表）以字面量散落各处。
8. **`kSettingsLegacyApiKeySecure` 清理条件**：仅当在某 profile 槽中找到同值 key 才删除（`settings_storage.dart:132-146`）；
   profile JSON 损坏时保留旧键。
9. **`settingsVersion 16` 三处重复**：`AppDatabase.schemaVersion`（`:237`）、
   `BackupMigrations.currentSchema`（`:4`）、导出写出的 `schemaVersion` 来自 `db.schemaVersion`。
   升级 schema 时必须同时改 `supportedSchemas`，否则旧备份被拒而非迁移。
10. **`_parseStoredTime` 把损坏时间落到 epoch**（`models.dart:507-516`），而 `ConversationSummary`
    排序依赖 `updatedAt`，因此损坏记录会沉到列表底部而非置顶。
11. **素材去重仅按 sha256**：不同名字的同字节文件复用同一条 `library_items` 行与同一磁盘文件
    （`library_repository.dart:58-70`）；备份恢复则总是生成新行/新文件。
12. **`LibraryFileStore` 在 Android 使用外部存储**，其余平台用 Documents；数据库/记忆/日志在
    Application Support 与 Documents 中分处不同根目录，卸载/备份工具的行为可能不一致。
