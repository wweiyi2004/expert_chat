import 'dart:io';

import 'package:drift/native.dart';
import 'package:expert_chat/core/providers.dart';
import 'package:expert_chat/data/db/app_database.dart';
import 'package:expert_chat/domain/llm/llm_provider.dart';
import 'package:expert_chat/features/chat/chat_page.dart';
import 'package:expert_chat/state/chat_controller.dart';
import 'package:expert_chat/state/settings_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_windows/webview_windows.dart' as windows;

import '../test/widget_test.dart'
    show FakeLlmProvider, FakeSettings, InMemoryRepo;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'CSS chat sends through Dart, renders Markdown and retains the draft in advanced mode',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase(NativeDatabase.memory());
      final repo = InMemoryRepo();
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          sharedPrefsProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          conversationRepositoryProvider.overrideWithValue(repo),
          settingsControllerProvider.overrideWith(FakeSettings.new),
          llmProvider.overrideWithValue(
            FakeLlmProvider(const [
              ChatChunk(contentDelta: '**测试回复**'),
              ChatChunk(finishReason: 'stop'),
            ]),
          ),
        ],
      );
      addTearDown(db.close);
      addTearDown(container.dispose);
      await container.read(chatControllerProvider.future);
      await container.read(settingsControllerProvider.future);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ChatPage()),
        ),
      );

      Future<void> until(Future<bool> Function() check) async {
        final limit = DateTime.now().add(const Duration(seconds: 25));
        while (!await check()) {
          if (DateTime.now().isAfter(limit)) {
            fail('CSS chat did not reach the expected state.');
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final view = find.byType(windows.Webview);
      await until(() async => view.evaluate().isNotEmpty);
      final browser = tester.widget<windows.Webview>(view).controller;
      await until(
        () async =>
            await browser.executeScript(
              "document.querySelector('#welcome')?.hidden === false",
            ) ==
            true,
      );
      expect(
        await browser.executeScript("getComputedStyle(document.body).display"),
        'grid',
      );
      final position =
          await browser.executeScript("""
        const rect = document.querySelector('#draft').getBoundingClientRect();
        [(rect.x + rect.width / 2) / innerWidth, (rect.y + rect.height / 2) / innerHeight]
      """)
              as List;
      final bounds = tester.getRect(view);
      await tester.tapAt(
        bounds.topLeft +
            Offset(
              bounds.width * (position[0] as num),
              bounds.height * (position[1] as num),
            ),
      );
      await until(
        () async =>
            await browser.executeScript(
              "document.activeElement.id === 'draft' && document.hasFocus()",
            ) ==
            true,
      );
      await browser.executeScript("""
      const draft = document.querySelector('#draft');
      draft.value = 'CSS 消息';
      draft.dispatchEvent(new Event('input'));
      document.querySelector('#composer').requestSubmit();
    """);
      await until(
        () async =>
            await browser.executeScript(
              "document.querySelector('article.assistant strong')?.textContent",
            ) ==
            '测试回复',
      );
      expect(
        container
            .read(chatControllerProvider)
            .value!
            .current!
            .activePath
            .first
            .content,
        'CSS 消息',
      );
      await until(
        () async => repo.store.any(
          (c) => c.activePath.lastOrNull?.content == '**测试回复**',
        ),
      );
      await browser.executeScript("""
      draft.value = '保留草稿';
      draft.dispatchEvent(new Event('input'));
      document.querySelector('[data-action=advanced]').click();
    """);
      final editor = find.byKey(const ValueKey('composer-text-field'));
      await until(() async => editor.evaluate().isNotEmpty);
      expect(tester.widget<TextField>(editor).controller!.text, '保留草稿');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
    skip: !Platform.isWindows,
  );
}
