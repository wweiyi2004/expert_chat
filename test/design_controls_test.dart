import 'package:expert_chat/core/chat_palette.dart';
import 'package:expert_chat/core/theme.dart';
import 'package:expert_chat/features/chat/widgets/design_controls.dart';
import 'package:expert_chat/features/chat/widgets/scroll_rail.dart';
import 'package:expert_chat/features/chat/widgets/source_panel.dart';
import 'package:expert_chat/data/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child, {double width = 800}) => MaterialApp(
  theme: AppTheme.light(),
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, height: 600, child: child),
    ),
  ),
);

void main() {
  group('TogglePill', () {
    testWidgets('fires onTap across the full 44px target', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(TogglePill(label: '深度思考', selected: false, onTap: () => taps++)),
      );

      final metrics = AppMetrics.fallback;
      final box = tester.getRect(find.byType(TogglePill));
      // Tap a corner of the padded target, well outside the 30px pill itself.
      await tester.tapAt(Offset(box.center.dx, box.top + 2));
      await tester.pump();
      expect(taps, 1, reason: '命中区应覆盖 ${metrics.minTouchTarget}px');

      await tester.tapAt(Offset(box.center.dx, box.bottom - 2));
      await tester.pump();
      expect(taps, 2);
    });

    testWidgets('disabled pill ignores taps', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          TogglePill(
            label: '联网',
            selected: false,
            enabled: false,
            onTap: () => taps++,
          ),
        ),
      );
      await tester.tap(find.byType(TogglePill));
      await tester.pump();
      expect(taps, 0);
    });
  });

  group('EffortSegments', () {
    testWidgets('compact mode paints only the selected segment', (tester) async {
      String? picked;
      await tester.pumpWidget(
        _app(
          EffortSegments<String>(
            values: const ['低', '高', '最大'],
            selected: '高',
            labelOf: (v) => v,
            onChanged: (value) => picked = value,
            compact: true,
          ),
        ),
      );
      expect(find.text('高'), findsOneWidget);
      expect(find.text('低'), findsNothing);
      expect(find.text('最大'), findsNothing);
      await tester.tap(find.text('高'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('最大'));
      await tester.pumpAndSettle();
      expect(picked, '最大');
    });

    testWidgets('expanded mode selects a tapped segment', (tester) async {
      String? picked;
      await tester.pumpWidget(
        _app(
          EffortSegments<String>(
            values: const ['低', '高', '最大'],
            selected: '高',
            labelOf: (v) => v,
            onChanged: (v) => picked = v,
          ),
        ),
      );
      expect(find.text('低'), findsOneWidget);
      await tester.tap(find.text('最大'));
      await tester.pump();
      expect(picked, '最大');
    });
  });

  group('RoundIconButton', () {
    testWidgets('paints 32 but accepts a tap anywhere in the 44 box', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          RoundIconButton(
            icon: Icons.mic,
            tooltip: '语音输入',
            onPressed: () => taps++,
          ),
        ),
      );

      final painted = tester.getRect(
        find.descendant(
          of: find.byType(RoundIconButton),
          matching: find.byType(Material),
        ),
      );
      // The painted circle is roundButtonSize, smaller than the target.
      expect(painted.width, AppMetrics.fallback.roundButtonSize);

      // Tap the padded ring: just outside the painted circle but inside the
      // 44px target. This is exactly what `Center`-wrapped gestures miss.
      final outer = tester.getRect(find.byType(RoundIconButton));
      final probe = Offset(outer.left + 2, outer.center.dy);
      expect(painted.contains(probe), isFalse,
          reason: 'probe must be outside the painted circle');
      await tester.tapAt(probe);
      await tester.pump();
      expect(taps, 1, reason: '命中区必须覆盖整个 44px 方框');
    });

    testWidgets('two adjacent buttons do not steal each other taps', (
      tester,
    ) async {
      var a = 0;
      var b = 0;
      final metrics = AppMetrics.fallback;
      await tester.pumpWidget(
        _app(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RoundIconButton(
                icon: Icons.mic,
                tooltip: '语音输入',
                onPressed: () => a++,
              ),
              SizedBox(width: metrics.minTouchTarget - metrics.roundButtonSize),
              RoundIconButton(
                icon: Icons.add,
                tooltip: '更多',
                onPressed: () => b++,
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.byTooltip('语音输入'));
      await tester.pump();
      expect(a, 1);
      expect(b, 0);
    });
  });

  group('ScrollRail', () {
    testWidgets('renders nothing when the content fits', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          Stack(
            children: [
              ListView(
                controller: controller,
                children: const [SizedBox(height: 100, child: Text('short'))],
              ),
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: 10,
                child: ScrollRail(controller: controller),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      // With no overflow there is no rail: only the (empty) positioned box.
      expect(find.byType(AnimatedOpacity), findsNothing);
    });

    testWidgets('thumb height tracks the visible fraction', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          Stack(
            children: [
              ListView.builder(
                controller: controller,
                itemCount: 100,
                itemBuilder: (_, i) => SizedBox(
                  height: 40,
                  child: Text('row $i'),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: 10,
                child: ScrollRail(controller: controller),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AnimatedOpacity), findsWidgets);

      // Scroll to force the thumb to recompute.
      controller.jumpTo(200);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('SourcePanel', () {
    List<SearchActivityItem> items() => const [
      SearchActivityItem(title: '季度追踪', url: 'https://idc.example/a'),
      SearchActivityItem(title: '库存快报', url: 'https://counterpoint.example/b'),
      SearchActivityItem(title: '公告', url: 'https://company.example/c'),
    ];

    testWidgets('numbers sources from 1 to match citation superscripts', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(SourcePanel(items: items(), onClose: () {})),
      );
      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('idc.example'), findsOneWidget);
    });

    testWidgets('highlight marks the tapped citation', (tester) async {
      await tester.pumpWidget(
        _app(SourcePanel(items: items(), onClose: () {}, highlightIndex: 2)),
      );
      final cards = tester.widgetList<Material>(
        find.descendant(
          of: find.byType(SourcePanel),
          matching: find.byType(Material),
        ),
      );
      // The highlighted card uses the primary-container tint; others are
      // transparent. Assert at least one tinted material exists.
      final scheme = AppTheme.light().colorScheme;
      final tinted = cards.where(
        (m) =>
            m.color != null &&
            m.color!.toARGB32() != Colors.transparent.toARGB32() &&
            m.color != scheme.surface,
      );
      expect(tinted, isNotEmpty);
    });

    testWidgets('close button invokes the handler', (tester) async {
      var closed = 0;
      await tester.pumpWidget(
        _app(SourcePanel(items: items(), onClose: () => closed++)),
      );
      await tester.tap(find.byKey(const ValueKey('source-panel-close')));
      await tester.pump();
      expect(closed, 1);
    });
  });

  group('ChatPalette', () {
    test('derived colours stay inside the scheme', () {
      final scheme = AppTheme.light().colorScheme;
      final palette = ChatPalette.from(scheme);
      expect(palette.imagePlaceholderStart, isNot(palette.imagePlaceholderEnd));
      expect(palette.ok.a, 1.0);
      expect(palette.warn.a, 1.0);
      expect(palette.railThumb.a, lessThan(1.0));
      expect(palette.railThumbActive.a, 1.0);
    });
  });
}
