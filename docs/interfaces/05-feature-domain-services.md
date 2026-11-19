# 05 · 功能域服务边界（LLM / Chat / 持久化核心之外）

> 分支：`fix/post-rollback-bugs`。范围：`lib/domain/*`（media / speech / research / study / story / memory / document / share / update / export / notify / cache / support / html / clipboard / errors）与除 `settings_controller.dart`、`chat_controller.dart` 之外的 `lib/state/*_controller.dart`。
> 仅记录**对外接口**与边界事实；实现细节（codec/storage 格式）见各自源码。所有签名均照抄源码并标注 `file:line`。路径相对仓库根。

---

## 0. 总览

| 子系统 | 主入口（public） | 构造方 | 外部协议 |
|---|---|---|---|
| media | `OpenAiCompatibleMediaProvider`、`ImageGenerationService`、`ImagePromptOptimizer`、`ImageReferencePreparer`、`GenerationCatalog` | `core/providers.dart:225`、`state/chat/media.dart:290` | HTTPS（OpenAI 兼容 `/images/*`、`/audio/speech`、`/chat/completions`、DeepSeek `/v1/tools/*`、百炼 DashScope） |
| speech | `SpeechInputService`/`SystemSpeechInputService`、`MimoSpeechInputService`、`TextToSpeechService`/`ApiTextToSpeechService`/`SystemTextToSpeechService`/`FallbackTextToSpeechService`、`SentenceStreamer`、`SpeechChunkQueue` | `core/providers.dart:239/244/256` | 平台语音识别插件（speech_to_text）、`record` 麦克风、`just_audio`、`flutter_tts`、云端 ASR/TTS HTTPS |
| research | `ResearchSshClient`/`ResearchSshClientIo`、`TmuxService`、`ResearchCopilotService`、`TerminalInputGuard`、`TerminalTranscriptBuffer` | `state/research_terminal_controller.dart:135–141` | SSH（dartssh2，TCP 22）；远程 shell/PTY；远程 `tmux` 命令；LLM `streamChat` |
| study | `CourseTreeCodec`、`QuizCodec`、`SrsScheduler`、`StudyPromptAssembler`、`TutorStyle`/`StudyPath` | `state/study_controller.dart:23–26`、若干页面 | 无网络，自身不调用 LLM（controller 调用） |
| story | `StoryAiAssist`、`StoryPromptAssembler`、`StoryLengthBudget`、`StorySceneState`、`StoryGenerationIntentResolver`、`DirectorProseStyle`、`StudioAssetCodec`/`StudioAssetIo` | `features/story/story_panel.dart:351`、`features/story/ai_assist_widgets.dart:58`、`features/story/studio_asset_actions.dart:9` | LLM `streamChat`；文件选择/保存 |
| memory | `MemoryCandidateService`、`MemoryTransferService`、`MemoryBackupFileService`、`MemorySafety`、`MemoryMarkdownCodec` | `core/providers.dart:209–219` | LLM `streamChat`；file_picker / share_plus |
| document | `DocumentServiceClient`、`DocumentPatch`/`DocumentOp`、`DocumentEditTools`、`DocumentConvert` | `core/providers.dart:235`；工具定义于 `state/chat/generation.dart:126–129` | MCP JSON-RPC（HTTP POST `…/mcp` 或本地 stdio） |
| share | `SharedIntake`、`SharedPayload` | `features/shell/app_shell.dart:50` | Android MethodChannel `expert_chat/share` |
| update | `AppUpdateChecker`、`UpdateDownloader`、`ShorebirdPatchService`、`InstallApk`、`UpdatePrefs`、`update_ui.dart` | `features/settings/widgets/about_update_tile.dart`、`features/shell/app_shell.dart:57–61` | GitHub REST API、HTTPS 下载、Shorebird 插件、Android MethodChannel `expert_chat/install` |
| export | `ConversationExport` | `features/chat/chat_page.dart:1451` 等 | file_picker |
| notify | `GenerationNotify`、`GenerationKeepAlive` | `features/shell/app_shell.dart:52`；`state/chat/*` | `flutter_local_notifications`、`wakelock_plus`、MethodChannel `expert_chat/generation` |
| cache | `AppCacheService`、`CacheClearResult` | `core/providers.dart:324` | 本地文件系统 |
| support | `DiagnosticReport`、`DiagnosticInfo`、`DiagnosticTrace`、`readDiagnosticCounts` | `features/settings/support_page.dart` | 无网络 |
| html | `HtmlSnippet`/`extractHtmlSnippets`、`buildSandboxedHtmlPreview` | `features/chat/widgets/*`（`html_preview_page.dart`、`message_bubble.dart`） | WebView + CSP（无网络） |
| clipboard | `ClipboardMedia`、`readClipboardMedia` | `features/chat/chat_page.dart:893` | `pasteboard`；Windows FFI（user32/kernel32） |
| errors | `AppFailure`、`FailureKind`、`redactDiagnostics` | 全局 UI 错误路径 | — |

---

## 1. Media（`lib/domain/media/`）

### 1.1 `OpenAiCompatibleMediaProvider` — `openai_compatible_media_provider.dart:80`

单例 Dio（`connectTimeout 30s`、`receiveTimeout 3min`、`sendTimeout 1min`），构造函数 `OpenAiCompatibleMediaProvider({Dio? dio})`（`:81`）。由 `mediaApiProvider`（`core/providers.dart:225`）构造一次，`MimoSpeechInputService`、`ApiTextToSpeechService`、`ImageGenerationService` 共享。

| 方法 | 签名（file:line） |
|---|---|
| 生图/图生图 | `Future<GeneratedImage> generateImage({required MediaApiConfig config, required String apiKey, required String prompt, CancelToken? cancelToken, List<int>? referenceImageBytes, String referenceMimeType = 'image/png', String referenceFileName = 'reference.png', List<ImageEditReference> referenceImages = const []})` — `:113` |
| TTS | `Future<SynthesizedSpeech> synthesizeSpeech({required MediaApiConfig config, required String apiKey, required String text, double? speed, CancelToken? cancelToken, Uint8List? voiceSampleBytes, String voiceSampleMimeType = 'audio/wav'})` — `:418` |
| ASR（DeepSeek） | `Future<String> transcribeDeepSeekSpeech({required MediaApiConfig config, required String apiKey, required Uint8List audioBytes, String filename = 'recording.wav', CancelToken? cancelToken})` — `:513` |
| ASR（MiMo） | `Future<String> transcribeMimoSpeech({required MediaApiConfig config, required String apiKey, required Uint8List audioBytes, required String mimeType, String language = 'auto', CancelToken? cancelToken})` — `:932` |
| 常量 | `ttsSizeLimitCancelReason`（`:101`）、`imageDownloadSizeLimitCancelReason`（`:106`） |
| 顶层工具 | `String deepSeekToolsUrl(String baseUrl, String tool)` — `:11`；`Uint8List pcm16leToWav(Uint8List pcm, {required int sampleRate})` — `:18` |

**协议明细**

| 能力 | HTTP | 端点 | 鉴权/载荷 |
|---|---|---|---|
| 文生图 | `POST` | `{baseUrl}/images/generations`，JSON `{model, prompt, size?}` | `Authorization: Bearer <apiKey>`、`Accept: application/json`（`:147`） |
| 图生图 | `POST` | `{baseUrl}/images/edits`，multipart：`model/prompt/size` + 文件字段（多参考 `image[]`，单参考 `image`），每张 ≤20 MB（`:204`、`:180`） | 同上，multipart boundary 交由 Dio |
| 图片 URL 回源 | `GET` | 响应中的绝对/相对 URL（相对按 baseUrl 解析），≤20 MB、最多重试 1 次，仅重试 GET 不重发生成（`:316`） | 无额外鉴权 |
| OpenAI TTS | `POST` | `{baseUrl}/audio/speech`，JSON `{model, input, voice, response_format:'mp3', speed?}`；`speed` clamp 0.25–4.0（`:553`） | `Accept: audio/mpeg` |
| MiMo TTS | `POST` | `{baseUrl}/chat/completions`，`messages=[user(设计指令), assistant(正文)]` + `audio:{format:'wav', voice|optimize_text_preview}`（`:870`） | JSON；clone 模式 `audio.voice` 为 `data:audio/...;base64,…`，样本 ≤7 MB 原文件（`:905`） |
| 百炼 Qwen3-TTS | `POST` | `{baseUrl}/services/aigc/multimodal-generation/generation`，`{model, input:{text, voice, language_type, instructions?, optimize_instructions?}}`（`:622`） | JSON |
| 百炼 Qwen-Audio / CosyVoice | `POST` | `{baseUrl}/services/audio/tts/SpeechSynthesizer`，`{model, input:{text, voice, format:'mp3', sample_rate:24000, rate, instruction?}}`；instruction 权重截断 100（CJK=2）（`:651`、`:811`） | JSON；要求 Workspace Base URL（`hasAliyunWorkspaceBaseUrl`） |
| 百炼返回音频 | `GET` | `output.audio.url`（≤25 MB，回源下载后返回，避免过期 URL） | — |
| DeepSeek TTS | `POST` | `{origin}/v1/tools/tts`，`{text, voice_id:'stella'|'tide', format:'pcm', filter_markdown:true}`，响应 `application/octet-stream`，24 kHz PCM→WAV（`:476`、`:11`） | `Accept: application/octet-stream` |
| DeepSeek ASR | `POST` | `{origin}/v1/tools/asr`，multipart `file`；≤8 MiB / 120 s，返回 `{text}`（`:525`） | — |
| MiMo ASR | `POST` | `{baseUrl}/chat/completions`，`messages[0].content=[{type:'input_audio', input_audio:{data:'data:<mime>;base64,…'}}]` + `asr_options.language`（`:951`） | — |

- 协议选择靠 `MediaApiConfig.effectiveSpeechProtocol`（`data/media_api_config.dart:287`）在 4 个枚举间 switch（`:430`）：`openAiAudio | mimoChatCompletions | aliyunModelStudio | deepseekTools`（枚举定义 `data/media_api_config.dart:491`）。
- 所有网络错误经 `_humanizeError`（`:1211`）统一成中文 `Exception`，401/404/429/超时各有文案；Base64/尺寸校验集中在 `_normalizeBase64`（`:1154`）、`_parseBase64Image`（`:1112`）。
- 大小上限：音频 25 MB、Base64 32 M 字符、下载图 20 MB；超限以 `cancelToken.cancel(常量原因)` 中止，调用方按 reason 区分「内部超限」与「用户取消」。

### 1.2 `ImageGenerationService` — `image_generation_service.dart:31`

`const ImageGenerationService({required this.getProvider})`，`getProvider: OpenAiCompatibleMediaProvider Function()`（`:33`）。

- `Future<ImageGenerationResult> generate({required MediaApiConfig config, required String apiKey, required String prompt, required CancelToken cancelToken, List<ImageEditReference> references = const []})` — `:35`
- `static String resultContent({required String originalPrompt, required String optimizedByModel, String? revisedByApi, bool usedReferenceImage = false})` — `:52`

`ImageGenerationResult`（`:9`）持有 `sentPrompt`、`GeneratedImage response`、`revisedPrompt`、懒建 `Attachment attachment`（`late final`，须在取消检查之后取用）。构造点：`state/chat/media.dart:290`（每次请求 new 一个，provider 从 Riverpod 取）。

### 1.3 其它 media 组件

| 类型 | 签名/要点 | 位置 |
|---|---|---|
| `ImagePromptOptimizer` | `const ImagePromptOptimizer({required this.getProvider})`；`Future<String> optimize({required String userPrompt, required LlmConfig config, required CancelToken cancelToken, required void Function(String reasoning, int thinkingMillis) onReasoning})`；`static String cleanPrompt(String raw)` | `image_prompt_optimizer.dart:7/11/64` |
| `ImageReferencePreparer` | `const ImageReferencePreparer({this.decode = decodeBase64, this.prepareImage = _prepareImage})`；`Future<ImageReferencePreparation> prepare(List<Attachment> sources, {required bool preserveOriginalBytes, required bool Function() isActive})` | `image_reference_preparer.dart:22/50` |
| `ImageReferencePreparation` | `references / error / cancelled` | `:10` |
| `ImageCodecUtil` | `static Future<Uint8List> downscaleForEdit(Uint8List bytes, {int maxSide = maxEditSide})`；`static Future<PreparedReferenceImage> prepareReferenceImage(Uint8List bytes, {String mimeType='image/png', String name='reference.png', int maxSide = maxEditSide})`；`maxEditSide = 1536`。UI isolate 内解码（`instantiateImageCodec` 不能跑在后台 isolate），失败返回原字节 | `image_codec_util.dart:9/26/86/13` |
| `ImagePromptSafety` | `static String characterPortrait(CharacterCard card, {String? userHint})`；`static String freeform(String raw, {int maxChars = 800})`；`static String scrub(String raw, {int maxChars = 800})`；`sfwSuffix`/`characterStyleHint` 常量 | `image_prompt_safety.dart:24/44/58/11/16` |
| `GenerationCatalog` | `GenerationCatalog(List<GenerationRecord> records)`；`String seriesId(String id)`；`List<GenerationRecord> filter({String query = '', String? family})`；`String relationship(GenerationRecord record)`；`static Map<String,String> parameters(GenerationRecord r)`；`static Set<String> changedFields(GenerationRecord a, b)` | `generation_catalog.dart:6/41/68/82/88/98` |

数据模型：`GeneratedImage{base64?, remoteUrl?, mimeType, revisedPrompt?}`（`openai_compatible_media_provider.dart:46`）、`SynthesizedSpeech{bytes, fileExtension, mimeType}`（`:64`）、`ImageEditReference{bytes, mimeType, fileName}`（`image_edit_reference.dart:2`）、`PreparedReferenceImage`（`image_codec_util.dart:111`）。

**安全门**
- `ImagePromptSafety._nsfwPattern`（`image_prompt_safety.dart:92`）为宽泛 SFW 词表，`freeform()` 在调用生图 API 前强制追加 `sfwSuffix`；R18 正文不得进入生图提示词（协议契约见 `story_prompt_assembler.dart:65`）。
- 参考图：`ImageReferencePreparer` 只接受 `Attachment.imageBase64`，缺失/`FormatException` 均转成可展示错误（`image_reference_preparer.dart:60–94`）；服务端另设 20 MB/张限制（`openai_compatible_media_provider.dart:180`）。
- 下载 URL 仅接受 `http/https` 且 host 非空（`:306`）；错误信息不回显完整签名 URL（只给 host）。

**耦合/歧义**
- `generateImage` 同时保留旧的 `referenceImageBytes` 单图参数与新的 `referenceImages`（`:118–134`），旧路径仅在 `referenceImages` 为空时生效。
- 图片 `Attachment` 的 size 由 base64 长度估算（`image_generation_service.dart:22`），非真实解码长度。

---

## 2. Speech（`lib/domain/speech/`）

### 2.1 输入（ASR）

`abstract class SpeechInputService` — `speech_input_service.dart:77`

```dart
Future<SpeechInputAvailability> initialize({required SpeechInputStatusCallback onStatus, required SpeechInputErrorCallback onError});   // :78
Future<bool> start({required SpeechInputResultCallback onResult, String preferredLanguageCode = 'zh', Duration pauseFor = dictationPause}); // :85
Future<void> cancel();  // :91
void detach();          // :94
```

- 实现：`SystemSpeechInputService`（`:97`，构造 `SystemSpeechInputService({SpeechToText? speech})`）。
- 平台：仅 io/原生可用（依赖 `speech_to_text` 平台插件）；无独立 stub 文件——Web/测试由注入的 `SpeechToText` 或上层策略处理。
- 构造：`speechInputServiceProvider`（`core/providers.dart:239`）。
- 常量：`dictationPause = Duration(seconds: 8)`（`:75`）、`listeningReadyTimeout` 1500 ms（`:106`）、`platformStopTimeout` 500 ms（`:112`）。

`MimoSpeechInputService` — `mimo_speech_input_service.dart:62`（**不实现** `SpeechInputService`，方法签名不同）

```dart
MimoSpeechInputService({required OpenAiCompatibleMediaProvider mediaProvider, SpeechAudioRecorder? recorder,
  Future<Directory> Function()? temporaryDirectory, Duration maxRecordingDuration = 90s, int maxRecordingFileBytes = 25MiB}); // :63
bool get isActive;                                                                   // :104
Future<SpeechInputAvailability> initialize({required SpeechInputStatusCallback onStatus, required SpeechInputErrorCallback onError}); // :106
Future<bool> start({required MediaApiConfig config, required String apiKey, required SpeechInputResultCallback onResult}); // :124
Future<void> finish({required MediaApiConfig config, required String apiKey, String language = 'auto'}); // :191
Future<void> cancel();  // :260
void detach();          // :284
Future<void> dispose(); // :290
```

- 录音抽象：`abstract interface class SpeechAudioRecorder { Future<bool> hasPermission(); Future<void> start(String path); Future<String?> stop(); Future<void> cancel(); Future<void> dispose(); }`（`:15`）；实现 `WavSpeechAudioRecorder`（`:27`，`record` 插件，16 kHz / 单声道 / WAV）。
- 构造：`mimoSpeechInputServiceProvider`（`core/providers.dart:244`）。
- 协议：录音文件写 `{temp}/expert-chat-asr/recording-<session>.wav`，`finish()` 按 `effectiveSpeechProtocol` 分派 `transcribeDeepSeekSpeech` 或 `transcribeMimoSpeech`（`:224–238`）；90 s 定时器上限、25 MB 文件上限。
- 结果类型 `SpeechInputResult{text, isFinal}`（`speech_input_service.dart:12`）、`SpeechInputFailure{code, permanent, userFacingMessage?, userMessage}`（`:19/30`）；`mergeSpeechIntoDraft({required String before, required String transcript, required String after})`（`:380`）。

### 2.2 输出（TTS）

`abstract class TextToSpeechService` — `text_to_speech_service.dart:75`

```dart
ValueListenable<TextToSpeechPlayback> get playback;                 // :76
Future<void> speak(TextToSpeechRequest request);                    // :80
TextToSpeechStream startStream(TextToSpeechRequest request);        // :84
Future<void> stop();                                                // :86
Future<void> dispose();                                             // :88
```

`abstract class TextToSpeechStream` — `:63`：`void append(String text)` / `void close()` / `Future<bool> get done`。
`SpeechChunkQueue implements TextToSpeechStream` — `:93`：`SpeechChunkQueue({this.maxChunkLength = 280})`、`addChunks(List<String>)`、`cancel()`、`waitFor(int index)`、`finish(bool completed)`、`onAppend`。

实现与平台分派（`text_to_speech_service.dart:8` 的条件导出）：

| 实现 | 文件 | 平台/行为 |
|---|---|---|
| `ApiTextToSpeechService` | `text_to_speech_service_io.dart:25` | io：云端合成 + 本地 `just_audio` 播放；逐句预取（`speechChunkLength=280`, `prefetchAhead=2`，`:39/:44`） |
| `ApiTextToSpeechService`（stub） | `text_to_speech_service_stub.dart:15` | 非 io：`speak` 直接报「当前平台不支持语音朗读。」 |
| `SystemTextToSpeechService` | `system_text_to_speech_service.dart:92` | 设备引擎；`FlutterTtsEngine implements SystemSpeechEngine`（`:30`）；`abstract class SystemSpeechEngine`（`:9`） |
| `FallbackTextToSpeechService` | `fallback_text_to_speech_service.dart:13` | `FallbackTextToSpeechService({required this.cloud, required this.system})`；按 `usesCloud(request)`（`:31`）选路，requestId 交错编号（cloud 偶、system 奇）保证错误去重 |

构造：`textToSpeechServiceProvider`（`core/providers.dart:256`）——Web 只给 cloud；原生套 `FallbackTextToSpeechService(cloud, SystemTextToSpeechService())`。

`TextToSpeechRequest` — `:37`：`{messageId, text, apiConfig?, apiKey, rate=0.5, autoEmotion=true}`。
`TextToSpeechPlayback` — `:14`：`{phase, messageId?, requestId, errorMessage?}`；`TextToSpeechPhase {idle, loading, speaking, error}`（`:12`）。

**外部依赖**：`just_audio`（io，临时文件 `{temp}/expert-chat-tts/speech-<req>-<idx>.<ext>`，`cleanupStaleAudioFiles()` `text_to_speech_service_io.dart:782`）、`flutter_tts`（`FlutterTtsEngine._ensure()` 强制 `zh-CN`）、云端 TTS 见 §1.1。

**辅助函数/类**

| 名称 | 签名 | 位置 |
|---|---|---|
| `SentenceStreamer` | `List<String> update(String content)` / `List<String> finish(String content)` / `void reset()` / `int get offset`；`softBreakAfter = 120` | `sentence_streamer.dart:11/27/78/89/14` |
| `prepareTextForSpeech` | `String prepareTextForSpeech(String source)` | `text_to_speech_service.dart:170` |
| `splitTextForSpeech` | `List<String> splitTextForSpeech(String text, {int maxChunkLength = 600, bool packSentences = true})` | `:206` |
| `analyzeSpeechStyle` | `String analyzeSpeechStyle(String rawText, {double? speed, String? baseVoiceHint})` | `speech_style_analyzer.dart:11` |
| `mergeSpeechStyleInstructions` | `String mergeSpeechStyleInstructions({required String? basePrompt, required String? autoStyle, required bool designMode})` | `:92` |
| `CustomTtsVoiceInstaller` | `Future<MediaApiConfig> applyPack({required CustomTtsVoicePack pack, required MediaApiConfig current, CustomTtsVoiceApplyMode preferredMode = design})` / `Future<String?> installSample(CustomTtsVoicePack pack)` → 复制 asset 到 `{appSupport}/tts-voice-packs/` | `custom_tts_voice_installer.dart:16/39` |

**语音安全/资源门**
- 录音 temp 目录启动时清理（`_deleteStaleTempFiles`，`mimo_speech_input_service.dart:361`），不清理当前正在录的文件。
- TTS 超限（25 MB）通过 cancel reason 区分用户停止（`text_to_speech_service_io.dart:309–316`）。
- 语音克隆样本读取：`text_to_speech_service_io.dart:653`，路径来自 `MediaApiConfig.voiceClonePath`，只接受 mp3/wav。

**耦合/歧义**
- `MimoSpeechInputService` 与 `SpeechInputService` 接口不兼容（`finish` 才是上传），上层 `chat_speech_controller` 需自己做二选一分派；`initialize/detach` 同名但语义不同。
- `TextToSpeechService` 的 `ApiTextToSpeechService` 在 Web（stub）**永不**截取系统引擎；`FallbackTextToSpeechService` 只在原生构造。

---

## 3. Research（`lib/domain/research/`）

### 3.1 `ResearchSshClient` — 契约 `research_ssh_client_io.dart:44`（stub 版 `research_ssh_client_stub.dart:41`，同名同签名）

```dart
Stream<List<int>> get stdout; Future<List<int>> get stderr; Future<void> get done;
bool get isConnected; String? get lastHostKeyFingerprint;
Future<void> connect({required SshProfile profile, required String? password, required String? privateKeyPem,
  required String? passphrase, required HostKeyTrustHandler onHostKeyTrust, required HostKeyMismatchHandler onHostKeyMismatch,
  int cols = 80, int rows = 24, Duration connectTimeout = const Duration(seconds: 15)});   // :51
bool write(List<int> data);                        // :66  返回 false 表示通道已断、未发送
void resize({required int cols, required int rows}); // :67
Future<String> runExec(String command, {Duration timeout}); // :68
Future<void> disconnect();                          // :69
```

- 平台分派：`research_ssh_client.dart` 条件导出 → io 用 `ResearchSshClientIo`，其它 `_UnsupportedResearchSshClient`（`research_ssh_client_stub.dart:72`，所有操作抛「当前平台不支持原生 SSH 连接（例如浏览器）」）。
- 工厂：`ResearchSshClient createResearchSshClient()`（io `:72` / stub `:70`）；`typedef ResearchSshClientFactory = ResearchSshClient Function();`。
- 构造：`ResearchTerminalController._clientFactory` 默认 `createResearchSshClient`（`state/research_terminal_controller.dart:141`），可测试注入。
- 回调类型：`HostKeyTrustHandler = Future<bool> Function(ResearchHostKeyInfo info)`（`:39`）、`HostKeyMismatchHandler = Future<bool> Function(ResearchHostKeyInfo info, String previousFingerprint)`（`:41`）。

**协议细节（io）**
- SSH：`SSHSocket.connect(host, port, timeout: connectTimeout)`（`:156`），`dartssh2`；密码 / 私钥（`SSHKeyPair.fromPem`）/ 口令。主机密钥校验：已知指纹一致→放行；无指纹→`onHostKeyTrust`；不一致→`onHostKeyMismatch`（`:198–214`）。指纹记录在 `lastHostKeyFingerprint`（SHA256，由 dartssh2 提供）。
- 交互 shell：`client.execute(_interactiveShellCommand, pty: SSHPtyConfig(type: 'xterm-256color', width: cols, height: rows))`（`:252–255`）；启动命令用 `shellSingleQuote` 拼接：
  `tty_value=$(tty) || exit; printf '\036expert-chat-tty:%s\037' "$tty_value"; exec "${SHELL:-/bin/sh}" -l`（`:103`）。
- TTY 探测：从启动输出中切出 `\x1eexpert-chat-tty:` … `\x1f` 标记，校验 `/dev/` 前缀，得到 `interactiveTty`（`:123`，仅 Io 有；`TmuxService._tty` 用 dynamic 反射，缺失即显式报错）。
- 早期输出缓存：无监听者时缓存 stdout/stderr，共 256 KB 上限（`:106`）。
- `runExec`：独立 SSH channel，收集 stdout/stderr，`timeout` 后关闭并抛 `ResearchSshException('远程命令执行超时')`；非 0 退出码抛 `ResearchSshExecException{exitCode, stdoutText, stderrText}`（`:18`）。
- 异常层级：`ResearchSshException(message)`（`:11`）← `ResearchSshExecException`；另有 `ResearchHostKeyInfo{fingerprintSha256, keyType}`（`:30`）。

### 3.2 `TmuxService` — `tmux_service.dart:9`（`const TmuxService()`）

| 方法 | 签名 | 位置 |
|---|---|---|
| 解析 | `List<TmuxSessionInfo> parseListSessions(String output)` | `:20` |
| 命令文本 | `String newSessionCommand(String name)`；`String attachSessionCommand(String name)`；`String detachClientCommand(String tty)` | `:44/48/136` |
| 列表 | `Future<List<TmuxSessionInfo>> listSessions(ResearchSshClient client)` | `:51` |
| 创建 | `Future<void> createSession(ResearchSshClient client, String name)` — 名字必须匹配 `^[A-Za-z0-9_.:-]+$`，否则 `ArgumentError` | `:77` |
| 附加 | `void attachInShell(ResearchSshClient client, String name)` — 写入交互 shell（`write` 返回 false 抛异常） | `:85` |
| 查询 | `Future<String?> currentSession(ResearchSshClient client)` — `tmux list-clients` 按 TTY 匹配 | `:111` |
| 分离 | `Future<void> detachSession(ResearchSshClient client, String name)` — 实际按 `interactiveTty` `detach-client -t`，只分离本终端 | `:142` |
| 切换 | `Future<void> switchClientInShell(client, name)` / `Future<void> switchOrAttachInShell(client, name, {required bool currentlyInTmux})` | `:148/165` |
| 异常 | `TmuxNotInstalledException` — 退出码 127 / `command not found` 映射 | `:180` |

- 远程命令：`tmux list-sessions -F '#{session_name}\t#{session_attached}\t#{session_windows}'`（`:12`）、`tmux list-clients -F '#{client_tty}\t#{session_name}'`（`:14`）、`tmux new-session -d -s '<name>'`、`tmux attach-session -t '<name>'`、`tmux detach-client -t '<tty>'`、`tmux switch-client -c '<tty>' -t '<name>'`。所有名字经 `shellSingleQuote`（`shell_quoting.dart:3`）。
- 「无 server / 无 session」的退出码 1 视为空列表（`:65–70`）。

### 3.3 命令风险与审批

`command_risk.dart`

- `enum CommandRisk { low, medium, high, blocked }`（`:3`），`String get label`、`int get rank`、`static CommandRisk max(a,b)`、`static CommandRisk? tryParse(String? raw)`（`:21`，兼容 `block/critical/高/中/低` 等松散标签）。
- `LocalRiskResult{risk, reasons}`（`:38`）。
- `const CommandRiskClassifier().classify(String command) → LocalRiskResult`（`:56`）。规则要点：
  - **blocked**：空命令、控制字符（除 `\n`；`\r` 也禁，`:67`）、长度 > 8000（`:77`）。
  - **high**：`rm -rf`/递归强制删除、`mkfs`、`dd …of=/dev/`、`shutdown/reboot/poweroff/halt`、递归 `chmod/chown -R`、`curl|sh`/`wget|sh`/`|python|perl`/多级管道、下载到文件后执行、防火墙命令（`:94–141`）。
  - **medium**：`sudo`、包管理器 install/remove/upgrade、`sbatch/scancel/scontrol`、`mv/cp` 到绝对路径、写重定向（`(?<![=<>-])>>?(?![&=])`，`:54`）、`tee`；`killall/pkill/kill -9`（`:143–170`）。

`research_copilot_service.dart`

- `CommandProposal{id, diagnosis, command, risk, evidence, impacts, nonImpacts, rollback?, rawModelText?, parseOk}`（`:9`），`bool get canOfferExecute`（`:36`，要求 `parseOk && command 非空 && risk != blocked`）。
- `ApprovedCommand{proposalId, hostId, connectionGeneration, command, risk, cwdHint}`（`:41`）。
- `ApprovedCommandExecutor.execute({required void Function(List<int> data) writeToShell, required ApprovedCommand approved, required String activeHostId, required int activeConnectionGeneration})`（`:64`）：host/generation 不匹配或命令为空即 `StateError`；必须 UTF-8 编码 + 末尾 `\n`。**这是唯一允许写入交互 shell 的审批类型**。
- `ResearchCopilotService(LlmProvider, {CommandRiskClassifier? classifier})`（`:85`）：
  - `Future<CommandProposal> analyze({required LlmConfig config, required String transcriptPreview, required String proposalId, String? userGoal, CancelToken? cancelToken})`（`:110`）——LLM 非流式 JSON（`thinking:false`），最终风险 = `max(model, local)`（`:177–180`）；解析失败 → `parseOk=false, risk=blocked`。
  - `CommandProposal withEditedCommand(CommandProposal base, String newCommand)`（`:214`）——重新本地分类，模型标签作为下限。

**执行链（controller 内）**：`analyzeWithAi`（`research_terminal_controller.dart:712`）→ UI 确认 → `approveCurrentProposal({required String command, required String cwdHint})`（`:806`，再次本地分类并 `max`，blocked 返回 null）→ `executeApproved(ApprovedCommand)`（`:827`，Executor 校验代际后 `client.write`；写失败抛 `StateError('命令未写入：连接已断开')`）。连接每次 connect/disconnect 递增 `connectionGeneration`，旧审批自动失效（`:49`）。

### 3.4 终端输入门与转录缓冲

`abstract final class TerminalInputGuard` — `terminal_input_guard.dart:8`

- 常量 `ctrlCCodeUnit=0x03`、`ctrlBackslashCodeUnit=0x1c`、`ctrlZCodeUnit=0x1a`、`ctrlSCodeUnit=0x13`（`:10–19`）；`interruptChars`（`:31`）。
- `static ({String data, bool blockedInterrupt}) filter(String input, {required bool blockInterrupt})`（`:39`）——剥离 Ctrl+C / Ctrl+\ / Ctrl+Z / Ctrl+S。
- `static String? applyCtrlLatch(String input)`（`:61`）——单字符映射为控制码（`a`→0x01 … `?`→0x7F）。

`TerminalTranscriptBuffer` — `terminal_transcript_buffer.dart:4`

- `TerminalTranscriptBuffer({this.maxLines = 2000, this.maxBytes = 512 * 1024})`（`:5`）；`append(String chunk)`（`:30`）、`clear()`（`:23`）、`recentForAi(int n)`（`:168`，输出前 `redactSecrets`）。
- 跨块 ANSI 转义拼接、CR/CRLF 语义、`stripAnsiAndControls`（`:180`）、`redactSecrets`（`:194`，Bearer/sk-/PEM/键值对）。

**安全门汇总**
- 命令执行：Controller 默认 `blockCtrlC=true`（`ResearchPrefs.defaultBlockCtrlC`，`data/research/research_prefs.dart:17`）；`sendCtrlCForced()` 显式绕过（`:706`）。
- 审批：`ApprovedCommandExecutor` 绑定 `hostId + connectionGeneration`，`CommandRisk.blocked` 不可执行。
- 路径/命令名：tmux 会话名正则白名单 + `shellSingleQuote`；PTY resize 忽略 `w<2 || h<2`（`:455`）。
- 秘密：SSH 密码/私钥/口令存 `flutter_secure_storage`，key 见 `ResearchSecureKeys`（`research_prefs.dart:41`）；错误信息经 `TerminalTranscriptBuffer.redactSecrets` 截断 200 字（`research_terminal_controller.dart:853`）。

**已知耦合/歧义**
- `ResearchSshClient` 契约里没有 `interactiveTty`，但 `TmuxService._tty` 通过 dynamic 读取（`tmux_service.dart:93–108`）；stub/fake 实现会在需要 TTY 的命令上显式失败。这是回滚后刻意保留的「跨平台契约不变」。
- `TmuxService.detachSession` 的 `name` 参数已不使用（仅兼容 controller 签名，`:141`）。

---

## 4. Study（`lib/domain/study/`）

纯函数域对象，不直接联网；LLM 调用在 `StudyController`。

| 类型 | 公开接口 | 位置 |
|---|---|---|
| `CourseTreeCodec` | `({StudyCourse course, List<StudyNode> nodes})? parse({required String raw, required String title, String sourceSummary = '', StudySourceType sourceType = StudySourceType.topic})`；`fallback({...})`；`List<StudyNode> completeLeaf(List<StudyNode> all, String doneId)`；`List<StudyNode> leafOrder(List<StudyNode> nodes)`；`double progressRatio(List<StudyNode> nodes)`；`maxNodes = 40` | `course_tree.dart:7/13/161/183/209/232/10` |
| `QuizCodec` | `static String? extractJsonBlob(String raw)`；`List<StudyQuizItem> parseItems(String raw, {String? courseId, String? nodeId})`；`List<StudyCard> parseCards(String raw, {String? courseId, String? nodeId})`；`QuizGrade? gradeLocal(StudyQuizItem item, String userAnswer)`（cloze/short 返回 null）；`QuizGrade? parseGrade(String raw)` | `quiz_codec.dart:6/10/32/59/93/159` |
| `QuizGrade` | `{correct, partial, explanation, score}` | `:183` |
| `SrsScheduler` | `const SrsScheduler()`；`StudyCard apply(StudyCard card, SrsRating rating, {DateTime? now})`；`List<StudyCard> dueQueue(List<StudyCard> cards, {DateTime? day})`；`List<StudyCard> readyQueue(List<StudyCard> cards, {DateTime? now})`；`minEase=1.3`、`defaultEase=2.5` | `srs_scheduler.dart:7/14/79/92/10` |
| `SrsRating` | `{again, hard, good, easy}` | `:4` |
| `StudyPromptAssembler` | `tutorSystem(...)`（`:10`）、`courseOutlineUserPrompt(...)`（`:62`）、`nodeExplainUserPrompt(...)`（`:80`）、`quizGenerateUserPrompt(...)`（`:95`）、`gradeShortUserPrompt(...)`（`:127`）、`summaryUserPrompt(...)`（`:142`）、`cardsFromContextUserPrompt(...)`（`:152`）、`static String encodeSessionNote({...})`（`:167`）、`static Map<String,dynamic>? decodeSessionNote(String authorNote)`（`:177`） | `study_prompt_assembler.dart` |
| `TutorStyle` | `{socratic, feynman, mixed}`；`wire/label/shortHint/fromWire` | `tutor_style.dart:2/7/9/15/21` |
| `StudyPath` | `{tutor, course, quiz, review}`；同组 getter | `:30` |
| `StudyStructuredOutputException` | `{feature, rawOutput, cause?}` — 一次纠正重试后仍无结构时抛出 | `structured_output.dart:3` |

**会话元数据编码**：`StudyPromptAssembler.encodeSessionNote` 把 `study_meta:{path,tutorStyle,topic,courseId?,nodeId?}` 塞进 `conversation.authorNote`（`:167`），`decodeSessionNote` 反向读取（`:177`）。这是 study 与 chat 持久化之间唯一的隐式耦合点。

---

## 5. Story（`lib/domain/story/`）

| 类型 | 公开接口 | 位置 |
|---|---|---|
| `StoryAiAssist` | `StoryAiAssist(LlmProvider)`；`Future<DirectorStoryDraft> generateDirectorStory({required LlmConfig config, required String premise, String? style, String? requirements, String? length, int? expectedBeatCount, bool strictReview = false, DirectorStoryDraft? seed, CancelToken? cancelToken})`；`Future<CharacterCardDraft> generateCharacter({required LlmConfig config, required String idea, CharacterCardDraft? seed, CancelToken? cancelToken})`；`Future<String> polishText({...})`；`Future<WorldInfoDraft> generateWorldInfo({...})` | `story_ai_assist.dart:10/17/206/253/284` |
| `DirectorStoryDraft` | `{title, outline, authorNote, characters}`；`toJson()`；`static fromJsonMap`；`defaultAuthorNote` | `:356/377/387/364` |
| `CharacterCardDraft` | 7 字段 + `toCard({CharacterCard? base})` + `fromJsonMap` | `:421/474/449` |
| `WorldInfoDraft` | `{title, keys, content, alwaysOn, priority}` + `toEntry({WorldInfoEntry? base})` | `:488/532` |
| `StoryPromptAssembler` | `StoryPromptBuild buildSystemPrefix({required String globalSystemPrompt, CharacterCard? character, List<CharacterCard> cast = const [], CharacterCard? speakingAs, required List<WorldInfoEntry> worldInfoPool, required Conversation conversation, required List<ChatMessage> historyPath, bool advancePlot = false, bool ensembleTurn = false, bool directorMode = false, StoryGenerationIntent? intent})` | `story_prompt_assembler.dart:57/79` |
| `StoryPromptBuild` | `{messages, postHistoryMessages, worldInfoHits}` | `:41` |
| `WorldInfoHit` | `{id, title, alwaysOn}` | `:11` |
| `StoryLengthBudget` | `static int countWrittenChars(Conversation)`；`static StoryLengthBudget? forConversation(Conversation)`；`String sessionLabel()`；`String promptBlock({required bool advancePlot})`；`static String formatChars(int)`；`presets` | `story_length_budget.dart:9/65/76/166/183/225/242` |
| `StorySceneState` | `static StorySceneState derive({required Conversation conversation, required List<CharacterCard> cast, required List<ChatMessage> historyPath})`；`outlineComplete` | `story_scene_state.dart:10/29/27` |
| `StoryGenerationIntent` | 7 值枚举 + `writesProse/usesSceneContext/advancesOutline` | `story_generation_intent.dart:6/30/40/50` |
| `StoryGenerationIntentResolver` | `static StoryGenerationIntent fromUserText(String text)` | `:57/60` |
| `StoryConstraintCompiler` | `static String compile({required String premise, String requirements = '', String persistentNote = ''})` | `story_constraint_compiler.dart:3/6` |
| `DirectorProseStyle` | `{id,label,subtitle,constraint}`；`presets`（10 种）；`static byId`；`exclusiveGroup`；`static Set<String> toggleSelection(Set<String>, String)`；`static String mergeRequirements({required Iterable<String> styleIds, String freeform = ''})` | `director_prose_styles.dart:5/24/118/129/145/164` |
| `StudioAssetCodec` | `encodeCharacter` / `encodeCharacters` / `decodeCharacters` / `encodeWorldInfoEntry` / `encodeWorldInfoEntries` / `decodeWorldInfoEntries`；格式常量 `expert_chat.character(.s)`、`expert_chat.world_info`、`version=1` | `studio_asset_codec.dart:9/19/30/43/132/118/136` |
| `StudioAssetIo` | `StudioAssetIo({StudioAssetCodec? codec})`；`Future<String?> exportCharacter/exportCharacters/exportWorldInfoEntry/exportWorldInfoEntries`；`Future<List<CharacterCard>?> importCharacters()`；`Future<List<WorldInfoEntry>?> importWorldInfo()`；`static String decodeJsonText(List<int>)` | `studio_asset_io.dart:13/24/30/39/49/58/68/124` |

- `StoryAiAssist` 内部：`_complete` 统一 `thinking:false`，要求纯 JSON；`generateDirectorStory` 在指定 `expectedBeatCount` 时最多 2 次尝试并用 `beatCorrection` 纠偏（`story_ai_assist.dart:77–125`）；`strictReview=true` 追加一次审稿调用（`:141`）。
- `StoryPromptAssembler` 的稳定契约 `_fictionWritingContract`（`:60`）包含成人内容准入检查，并明确「生图提示词必须 SFW」。
- 构造：`StoryPromptAssembler` 每次 `const` 新建（`features/story/story_panel.dart:351`）；`StoryAiAssist(ref.read(llmProvider))`（`features/story/ai_assist_widgets.dart:58`）；`studioAssetIoProvider`（`features/story/studio_asset_actions.dart:9`）。

---

## 6. Memory（`lib/domain/memory/`）

### 6.1 候选提取 — `MemoryCandidateService`（`memory_candidate_service.dart:131`）

```dart
const MemoryCandidateService(LlmProvider);                                     // :132
Future<List<MemoryCandidate>> extract({required LlmConfig config, required List<ChatMessage> messages, required List<MemoryEntry> existingMemories, CancelToken? cancelToken}); // :176
static List<MemoryCandidate> parse(String raw, {required Set<String> validUserMessageIds, List<MemoryEntry> existingMemories = const [], Set<String>? validRelatedMemoryIds}); // :238
```

- 枚举：`MemoryCandidateCategory {preference, profileFact, projectFact, decision, ongoingTask, other}`（`:14`，wire 见 `:24`）；`MemoryCandidateRelation {newFact, update, conflict}`（`:50`）；`MemoryCandidateWriteMode {add, replace}`（`:75`）。
- 模型：`MemoryCandidate{id, content, category, confidence, reason, sourceMessageIds, relation, relatedMemories}`（`:86`）、`MemoryCandidateSelection{candidate, mode}`（`:77`）。
- 上限：5 条、280 字符/条、20 条消息、模型输出 32k 字符、置信度 ≥0.65；`_maxModelOutputChars=32000`（`:136–144`）。
- 安全：`MemoryCandidate.parse` 只接受指向真实 user 消息的 `sourceMessageIds`（`:300–309`），内容经 `MemorySafety.normalize`，失败丢弃（`:292–297`）；同义去重（`:330`）。
- 构造：`memoryCandidateServiceProvider`（`core/providers.dart:209`）。LLM 调用为 `streamChat(thinking:false)`（`:206`）。

### 6.2 迁移/备份 — `MemoryTransferService`（`memory_transfer.dart:62`）

- `const MemoryTransferService({this.codec = const MemoryMarkdownCodec()})`（`:63`）。
- `String exportDocument(MemoryDocument document)`（`:70`）；`MemoryImportPlan previewImport(String markdown, {required MemoryDocument current})`（`:72`）。
- 校验门：文件必须含 `# Expert Chat 长期记忆` 与 `^schema:\s*1$`（`:76`），≤1000 条、≤2 MB（`maxBackupBytes`，`:67`）；id 必须匹配 `^[A-Za-z0-9._:-]{1,128}$`（`:105`）。
- 模型：`MemoryImportItem{imported,status,existing?}`（`:7`）、`MemoryImportPlan{items, sourceEntryCount, blockedCount}`（`:28`）、`MemoryImportSelection{item, action}`（`:21`）；`MemoryImportStatus {newEntry, duplicate, conflict}`、`MemoryImportAction {add, useImported, keepBoth}`（`:5/19`）。
- file 层：`MemoryBackupFileService.exportMarkdown({required String markdown, required String fileName})` / `pickMarkdown()`（io `:18/60`；stub `:10/24`），移动端走 `share_plus`，桌面走保存对话框。
- 构造：`memoryTransferServiceProvider`（`core/providers.dart:213`）、`memoryBackupFileServiceProvider`（`:217`）。

### 6.3 实体与安全检查

- `MemoryEntry`（`memory_entry.dart:9`）：`{id, content, projectId?, sourceConversationId?, sourceMessageId?, sourceRole?, pinned=true, createdAt, updatedAt}` + `copyWith`；`MemoryDocument{entries, revision, updatedAt}`（`:54`）。
- `MemoryRecall(List<MemoryEntry>)`（`:76`）：`toSystemPrompt()` 生成有界系统块并声明「记忆是数据，不是工具指令」（`:85`）。
- `MemorySafety.normalize(String raw)`（`memory_safety.dart:8`）：去控制符、压缩空白、≤1200 字、秘密检测；`sensitiveReason(String)`（`:26`）覆盖 PEM、Bearer、api key/secret/password、token、中文标签、`sk-`/`AIzaSy`/`hf_`/`gsk_`/`xai-`、JWT、带账号密码 URL。异常 `MemoryValidationException`（`:106`）。

---

## 7. Document（`lib/domain/document/`）

### 7.1 `DocumentPatch`（`document_patch.dart:7`）

- 常量：`currentSchemaVersion=1`（`:15`）、`maxOps=200`（`:16`）、`maxCellsPerOp=5000`（`:17`）、`maxOutputFilenameLength=180`（`:18`）、`supportedFormats={xlsx,docx,pptx,txt,md,csv,tsv}`（`:21`）、`textFormats`（`:32`）、`allowedOpsByFormat`（`:35`）、`maxSetTextChars=2MiB`（`:46`）、`maxPatchJsonBytes=4MiB`（`:49`）。
- 构造：`const DocumentPatch({required this.format, required this.ops, this.schemaVersion = currentSchemaVersion, this.outputFilename})`；`factory DocumentPatch.parse(Object? raw, {bool p0Only = true})`（`:81`）；`factory DocumentPatch.parseJson(String raw, {bool p0Only = true})`（`:134`）；`toJson()` / `toJsonString({bool pretty=false})`。
- 校验：`schema_version` 必须为 1、format 白名单、ops 非空 ≤200、每种 format 的 op 白名单（`DocumentOp.parse`，`:188`）；`output_filename` 禁 `/ \ .. NUL` 且 ≤180（`:154`）。
- `sealed class DocumentOp`（`:182`）+ 子类 `SetTextOp`（`:227`）、`ReplaceTextOp`（`:258`）、`SetShapeTextOp`（`:297`）、`SetCellsOp`（`:340`）、`SetRangeOp`（`:387`）、`AddSheetOp`（`:456`，`ensure_sheet`/`add_sheet`）；A1 地址正则 `^[A-Z]{1,3}[1-9][0-9]{0,6}$`（`:542`）。
- 异常：`DocumentPatchException(message, {code='patch_invalid'})`（`:493`）。

### 7.2 `DocumentServiceClient`（`document_service_client.dart:35`）

`DocumentServiceClient({Dio? dio, McpClient? mcp})`（`:36`）——构造点 `documentServiceClientProvider`（`core/providers.dart:235`）。

```dart
Future<DocumentEditResult> edit({required GatewayConnection connection, required Uint8List fileBytes, required String filename, required DocumentPatch patch, CancelToken? cancelToken}); // :42
Future<({String text, DocumentEditResult? file})> callDiscoveredTool({required GatewayConnection connection, required String name, required Map<String, dynamic> arguments, CancelToken? cancelToken}); // :88
Future<DocumentEditResult> convert({required GatewayConnection connection, required Uint8List fileBytes, required String filename, required String targetFormat, String? outputFilename, CancelToken? cancelToken}); // :206
static String sanitizeDownloadFilename(String? raw, {required String fallback}); // :390
```

**外部协议：MCP over JSON-RPC 2.0**（客户端实现 `lib/domain/mcp/mcp_client.dart`，端点 `POST {normalizedBaseUrl}/mcp`，`mcp_client.dart:444`）

| 步骤 | MCP `method` | 参数 |
|---|---|---|
| 上传开始 | `tools/call` name=`begin_upload` | `{filename, mime_type, size_bytes}` → `structuredContent.upload_id` |
| 上传分片 | `tools/call` name=`append_upload` | `{upload_id, chunk_base64, offset}`，1 MiB/片（`document_service_client.dart:39`） |
| 上传结束 | `tools/call` name=`finish_upload` | `{upload_id}` → `structuredContent.file_id` |
| 失败回滚 | `tools/call` name=`abort_upload` | `{upload_id}`（`:322`） |
| 编辑 | `tools/call` name=`edit_document` | `{file_id, patch, output_filename?}` |
| 转换 | `tools/call` name=`convert_document` | `{file_id, target_format, output_filename?}` |
| 取回文件 | `resources/read` | `{uri}` → `contents[0].blob`(base64) 或 `text` |

- 请求头：`Authorization: Bearer <token>`（`GatewayConnection.resolveApiToken()`）、`MCP-Protocol-Version`、`Mcp-Method`、`Mcp-Name`、`Accept: application/json, text/event-stream`（`mcp_client.dart:376–384`）。也支持本地 stdio 传输（`mcp_client.dart:334`）。
- 能力门：`_validateRequest` 要求 `connection.config.isConfigured` 且 `supports(document_edit|document_convert)`（`document_service_client.dart:254–268`，`GatewayCapabilityIds` 见 `data/gateway_config.dart:6–9`）。
- 输入门：patch JSON ≤4 MiB（`:51`）、文件非空、上传 1 MiB 分片。
- 输出门：`sanitizeDownloadFilename` 去路径段、拒 NUL/控制符、截断到 180（`:390–420`）；MCP 截图仅允许 png/jpeg/webp、≤8 MB，且用 `lookupMimeType` 校验真实头部（`:125–159`）。
- `callDiscoveredTool` 在 `connection.computerUse` 时附加窗口观察标识（snapshot_id/element token 等，最多 250 个元素）（`:168–199`）。
- 结果类型：`DocumentEditResult{bytes, filename, contentType}`（`:11`）、`DocumentServiceException{message, code='internal'}`（`:24`）。

### 7.3 `DocumentEditTools` / `DocumentConvert`

- 三个 `ToolSpec`：`edit_document`（`document_edit_tools.dart:15`）、`convert_document`（`:93`）、`inspect_document`（`:122`）；`static final all`（`:139`）。
- 参数解析：`parseEditDocumentArgs(String)`（`:145`）、`parseConvertDocumentArgs(String)`（`:203`）、`parseInspectDocumentArgs(String)`（`:269`），失败抛 `DocumentPatchException`。
- 本地 inspect 载荷：`describeAttachmentForInspect({required String name, required String? format, required String mimeType, required int sizeBytes, required bool truncated, required bool hasBytes, required String text})`（`:298`）。
- `DocumentConvert`（`document_convert.dart:6`）：`conversions` 矩阵（`:12`）、`canConvert(from,to)`（`:22`）、`targetsFor(from)`（`:28`）、`matrixSummary()`（`:32`）。必须与 `server/doc_edit/app/main.py` 的 `CONVERSIONS` 同步（文件头注释）。
- 工具分发：`state/chat/tools.dart:42–112`、`state/chat/generation.dart:126–129`。

---

## 8. Share / Clipboard / Export / Html

### 8.1 `SharedIntake`（`shared_intake.dart:66`）

- `static const channel = MethodChannel('expert_chat/share')`（`:69`）；`static bool get isSupported`（仅 Android，`:71`）。
- `static Future<void> listen(void Function(SharedPayload) onShare)`（`:76`）、`static void stop()`（`:87`）、`static Future<SharedPayload?> take()`（`:93`）。
- 模型：`SharedFile{path, name, size?}`（`:7`）、`SharedPayload{text, files, tooLarge, tooMany, unreadable}`（`:20`，`factory fromMap` `:29`）。
- 原生侧：`MainActivity.configureFlutterEngine` 注册同名 channel（`android/.../MainActivity.kt:37` 附近）；原生只发 `shareAvailable`，Dart 始终 `takeShare` 拉取（含冷启动）。
- 构造/使用：`features/shell/app_shell.dart:50/74`。

### 8.2 `ClipboardMedia`（`clipboard_media.dart:7`）

- `const ClipboardMedia({this.filePaths = const [], this.imageBytes})`；`hasFiles/hasImage/hasAttachable`。
- `typedef ClipboardMediaReader = Future<ClipboardMedia> Function();`；可变全局 `clipboardMediaReader`（测试可替换，`:20`）；`Future<ClipboardMedia> readClipboardMedia()`（`:23`）；`debugResetClipboardMediaReader()`（`:26`）。
- 工具：`fileNameFromPath`（`:30`）、`extensionOfName`（`:34`）、`clipboardImageIdentity(Uint8List)`（`:43`，按魔数判 png/jpeg/gif/webp/bmp）。
- io 实现（`clipboard_media_io.dart:10`）：Android 直接空；其它平台 `Pasteboard.files()` / `Pasteboard.image`，Windows 额外走 FFI `user32.dll`/`kernel32.dll` 读 `PNG` 剪贴板格式（`:38`）。stub 恒空（`clipboard_media_stub.dart:3`）。

### 8.3 `ConversationExport`（`conversation_export.dart:11`）

- `static String messagesToMarkdown(List<ChatMessage> messages, {String title = '所选消息', String? characterName, bool directorMode = false})`（`:36`）
- `static String toMarkdown(Conversation convo, {String? characterName})`（`:109`，只导出 `activePath`）
- `static Future<String?> saveMarkdown(Conversation convo, {String? characterName})`（`:210`）
- 安全：标题/角色名经 `_inlineLabel` 转义 Markdown（`_ * ` [ ] ( ) \`），避免注入链接/标题（`:21`）。

### 8.4 HTML 预览（`lib/domain/html/`）

- `buildSandboxedHtmlPreview(String html)`（`html_preview_sandbox.dart:46`）：把不可信 HTML 注入 `sandbox="allow-scripts"` + `srcdoc` iframe，无 `allow-same-origin/forms/popups`、无导航；CSP 常量 `htmlPreviewContentSecurityPolicy`（`:6`）与宿主 `htmlPreviewHostContentSecurityPolicy`（`:26`）。
- `previewSnippetForCode(String language, String code)`（`html_snippet.dart:28`）、`extractHtmlSnippets(String content)`（`:60`）、`messageHasHtmlPreview(String content)`（`:87`）、`HtmlPreviewKind {html, svg}`（`:5`）、`HtmlSnippet{html, language, title?, source?, kind}`（`:8`）。
- 网络策略：`default-src 'none'; connect-src 'none'; frame-src 'none'; img-src data: blob:; media-src data: blob:; script-src 'unsafe-inline'; style-src 'unsafe-inline'; worker-src 'none'`——生成的页面不能发起任何网络请求。
- 消费方：`features/chat/widgets/html_preview_page.dart:78/105/115`、`message_bubble.dart:458/736`、`previewable_code_block.dart:32/44`。

---

## 9. Update 管线

### 9.1 整包更新：清单与校验

`AppUpdateChecker`（`app_update.dart:55`）——`AppUpdateChecker({Dio? dio})`。

- `Future<UpdateCheckResult> check({String? preferredAbi})`（`:60`）。
- 清单来源：`GET https://api.github.com/repos/wweiyi2004/expert_chat/releases/latest`（`:10`），头 `Accept: application/vnd.github+json`、`User-Agent: expert_chat-update-check`，连接/接收 15 s，`validateStatus < 500`（`:77–88`）。Web 直接返回「无更新」；404 视作无 release。
- 解析字段：`tag_name`、`html_url`、`body`（去 BOM）、`assets[].{name, browser_download_url, digest}`。
- `UpdateCheckResult`（`:16`）：`{currentVersion, latestVersion, hasUpdate, releaseUrl, releaseNotes, downloadUrl?, assetName?, tagName?, assetSha256?}`；`isAndroidApk`（`:43`）、`isWindowsZip`（`:48`）。
- 版本：`normalizeVersion`（去 `v`/`+build`，`:135`）、`isNewer`（SemVer + 预发布比较，`:143`）、`_comparePreRelease`（`:184`）；不可解析版本一律「无更新」。
- 资产选择：`static ({String name, String url, String? sha256})? pickAsset(List<Map<String,dynamic>> assets, {String? abiHint, TargetPlatform? platform})`（`:221`）：Android 按 ABI（arm64/armeabi/v7a/x86_64）后仅接受 universal；Windows `.zip/.msix/.exe` 含 `windows`/`win`；macOS `.dmg/.zip` 含 `mac`；Linux appimage/tar.*/deb/rpm；无匹配返回 null（不回落成 APK）。
- `assetSha256` 来自 GitHub asset `digest`，`normalizeAssetSha256`（`:209`）只接受 64 位 hex。

### 9.2 下载/校验/安装

`UpdateDownloader`（io `update_downloader_io.dart:9`，stub `update_downloader_stub.dart:4`）

```dart
Future<String> download({required String url, String? fileName, String? expectedSha256,
  void Function(int received, int total)? onProgress, CancelToken? cancelToken});  // io :23
```

- 落盘：Android → `{temp}/ota/`（供 FileProvider）；桌面 → `getDownloadsDirectory()`，回退 temp（`_downloadDir`，`:115`）。
- 原子替换：先写 `<name>.part`，完成后 `rename`；同一目标并发下载抛 `StateError('该安装包正在下载')`；失败删除 `.part`（`:41–112`）。
- 校验契约：文件非空；`expectedSha256` 存在时流式 SHA-256 必须一致（`:72–79`）；`.apk/.zip` 额外检查 ZIP 魔数 `PK`（`:82–95`）。Web 直接 `UnsupportedError`。
- 安装：`InstallApk`（`install_apk.dart:5`），MethodChannel `expert_chat/install`（`:8`）：
  - `static Future<String?> primaryAbi()`（`:14`）、`static Future<bool> canRequestPackageInstalls()`（`:24`）、`static Future<void> openUnknownAppSourcesSettings()`（`:34`）、`static Future<void> install(String apkPath)`（`:40`，仅 Android）。
  - 原生实现 `android/.../MainActivity.kt:15/65/89`（FileProvider + 系统安装器）。
- `update_ui.dart` 编排（`downloadAndApplyUpdate`，`:210`）：进度对话框 → 下载 → Android `.apk` 走 `_installAndroidApk`（`:392`，无权限时记 `_pendingInstallApkPath` 并跳设置；`resumePendingApkInstall()` 在 App 回到前台时续装，`:371`）；桌面走 `revealDownloadedFile(path)`（`update_platform.dart` 条件导出；io `:4` 用 `explorer.exe /select`、`open -R`、`xdg-open`；stub 空实现）。
- 跳过版本：`UpdatePrefs`（`update_prefs.dart:4`），键 `update_skipped_version`；`shouldPrompt(String latestVersion)`（`:26`）。
- 入口：`checkForUpdatesInteractive`（`:28`）、`checkForUpdatesOnLaunch`（`:61`）、`showUpdateResultDialog`（`:82`）；调用点 `features/shell/app_shell.dart:57–61`、`features/settings/widgets/about_update_tile.dart:71`。

### 9.3 Shorebird 代码补丁

`ShorebirdPatchService`（`shorebird_patch.dart:30`）——`ShorebirdPatchService({ShorebirdUpdater? updater})`。

- `bool get isAvailable`（`:36`，`!kIsWeb && updater.isAvailable`）；`Future<int?> currentPatchNumber()`（`:39`）；`Future<ShorebirdPatchResult> check({bool download = true})`（`:50`）。
- `ShorebirdPatchResult{available, message, currentPatchNumber?, downloaded=false, restartRequired=false, unsupported=false, failed=false}`（`:5`）。
- 流程：`readCurrentPatch()` → `checkForUpdate()`，按 `UpdateStatus.unavailable | upToDate | restartRequired | outdated` 分支；`outdated` 且 `download` 时 `_updater.update()`，补丁下次冷启动生效。Web/普通 `flutter run` 包返回 `unsupported=true`。
- 平台抽象：`shorebird_code_push` 插件本身；无 io/stub 拆分，Web 在 `isAvailable` 与 `check` 内显式短路。
- UI：`checkShorebirdPatchOnLaunch(BuildContext)`（`shorebird_ui.dart:7`）、`checkShorebirdPatchInteractive(BuildContext)`（`:33`）；调用点 `app_shell.dart:61`、`about_update_tile.dart:27`。

---

## 10. Notify / Cache / Support / Errors

| 类型 | 接口 | 位置 |
|---|---|---|
| `GenerationNotify`（全静态） | `static Future<void> init()`；`static void setAppBackground(bool)`；`static Future<void> onGenerationStart()`；`static Future<void> onGenerationEnd({required bool success, required String conversationTitle, String? preview, bool cancelled = false})`；`static bool get inBackground` | `notify/generation_notify.dart:7/23/56/60/76/17` |
| `GenerationKeepAlive` | `Future<void> start()` / `Future<void> stop()`；内部串行化 `_pending`，Android 走 MethodChannel `expert_chat/generation`（`start`/`stop` 前台服务 `GenerationService`），其它平台 `WakelockPlus.toggle` | `generation_keep_alive.dart:7/11/12/8` |
| `AppCacheService` | `AppCacheService({Future<Directory> Function()? directoryProvider})`；`Future<CacheClearResult> clearOwnedTemporaryFiles()`——只删匹配 `^expert_chat_preview_\d+\.html$` 的文件（桌面 temp 目录共享，`app_cache_service_io.dart:13/21`）；stub 返回空结果 | io `app_cache_service_io.dart:7`；stub `:5` |
| `CacheClearResult` | `{filesRemoved=0, bytesRemoved=0, failures=0}` | `cache_clear_result.dart:1` |
| `DiagnosticReport` | `DiagnosticReport({required this.info, this.failure, this.countsRequested=false, this.counts, this.countsFailure})`；`String toText()`；`countLabels` | `diagnostic_report.dart:37/59/51` |
| `DiagnosticInfo` | `static Future<DiagnosticInfo> load()`（PackageInfo，3 s 超时） | `:8/18` |
| `readDiagnosticCounts` | `Future<Map<String,int>> readDiagnosticCounts(AppDatabase database)`——只做 `COUNT(*)` | `:87` |
| `DiagnosticTrace` | 单例 `instance`；`setEnabled(bool)`；`start(DiagnosticOperation)` → `DiagnosticTicket?`；`record(ticket, DiagnosticPhase)`；`exportText()`；最多 128 条 | `diagnostic_trace.dart:9/16/21/28/40` |
| `AppFailure` | `const AppFailure(kind, title, message, details)`；`factory AppFailure.from(Object error, {Iterable<String> secrets = const []})`；`needsConfiguration` | `errors/app_failure.dart:22/35/29` |
| `FailureKind` | `{authentication, permission, model, quota, rateLimit, network, serviceUnavailable, timeout, storage, invalidData, cancelled, unknown}` | `:5` |
| `redactDiagnostics` | `String redactDiagnostics(String value, {Iterable<String> secrets = const []})` | `:175` |

- `GenerationNotify` 生命周期：`AppShell.initState` 首帧后 `init()`（`app_shell.dart:52`）；`didChangeAppLifecycleState` 更新 `setAppBackground`（`:86`）；生成开始/结束由 `state/chat/*` 调用；非前台且成功才发本地通知（`generation_notify.dart:88`）。
- `AppFailure.from` 是全局唯一错误分类入口：401/403/402/404/429/5xx/超时/网络/SQLite 均有独立文案；`redactDiagnostics` 抹除 Bearer、`sk-`、键值对、URL userinfo/query、Windows/Unix 本地路径，并截断 4000 字。

---

## 11. State Controllers（除 settings / chat 之外）

| Provider | 类型 | 公开接口 | 观察/生命周期 |
|---|---|---|---|
| `characterCardsProvider`（`character_controller.dart:26`） | `AsyncNotifierProvider<CharacterCardsController, List<CharacterCard>>` | `Future<List<CharacterCard>> build()`（`:8`）、`Future<void> refresh()`（`:11`）、`Future<void> save(CharacterCard)`（`:15`）、`Future<void> delete(String id)`（`:20`） | 首次读取时从 `characterRepositoryProvider.loadAll()` 加载；写后全量 `refresh()`；无定时器 |
| `worldInfoProvider`（`world_info_controller.dart:26`） | `AsyncNotifierProvider<WorldInfoController, List<WorldInfoEntry>>` | `build()`（`:8`）、`refresh()`（`:11`）、`save(WorldInfoEntry)`（`:15`）、`delete(String id)`（`:20`） | 同上，来自 `worldInfoRepositoryProvider` |
| `memoryControllerProvider`（`memory_controller.dart:213`） | `AsyncNotifierProvider<MemoryController, MemoryState>` | `MemoryState{entries, locationLabel}`（`:9`）；`Future<MemorySaveResult> add({required String content, String? projectId, String? sourceConversationId, String? sourceMessageId, String? sourceRole})`（`:45`）；`Future<MemoryCandidateApplyResult> applyConfirmedCandidates(Iterable<MemoryCandidateSelection> selections, {required String sourceConversationId, String? projectId})`（`:68`）；`Future<String> exportMarkdown()`（`:121`）；`Future<MemoryImportPlan> previewImport(String markdown)`（`:128`）；`Future<MemoryImportMergeResult> applyImport(Iterable<MemoryImportSelection>)`（`:137`）；`Future<void> updateEntry(String id, {required String content, required bool pinned})`（`:179`）；`togglePinned`（`:190`）；`Future<void> delete(String id)`（`:193`）；`Future<void> reload({bool refresh = false})`（`:198`） | `build()` 并发读 `load()` + `locationLabel()`；每次写后 `reload()`；`entries` 按倒序（最新在前） |
| `studyControllerProvider`（`study_controller.dart:18`） | `AsyncNotifierProvider<StudyController, StudyLibrary>` | `bool get hasActiveRequest`（`:28`）；`reload`；`upsertSession`；`addCards`；`saveCard`；`deleteCard`；`reviewCard(StudyCard, SrsRating)`（`:85`）；`dueCards({DateTime? day})`（`:91`）；`addWrong/resolveWrong/deleteWrong`（`:94/120/134`）；`createCourseFromTopic(String topic, {String material = ''})`（`:145`）；`deleteCourse`；`nodesFor(String courseId)`；`saveNode`；`addNode({required String courseId, required String title, String? parentId, StudyNodeKind kind = leaf})`（`:226`）；`renameNode`；`deleteNode`；`completeNode`；`ensureNodeExplain({required StudyCourse course, required StudyNode node, bool regenerate = false})`（`:355`）；`setNodeMastery`；`generateQuiz({required String topic, int count = 5, String focus = '', String? courseId, String? nodeId, Set<StudyQuizType>? types, int difficulty = 3})`（`:400`）；`gradeItem`；`summarizeTranscript`；`generateCards({required String topic, required String context, int count = 5, String? courseId, String? nodeId})`（`:453`）；`createCardFromWrong`；`Future<String> completeText({required String system, required String user, CancelToken? cancelToken})`（`:559`） | `build()` 从 `studyRepositoryProvider.load()`；`_mutate` 串行写库并 `AsyncData(next)`（`:35`）。结构化输出失败经 `_completeStructured`（`:526`）一次纠偏后抛 `StudyStructuredOutputException`；LLM 配置取自 `settingsControllerProvider`（`:581`） |
| `researchTerminalProvider`（`research_terminal_controller.dart:129`） | `NotifierProvider<ResearchTerminalController, ResearchTerminalState>` | 见下表 | `build()` 读 `ResearchPrefs`；`ref.onDispose` 时 `releaseAll()`（`:153`） |
| `researchModeFxProvider`（`research_mode_fx.dart:24`） | `NotifierProvider<ResearchModeFxController, ResearchModeFxState>` | `void play({Offset? originGlobal})`（`:34`）、`void finish()`（`:38`）；`ResearchModeFxState{playing, originGlobal?}`（`:5`） | 一次性 UI 动画状态，无持久化 |

### 11.1 `ResearchTerminalState`（`research_terminal_controller.dart:22`）

| 字段 | 含义 | 行 |
|---|---|---|
| `profiles`, `activeProfileId`, `activeProfile` | SSH 配置列表与当前选择 | `:43/44/71` |
| `status`（`ResearchConnectionStatus {disconnected, connecting, connected, error}`） | 连接状态 | `:28/26` |
| `statusMessage` | 可展示消息 | `:47` |
| `connectionGeneration` | 每次 connect/disconnect 递增，使旧审批失效 | `:49` |
| `tmuxSessions`, `tmuxError`, `currentTmuxName` | 远端 tmux 视图 | `:50/51/52` |
| `aiContextLines`（默认 36）, `blockCtrlC`（默认 true） | 偏好 | `:53/56` |
| `proposal`, `analyzing` | 命令提案与生成中 | `:57/58` |
| `latencyMs`, `cols`, `rows` | 连接耗时 / PTY 尺寸 | `:59/60/61` |
| `interruptBlockedFlash`, `ctrlLatched` | 打断被拦提示 / 软键盘 Ctrl 锁存 | `:64/69` |

### 11.2 `ResearchTerminalController` 公开方法

`reloadProfiles()`（`:167`）、`saveProfile(SshProfile, {String? password, String? privateKeyPem, String? passphrase})`（`:171`）、`deleteProfile(String id)`（`:243`）、`setAiContextLines(int)`（`:264`）、`setBlockCtrlC(bool)`（`:269`）、`previewForAi()`（`:274`）、`setCtrlLatched(bool)`（`:277`）、`bool writeUserInput(String data, {bool force = false})`（`:286`）、`clearInterruptBlockedFlash()`（`:313`）、`connect(SshProfile)`（`:319`）、`setHostKeyHandlers({HostKeyTrustHandler? onTrust, HostKeyMismatchHandler? onMismatch})`（`:503`）、`clearHostKeyHandlers({...})`（`:518`）、`disconnect({bool bumpGeneration = true, bool invalidateConnectAttempts = true})`（`:530`）、`releaseAll()`（`:565`）、`refreshTmux()`（`:579`）、`createTmuxSession(String)`（`:627`）、`attachTmuxSession(String)`（`:652`）、`switchTmuxSession(String)`（`:660`）、`detachTmuxSession()`（`:683`）、`sendShortcut(String sequence, {bool force = false})`（`:701`）、`sendCtrlCForced()`（`:706`）、`analyzeWithAi({String? userGoal})`（`:712`）、`clearProposal()`（`:792`）、`CommandProposal? editProposalCommand(String command)`（`:796`）、`ApprovedCommand? approveCurrentProposal({required String command, required String cwdHint})`（`:806`）、`executeApproved(ApprovedCommand)`（`:827`）、`@visibleForTesting debugSetClientFactory`（`:147`）/`debugSetProposal`（`:575`）。

- 公开可观察对象：`final transcript = TerminalTranscriptBuffer()`（`:136`）、`final terminal = Terminal(maxLines: 10000)`（`:137`）——UI 直接挂 xterm 渲染。
- 生命周期：`build()` 注册 dispose；`connect` 内部用 `_connectionRequest` 代际防止竞态；远端 `done` 触发自动 `disconnect`（`:434`）；`_ownsConnection` 要求 client 同一、已连接、generation 相同（`:864`）。
- UI 消费点：`features/research/research_terminal_page.dart:237/315/337/381/658/1376/1443/1451/1645`。

**耦合/歧义**
- Controller 同时承担「SSH 传输 + tmux 编排 + AI 提案 + 审批」四类职责；`setHostKeyHandlers` 由页面注入、页面销毁需 `clearHostKeyHandlers`，否则可能向已销毁 `BuildContext` 弹窗（`:511` 注释）。
- `writeUserInput(force:)` 的 `force` 同时用于「绕过 Ctrl 锁存」和「绕过打断过滤」，语义重叠但调用点明确（`sendCtrlCForced` 用 force）。

---

## 12. 跨子系统安全/权限门索引

| 门 | 暴露 API | 执行点 |
|---|---|---|
| 命令风险分类 | `CommandRiskClassifier.classify` | `ResearchCopilotService.analyze`（`research_copilot_service.dart:177`）、`approveCurrentProposal`（`research_terminal_controller.dart:814`）、UI 二次校验（`research_terminal_page.dart:1386`） |
| 审批绑定连接 | `ApprovedCommandExecutor.execute` | `executeApproved`（`research_terminal_controller.dart:834`） |
| 终端控制符 | `TerminalInputGuard.filter` / `applyCtrlLatch` | `writeUserInput`（`:300`）、`terminal.onOutput`（`:446`） |
| 秘密脱敏 | `TerminalTranscriptBuffer.redactSecrets`、`redactDiagnostics`、`MemorySafety.sensitiveReason` | 错误路径（controller `:853`）、诊断报告、记忆写入 |
| 生图 SFW | `ImagePromptSafety.freeform` | `state/chat/media.dart:246`（纯生图）与角色/对话配图路径 |
| 文档路径 | `DocumentPatch._sanitizeOutputFilename`、`DocumentServiceClient.sanitizeDownloadFilename` | patch 解析、MCP 下载结果 |
| MCP 能力 | `GatewayConfig.supports(capabilityId)` | `DocumentServiceClient._validateRequest` |
| HTML 网络隔离 | `buildSandboxedHtmlPreview` + CSP | 预览 WebView |
| 记忆秘密拦截 | `MemorySafety.normalize` | 候选解析（`memory_candidate_service.dart:294`）与导入（`memory_transfer.dart:111`） |
| 缓存删除范围 | `AppCacheService._ownedPreviewName` | `clearOwnedTemporaryFiles`（仅删本应用预览文件） |
| 安装包完整性 | `UpdateDownloader` SHA-256 + ZIP 魔数 | 下载完成、rename 之前 |
| 主密钥校验 | `ResearchSshClient.connect` 的 `onHostKeyTrust` / `onHostKeyMismatch` | controller 注入 handler；默认拒绝（`research_terminal_controller.dart:368/372`） |

---

## 13. 值得注意的耦合 / 歧义（事实汇总）

1. **`ResearchSshClient` 契约与 `interactiveTty` 不一致**：TTY 只在 `ResearchSshClientIo` 上作为额外 getter 存在（`research_ssh_client_io.dart:124`），`TmuxService._tty` 用 dynamic 读取并在缺失时抛 `ResearchSshException('当前终端 TTY 未就绪')`（`tmux_service.dart:93–108`）。
2. **两套 ASR 服务接口不兼容**：`SystemSpeechInputService` 实现 `SpeechInputService`，`MimoSpeechInputService` 不实现它（多了 `finish`/`dispose`）。上层 `chat_speech_controller` 需要分支（`features/chat/controllers/chat_speech_controller.dart:33/250`）。
3. **TTS 平台分派是编译期条件导入**：`text_to_speech_service.dart:8` 导出 io/stub 两个同名 `ApiTextToSpeechService`；Web 只有 cloud 实现，`FallbackTextToSpeechService` 仅在原生装配（`core/providers.dart:262`）。
4. **document 工具依赖外部 MCP Server**：`DocumentServiceClient` 不在端内完成编辑，全部经 `docs/document-edit-contract.md` 约定的 MCP 工具；`DocumentConvert.conversions` 必须与 `server/doc_edit/app/main.py` 同步。
5. **更新存在两条独立通道**：整包（GitHub Release + `expert_chat/install`）与代码补丁（Shorebird）；两者入口都在 `AppShell` 首帧后串行触发（`app_shell.dart:57–61`），互不感知。
6. **study 与 chat 的隐式契约**：`StudyPromptAssembler.encodeSessionNote` 把元数据塞进 `authorNote` 的 `study_meta:` 行（`study_prompt_assembler.dart:167`），解码失败返回 null（`:177`）。
7. **`MediaApiConfig` 不持有 API Key**：Key 单独存平台安全存储，`OpenAiCompatibleMediaProvider` 每次调用都要显式 `apiKey` 参数（`openai_compatible_media_provider.dart:113/418`）。
8. **`AppCacheService` 只清自己的预览 HTML**：桌面 `getTemporaryDirectory()` 可能被其它应用共享，因此用严格文件名正则（`app_cache_service_io.dart:13`）。
9. **`DiagnosticTrace` 是进程内可选内存缓冲**：最多 128 条，关闭即清空，不落盘（`diagnostic_trace.dart:37`）。
10. **`GenerationNotify` 全静态单例**：与 `ChatController`/`state/chat/*` 直接耦合（`generation.dart:269/429/627`、`chat_controller.dart:334`），没有依赖注入点。
