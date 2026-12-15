import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:expert_chat/core/providers.dart';
import 'package:expert_chat/core/theme.dart';
import 'package:expert_chat/data/chat_skill.dart';
import 'package:expert_chat/data/prompt_notebook.dart';
import 'package:expert_chat/data/provider_profile.dart';
import 'package:expert_chat/data/ui_prefs.dart';
import 'package:expert_chat/domain/llm/model_list_client.dart';
import 'package:expert_chat/features/settings/settings_page.dart';
import 'package:expert_chat/state/settings_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Settings extends SettingsController {
  @override
  Future<SettingsState> build() async {
    final profile = ProviderProfile(
      name: '示例服务',
      baseUrl: 'https://example.com/v1',
      chatModel: 'deepseek-v4-flash',
      reasonerModel: 'deepseek-v4-pro',
      models: ['deepseek-v4-flash', 'deepseek-v4-pro'],
    );
    return SettingsState(
      profiles: [profile],
      activeProfileId: profile.id,
      apiKey: 'test',
      chatSkills: ChatSkillCatalog.factory(),
    );
  }
}

const _render = bool.fromEnvironment('RENDER_SETTINGS');
const _screen = ValueKey('settings-screenshot');

Future<void> _capture(WidgetTester tester, String name) async {
  if (!_render) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_screen),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('output/settings-preview/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUpAll(() async {
    final font = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC.ttf'));
    await font.load();
    if (_render) {
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<ProviderContainer> open(
    WidgetTester tester, {
    ColorThemePref theme = ColorThemePref.mist,
    bool dark = false,
    double width = 390,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope = ProviderContainer(
      overrides: [
        settingsControllerProvider.overrideWith(_Settings.new),
        sharedPrefsProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(scope.dispose);
    final uiPrefs = UiPrefs(colorTheme: theme);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: RepaintBoundary(
          key: _screen,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark(uiPrefs) : AppTheme.light(uiPrefs),
            home: const SettingsPage(asRootTab: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return scope;
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder key(String id) => find.byKey(ValueKey(id));
  testWidgets(
    'narrow screen keeps writing tools above keyboard and supports undo',
    (tester) async {
      await open(tester, width: 320, scale: 1.3);
      await tap(tester, key('open-prompt-library'));
      await tap(tester, key('skill-code'));
      final body = key('prompt-body');
      await tester.tap(body);
      await tester.pump(const Duration(milliseconds: 700));
      tester.view.viewInsets = const FakeViewPadding(bottom: 342);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final longText = '解释这段代码的含义。\n' * 900;
      await tester.enterText(body, longText);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.enterText(body, '$longText完成');
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        tester.getBottomRight(find.byTooltip('收起键盘')).dy,
        lessThanOrEqualTo(470),
      );
      await tap(tester, find.byTooltip('撤销'));
      expect(tester.widget<TextField>(body).controller!.text, longText);
      await tap(tester, find.byTooltip('重做'));
      expect(tester.widget<TextField>(body).controller!.text, '$longText完成');
      await tester.pump(const Duration(milliseconds: 700));
      expect(PromptNotebook(prefs).draft('code')!.prompt, '$longText完成');
    },
  );

  testWidgets(
    'large text in appearance settings and model search on narrow phones',
    (tester) async {
      await open(tester, width: 320, scale: 1.3);
      await tap(tester, find.text('外观'));
      await tap(tester, find.text('雾蓝'));
      await tester.drag(find.text('雾蓝'), const Offset(0, 406));
      await tester.pumpAndSettle();
      await _capture(tester, 'colors');
      await tap(tester, find.text('模型').first);
      await tap(tester, find.text('验证模型连接'));
      await tap(tester, find.text('选择或获取模型'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 342);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'PRO');
      await tester.pumpAndSettle();
      expect(find.text('deepseek-v4-pro'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'deepseek-v4-flash'), findsNothing);
    },
  );

  test(
    'history keeps the most recent ten versions and isolates drafts',
    () async {
      final book = PromptNotebook(prefs);
      final code = ChatSkillCatalog.factory().skillById('code')!;
      await book.write(null, code.copyWith(prompt: '新草稿'));
      await book.write(code.id, code);
      for (var i = 1; i <= 12; i++) {
        await book.archive(code.copyWith(prompt: '版本 $i'));
      }
      final versions = book.versions(code.id);
      expect(versions, hasLength(10));
      expect(versions.first.skill.prompt, '版本 12');
      expect(versions.last.skill.prompt, '版本 3');
      await book.clear(code.id);
      expect(book.draft(code.id), isNull);
      expect(book.versions(code.id), isEmpty);
      expect(book.draft(null)!.prompt, '新草稿');
    },
  );

  testWidgets('search, filter, disable and change the default prompt', (
    tester,
  ) async {
    final scope = await open(tester);
    ChatSkillCatalog catalog() =>
        scope.read(settingsControllerProvider).requireValue.chatSkills;
    await tap(tester, key('open-prompt-library'));
    await tap(tester, find.byTooltip('搜索提示词'));
    await tester.enterText(find.byType(TextField), '/代码');
    await tester.pumpAndSettle();
    expect(key('skill-code'), findsOneWidget);
    expect(key('skill-general'), findsNothing);
    await tap(tester, find.byTooltip('结束搜索'));
    await tap(tester, find.byTooltip('管理代码'));
    await tap(tester, find.text('停用'));
    expect(catalog().matchPrefix('/代码 例子'), isNull);
    await tap(tester, find.text('已停用'));
    expect(key('skill-code'), findsOneWidget);
    expect(key('skill-general'), findsNothing);
    await tap(tester, find.byTooltip('管理代码'));
    await tap(tester, find.text('设为默认'));
    expect(catalog().fallback.id, 'code');
    expect(catalog().matchPrefix('/代码 例子')?.id, 'code');
    expect(key('skill-code'), findsNothing);
  });

  testWidgets('prompts keep drafts separate, save, restore and discard', (
    tester,
  ) async {
    final scope = await open(tester);
    final book = PromptNotebook(prefs);
    ChatSkill active() => scope
        .read(settingsControllerProvider)
        .requireValue
        .chatSkills
        .skillById('code')!;
    final initial = active().prompt;
    await _capture(tester, 'models');
    await tap(tester, key('open-prompt-library'));
    await _capture(tester, 'library');
    await tap(tester, key('skill-code'));
    const updated =
        '先问清楚程序的输入和输出，再用一个具体例子讲解。\n\n讲代码时，按 main() 的执行顺序展开。第一次出现的变量，解释清楚它保存了什么。\n\n如果程序有问题，请给出能复现问题的最小输入，说明预期结果和实际结果，再解释修改的原因。';
    await tester.enterText(key('prompt-body'), updated);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(active().prompt, initial);
    expect(book.draft('code')?.prompt, updated);
    await _capture(tester, 'editor');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('  草稿'), findsOneWidget);
    await tap(tester, key('skill-code'));
    expect(
      tester.widget<TextField>(key('prompt-body')).controller!.text,
      updated,
    );
    await tap(tester, find.text('保存'));
    expect(active().prompt, updated);
    expect(book.draft('code'), isNull);
    expect(book.versions('code').single.skill.prompt, initial);
    await tap(tester, key('skill-code'));
    await tap(tester, find.byTooltip('历史版本'));
    await _capture(tester, 'history');
    await tap(tester, find.text('出厂预设'));
    expect(
      tester.widget<TextField>(key('prompt-body')).controller!.text,
      initial,
    );
    expect(active().prompt, updated);
    await tap(tester, find.byTooltip('丢弃草稿'));
    await tap(tester, find.text('丢弃草稿'));
    expect(book.draft('code'), isNull);
    expect(active().prompt, updated);
  });

  testWidgets(
    'new prompt recovers after an immediate back and supports prefix selection',
    (tester) async {
      final scope = await open(
        tester,
        width: 320,
        theme: ColorThemePref.apricot,
      );
      await tap(tester, key('open-prompt-library'));
      await tap(tester, find.text('添加任务类型'));
      await tester.enterText(key('prompt-body'), '保留公式和符号。');
      await tester.tap(find.byType(BackButton).last);
      await tester.pumpAndSettle();
      await tap(tester, find.text('继续撰写新提示词'));
      expect(
        tester.widget<TextField>(key('prompt-body')).controller!.text,
        '保留公式和符号。',
      );
      await tap(tester, key('prompt-details'));
      await _capture(tester, 'rules');
      for (final (i, s) in ['论文精读', '逐段解读论文', '/精读'].indexed) {
        await tester.enterText(find.byType(TextFormField).at(i), s);
      }
      await tap(tester, find.text('完成'));
      await tap(tester, find.text('保存'));
      final catalog = scope
          .read(settingsControllerProvider)
          .requireValue
          .chatSkills;
      expect(catalog.matchPrefix('/精读 这一段')?.prompt, '保留公式和符号。');
      expect(PromptNotebook(prefs).draft(null), isNull);
    },
  );

  testWidgets(
    'model picker and same-host port changes keep credentials scoped',
    (tester) async {
      await open(tester, theme: ColorThemePref.apricot);
      await tap(tester, find.text('验证模型连接'));
      await _capture(tester, 'setup');
      await tap(tester, find.text('选择或获取模型'));
      await _capture(tester, 'picker');
      await tap(tester, find.text('deepseek-v4-pro'));
      expect(
        tester.widget<TextFormField>(key('setup-model')).controller!.text,
        'deepseek-v4-pro',
      );
      await tester.enterText(key('setup-url'), 'https://example.com:9443/v1');
      expect(
        tester.widget<TextFormField>(key('setup-key')).controller!.text,
        '',
      );
    },
  );

  testWidgets('dark model editor keeps defaults in the list', (tester) async {
    await open(tester, dark: true);
    await tap(tester, find.byTooltip('管理服务商'));
    await tap(tester, find.text('编辑当前服务商'));
    await _capture(tester, 'profile');
    await tester.enterText(find.byType(TextField).last, 'nova, nova，custom-id');
    await tap(tester, find.byTooltip('添加模型'));
    expect(find.text('nova'), findsOneWidget);
    expect(find.text('custom-id'), findsOneWidget);
  });

  test(
    'model discovery only requests models at the selected endpoint',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.uri.toString(), 'https://example.com/v1/models');
            expect(options.followRedirects, isFalse);
            expect(options.headers['Authorization'], 'Bearer test');
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'data': [
                    {'id': 'b'},
                    {'id': 'a'},
                    {'id': 'a'},
                    null,
                    {'id': 5},
                  ],
                },
              ),
            );
          },
        ),
      );
      final client = ModelListClient(dio: dio);
      addTearDown(client.close);
      expect(
        await client.fetch('https://example.com/v1/', 'test', CancelToken()),
        ['a', 'b'],
      );
      await expectLater(
        client.fetch('https://example.com/?secret=1', 'test', CancelToken()),
        throwsFormatException,
      );
    },
  );
}
