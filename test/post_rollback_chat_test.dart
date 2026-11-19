import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:expert_chat/core/providers.dart';
import 'package:expert_chat/data/character_repository.dart';
import 'package:expert_chat/data/context_prefs.dart';
import 'package:expert_chat/data/db/app_database.dart' show AppDatabase;
import 'package:expert_chat/data/models.dart';
import 'package:expert_chat/data/world_info_repository.dart';
import 'package:expert_chat/domain/chat/request_context_builder.dart';
import 'package:expert_chat/domain/llm/llm_provider.dart';
import 'package:expert_chat/domain/llm/openai_compatible_provider.dart';
import 'package:expert_chat/domain/tools/search_provider.dart';
import 'package:expert_chat/domain/tools/tool_engine.dart';
import 'package:expert_chat/state/chat_controller.dart';
import 'package:expert_chat/state/settings_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart'
    show FakeLlmProvider, FakeSettings, InMemoryLibraryFileStore, InMemoryRepo;

ProviderContainer _container(
  LlmProvider llm,
  InMemoryRepo repo, {
  ToolEngineFactory? toolEngineFactory,
}) {
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  return ProviderContainer(
    overrides: [
      llmProvider.overrideWithValue(llm),
      conversationRepositoryProvider.overrideWithValue(repo),
      settingsControllerProvider.overrideWith(FakeSettings.new),
      appDatabaseProvider.overrideWithValue(db),
      libraryFileStoreProvider.overrideWithValue(InMemoryLibraryFileStore()),
      characterRepositoryProvider.overrideWithValue(CharacterRepository(db)),
      worldInfoRepositoryProvider.overrideWithValue(WorldInfoRepository(db)),
      if (toolEngineFactory != null)
        toolEngineFactoryProvider.overrideWithValue(toolEngineFactory),
    ],
  );
}

Future<ChatMessage> _send(ProviderContainer container, String prompt) async {
  await container.read(chatControllerProvider.future);
  final controller = container.read(chatControllerProvider.notifier);
  expect(await controller.sendMessage(prompt), isTrue);
  return container
      .read(chatControllerProvider)
      .requireValue
      .current!
      .activePath
      .last;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'tool rounds preserve published prose without empty pure-tool segments',
    () async {
      final llm = FakeLlmProvider(
        const [],
        scriptedChunks: const [
          [
            ChatChunk(contentDelta: '先说明已发布的正文。'),
            ChatChunk(
              toolCalls: [
                ToolCall(
                  index: 0,
                  id: 'call-1',
                  name: 'not_a_real_tool',
                  argumentsJson: '{}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ],
          [ChatChunk(contentDelta: '工具后的最终答复。')],
        ],
      );
      final container = _container(llm, InMemoryRepo());
      addTearDown(container.dispose);

      final assistant = await _send(container, 'test');

      expect(assistant.content, '先说明已发布的正文。\n\n工具后的最终答复。');
      expect(llm.calls, hasLength(2));
      final protocol = llm.calls[1];
      final call = protocol.singleWhere((m) => m.toolCalls.isNotEmpty);
      expect(call.content, '先说明已发布的正文。');
      final reply = protocol.singleWhere((m) => m.role == MessageRole.tool);
      expect(reply.toolCallId, 'call-1');
      expect(reply.content, contains('不支持的工具'));

      final pureToolLlm = FakeLlmProvider(
        const [],
        scriptedChunks: const [
          [
            ChatChunk(
              toolCalls: [
                ToolCall(
                  index: 0,
                  id: 'call-2',
                  name: 'not_a_real_tool',
                  argumentsJson: '{}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ],
          [ChatChunk(contentDelta: '只有最终正文')],
        ],
      );
      final pureContainer = _container(pureToolLlm, InMemoryRepo());
      addTearDown(pureContainer.dispose);
      final pureAssistant = await _send(pureContainer, 'test');
      expect(pureAssistant.content, '只有最终正文');
    },
  );

  test(
    'tool result is recorded on the matching activity, not the newest one',
    () async {
      final llm = FakeLlmProvider(
        const [],
        scriptedChunks: const [
          [
            ChatChunk(
              toolCalls: [
                ToolCall(
                  index: 0,
                  id: 'search-call',
                  name: 'web_search',
                  argumentsJson: '{"query": "rollback regression"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ],
          [ChatChunk(contentDelta: 'done')],
        ],
      );
      final container = _container(
        llm,
        InMemoryRepo(),
        toolEngineFactory: ({required backend, required apiKey}) =>
            _MultiActivityToolEngine(),
      );
      addTearDown(container.dispose);

      final assistant = await _send(container, 'search');
      final search = assistant.searchActivities.singleWhere(
        (a) => a.kind == SearchActivityKind.search,
      );
      final fetch = assistant.searchActivities.singleWhere(
        (a) => a.kind == SearchActivityKind.fetch,
      );
      expect(search.toolName, 'web_search');
      // The stored activity keeps its canonical arguments even when the model
      // used different JSON whitespace; attribution must still find it.
      expect(search.toolArguments, '{"query":"rollback regression"}');
      expect(
        search.resultText,
        contains('custom result for rollback regression'),
      );
      expect(fetch.resultText, isNull);
    },
  );

  test(
    'failed empty assistant placeholders stay out of later request history',
    () {
      final conversation = Conversation(
        messages: [
          ChatMessage(id: 'u1', role: MessageRole.user, content: 'first'),
          ChatMessage(
            id: 'failed',
            parentId: 'u1',
            role: MessageRole.assistant,
            content: '',
          ),
          ChatMessage(
            id: 'u2',
            parentId: 'failed',
            role: MessageRole.user,
            content: 'second',
          ),
          ChatMessage(
            id: 'pending',
            parentId: 'u2',
            role: MessageRole.assistant,
            content: '',
          ),
        ],
        activeChildren: const {'u1': 'failed', 'failed': 'u2', 'u2': 'pending'},
      );

      final prepared = const RequestContextBuilder().prepare(
        conversation: conversation,
        assistantId: 'pending',
        contextPrefs: const ContextPrefs(enabled: false),
      );

      expect(prepared.messages.map((m) => (m.role, m.content)), [
        (MessageRole.user, 'first'),
        (MessageRole.user, 'second'),
      ]);
    },
  );

  test(
    'HTTP 200 HTML fails before SSE parsing and is not requested again',
    () async {
      final adapter = _HtmlAdapter();
      final provider = OpenAiCompatibleProvider(
        dio: Dio()..httpClientAdapter = adapter,
      );

      await expectLater(
        provider
            .streamChat(
              config: const LlmConfig(
                baseUrl: 'https://login.example.com/v1',
                apiKey: 'test',
                model: 'test-model',
              ),
              messages: const [
                LlmRequestMessage(role: MessageRole.user, content: 'hello'),
              ],
            )
            .toList(),
        throwsA(
          isA<FormatException>()
              .having((e) => e.message, 'message', contains('Base URL'))
              .having(
                (e) => e.message,
                'message',
                contains('Chat Completions'),
              ),
        ),
      );
      expect(adapter.calls, 1);
    },
  );
}

class _MultiActivityToolEngine extends ToolEngine {
  _MultiActivityToolEngine() : super(_UnusedSearchProvider());

  @override
  Future<SearchContext> runSearch(
    String query, {
    int maxResults = ToolEngine.defaultMaxResults,
    int startIndex = 1,
    Set<String> excludeUrls = const {},
    SearchActivityListener? onActivity,
    CancelToken? cancelToken,
  }) async {
    final search = SearchActivity(
      kind: SearchActivityKind.search,
      query: query,
    );
    final fetch = SearchActivity(
      kind: SearchActivityKind.fetch,
      query: 'https://example.com/related',
    );
    onActivity?.call(search);
    onActivity?.call(fetch);
    onActivity?.call(search.copyWith(status: SearchActivityStatus.done));
    onActivity?.call(fetch.copyWith(status: SearchActivityStatus.done));
    return SearchContext(
      contextText: 'custom result for $query',
      citations: const [],
    );
  }
}

class _UnusedSearchProvider implements SearchProvider {
  @override
  Future<List<SearchResult>> search(
    String query, {
    int maxResults = 8,
    CancelToken? cancelToken,
  }) async => const [];
}

class _HtmlAdapter implements HttpClientAdapter {
  var calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString(
      '<!doctype html><html><body>Sign in</body></html>',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
