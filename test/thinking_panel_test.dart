import 'package:expert_chat/data/models.dart';
import 'package:expert_chat/features/chat/widgets/thinking_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'folded live reasoning follows the newest lines locally and hides when finished',
    (tester) async {
      var reasoning = List.generate(12, (index) => '思考步骤 $index').join('\n');
      Widget panel(bool streaming) => MaterialApp(
        home: Scaffold(
          body: ThinkingPanel(reasoning: reasoning, isStreaming: streaming),
        ),
      );
      await tester.pumpWidget(panel(true));
      await tester.tap(find.byKey(const ValueKey('thinking-panel-toggle')));
      await tester.pump(const Duration(milliseconds: 200));
      final viewport = find.byKey(const ValueKey('thinking-collapsed-scroll'));
      expect(viewport, findsOneWidget);
      final scroll = tester.widget<SingleChildScrollView>(viewport).controller!;
      expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, 1));
      final previousOffset = scroll.offset;
      reasoning += '\n正在核对最后一项\n得到新的结果';
      await tester.pumpWidget(panel(true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(scroll.offset, greaterThan(previousOffset));
      expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, 1));
      await tester.tap(find.byKey(const ValueKey('thinking-panel-toggle')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        reasoning,
      );
      await tester.tap(find.byKey(const ValueKey('thinking-panel-toggle')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(panel(false));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('thinking-collapsed-preview')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('steps expose recovery, duration and saved results', (
    tester,
  ) async {
    var retries = 0;
    var answers = 0;
    final step = SearchActivity(
      kind: SearchActivityKind.search,
      query: '资料',
      status: SearchActivityStatus.failed,
      error: '连接失败',
      toolName: 'web_search',
      toolArguments: '{"query":"资料"}',
      resultText: '已保存的正文',
      startedAt: DateTime(2026),
      finishedAt: DateTime(2026).add(const Duration(seconds: 2)),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThinkingPanel(
            reasoning: '',
            isStreaming: false,
            activities: [step],
            onRetryStep: (_) => retries++,
            onAnswerFromResults: () => answers++,
          ),
        ),
      ),
    );
    expect(find.text('耗时 2.0 秒'), findsOneWidget);
    await tester.tap(find.text('仅重试此步骤'));
    await tester.tap(find.text('用已有资料回答'));
    expect(retries, 1);
    expect(answers, 1);
    await tester.tap(find.text('查看结果'));
    await tester.pumpAndSettle();
    expect(find.text('已保存的正文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('finished search opens a result list from the step', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThinkingPanel(
            reasoning: '',
            isStreaming: false,
            activities: [
              SearchActivity(
                kind: SearchActivityKind.search,
                query: '华科图书馆',
                status: SearchActivityStatus.done,
                resultCount: 1,
                items: const [
                  SearchActivityItem(
                    title: '华中科技大学',
                    url: 'https://www.hust.edu.cn',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('搜索到 1 个网页'));
    await tester.pumpAndSettle();
    expect(find.text('搜索结果'), findsOneWidget);
    expect(find.text('华中科技大学'), findsWidgets);
    expect(find.text('www.hust.edu.cn'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('running search and image steps never claim completion', (
    tester,
  ) async {
    for (final kind in [SearchActivityKind.search, SearchActivityKind.image]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ThinkingPanel(
              reasoning: '',
              isStreaming: true,
              activities: [
                SearchActivity(
                  kind: kind,
                  query: kind == SearchActivityKind.image ? '优化提示词' : '天气资料',
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('已搜索'), findsNothing);
      expect(find.text('已生成图片'), findsNothing);
      expect(
        find.text(kind == SearchActivityKind.image ? '正在优化生图提示词…' : '正在搜索…'),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'stopped work is interrupted and completed image stages are distinct',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ThinkingPanel(
              reasoning: '',
              isStreaming: false,
              activities: [
                SearchActivity(
                  kind: SearchActivityKind.image,
                  query: '优化提示词',
                  status: SearchActivityStatus.done,
                ),
                SearchActivity(kind: SearchActivityKind.image, query: '生成图片'),
              ],
            ),
          ),
        ),
      );
      expect(find.text('生图提示词已就绪'), findsOneWidget);
      expect(find.text('已中断：生成图片'), findsOneWidget);
      expect(find.text('已生成图片'), findsNothing);
    },
  );

  testWidgets(
    'long reasoning is previewed and can be expanded without losing text',
    (tester) async {
      final reasoning = '开头${'思考内容' * 300}结尾';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ThinkingPanel(reasoning: reasoning, isStreaming: true),
            ),
          ),
        ),
      );
      final preview = tester.widget<SelectableText>(
        find.byType(SelectableText),
      );
      expect(preview.data!.length, 1000);
      expect(preview.data, endsWith('结尾'));
      await tester.tap(find.text('展开完整思考（${reasoning.length} 字）'));
      await tester.pump();
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        reasoning,
      );
      expect(tester.takeException(), isNull);
    },
  );

  // Design §08「字号」: body text follows TextScalePref, the thinking chain and
  // tool rows do not — they stay at 13 so the timeline does not fold into
  // several lines at large text sizes. This pins both halves: the panel's own
  // text must not grow, and text layered above/inline beside it still must.
  testWidgets('thinking chain ignores text scaling while body text follows it', (
    tester,
  ) async {
    final step = SearchActivity(
      kind: SearchActivityKind.search,
      query: '华科图书馆',
      status: SearchActivityStatus.done,
      resultCount: 1,
    );

    Future<Size> measureAt(double scale, {required bool panel}) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ThinkingPanel(
                    reasoning: '先看看馆藏分布，再核对开放时间。',
                    isStreaming: false,
                    thinkingMillis: 12000,
                    activities: [step],
                  ),
                  if (!panel) const Text('正文段落', style: TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final finder = panel
          ? find.text('已思考 · 用时 12 秒')
          : find.text('正文段落');
      return tester.getSize(finder);
    }

    final panelMedium = await measureAt(1.0, panel: true);
    final panelLarge = await measureAt(1.24, panel: true);
    final bodyMedium = await measureAt(1.0, panel: false);
    final bodyLarge = await measureAt(1.24, panel: false);

    // The chain is pinned: identical width at 1.0 and 1.24 would be too strict
    // for a text run of the same string, so compare height, which moves with
    // font size and is not affected by horizontal layout.
    expect(panelLarge.height, closeTo(panelMedium.height, 0.01));
    expect(bodyLarge.height, greaterThan(bodyMedium.height));
    expect(tester.takeException(), isNull);
  });
}
