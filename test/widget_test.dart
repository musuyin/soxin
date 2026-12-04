import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soxin/chat_project.dart';
import 'package:soxin/main.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('saves and clears the chat personality in Settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    await tester.pumpWidget(SoXin(store));
    await _settle(tester);

    final field = find.widgetWithText(TextField, '人格描述');
    final save = find.widgetWithText(FilledButton, '保存人格');
    await tester.tap(find.byTooltip('设置'));
    await _settle(tester);
    const description = '请称呼我为小林。\n用简短的句子回答。';
    await tester.enterText(field, description);
    await tester.tap(save);
    await _settle(tester);
    expect(find.text('人格已保存'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);

    await tester.tap(find.byTooltip('设置'));
    await _settle(tester);
    expect(tester.widget<TextField>(field).controller!.text, description);
    await tester.enterText(field, '');
    await tester.tap(save);
    await _settle(tester);
    final prefs = await tester.runAsync(store.preferences);
    expect(prefs?['chat_personality'], '');
  });

  testWidgets(
    'shows scoped projects and read-only finance data while offline',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      await tester.runAsync(() async {
        final general = await store.createConversation('General fixture');
        await store.addTurn('general-turn', general, 'General history', '{}');
        await store.finishTurn('general-turn', 'General reply', []);
        final health = await store.createConversation(
          'Health fixture',
          project: ChatProject.health,
        );
        await store.addTurn('health-turn', health, 'Health history', '{}');
        await store.finishTurn('health-turn', 'Health reply', []);
        await store.saveEntry(
          Entry('water', 'water', dayKey(DateTime.now()), {'ml': 250}),
        );
        final earlier = dayKey(shiftDay(DateTime.now(), -12));
        await store.saveEntry(
          Entry('earlier-water', 'water', earlier, {'ml': 150}),
        );
        await store.saveEntry(
          Entry('breakfast', 'meal', dayKey(DateTime.now()), {
            'slot': 'breakfast',
            'note': '燕麦',
            'kcal': 180,
          }),
        );
        for (final (id, date, note) in [
          ('profile-1', earlier, '海边'),
          ('profile-2', dayKey(DateTime.now()), '公园'),
        ]) {
          await store.saveEntry(
            Entry(id, 'profile', date, {'field': '散步地点', 'note': note}),
          );
        }
        final now = DateTime.now();
        final previousMonth = dayKey(DateTime(now.year, now.month - 1));
        for (final (id, day, direction, category, minor) in [
          ('bill', dayKey(now), 'expense', '餐饮', 1250),
          ('pay', dayKey(now), 'income', '工资', 5400),
          ('previous-bill', previousMonth, 'expense', '餐饮', 1000),
          ('previous-pay', previousMonth, 'income', '工资', 4000),
        ]) {
          await store.saveEntry(
            Entry(id, 'finance', day, {
              'direction': direction,
              'category': category,
              'currency': 'CNY',
              'minor': minor,
            }),
          );
        }
      });

      await tester.pumpWidget(SoXin(store));
      await _settle(tester);
      await _settle(tester);
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.destinations, hasLength(2));
      expect(nav.selectedIndex, 0);
      expect(find.text('General history'), findsOneWidget);
      expect(find.text('Health history'), findsNothing);

      await tester.tap(find.text('Health'));
      await _settle(tester);
      await _settle(tester);
      expect(find.text('今日健康'), findsOneWidget);
      expect(find.text('饮水 250 mL'), findsOneWidget);
      expect(find.text('Health history'), findsOneWidget);
      expect(find.text('General history'), findsNothing);

      await tester.tap(find.text('Finance'));
      await _settle(tester);
      await _settle(tester);
      expect(find.text('近 6 个月收支'), findsOneWidget);
      expect(find.textContaining('支出 12.50'), findsOneWidget);
      expect(find.text('Health history'), findsNothing);
      final chart = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label == '近六个月收入及支出折线图',
          ),
          matching: find.byType(CustomPaint),
        ),
      );
      final canvas = TestRecordingCanvas();
      chart.painter!.paint(canvas, const Size(320, 94));
      final lineColors = [
        for (final call in canvas.invocations)
          if (call.invocation.memberName == #drawLine)
            (call.invocation.positionalArguments.last as Paint).color
                .toARGB32(),
      ];
      expect(
        lineColors,
        containsAll([
          Colors.green.shade800.toARGB32(),
          Colors.red.shade800.toARGB32(),
        ]),
      );

      Finder destination(String text) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(text),
      );
      await tester.tap(destination('数据'));
      await _settle(tester);
      await _settle(tester);
      expect(find.text('今天的日记'), findsNothing);
      expect(find.text('身体测量'), findsNothing);
      expect(find.text('燕麦'), findsOneWidget);
      expect(find.text('250 mL'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsNothing);
      Size tileSize(String label) => tester.getSize(
        find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
      );
      final mealHeight = tileSize('早餐').height;
      for (final label in ['饮水', '睡眠']) {
        final tile = tileSize(label);
        expect(tile.height, mealHeight);
        expect(tile.width, greaterThan(tile.height));
      }
      final charts = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == '饮水量折线图',
      );
      expect(charts, findsOneWidget);
      final earlier = dayKey(shiftDay(DateTime.now(), -12));
      expect(find.text(earlier), findsWidgets);
      await tester.tap(find.text('7 天'));
      await _settle(tester);
      expect(find.text(earlier), findsNothing);
      expect(find.text(dayKey(shiftDay(DateTime.now(), -6))), findsWidgets);
      await tester.tap(find.text('饮水'));
      await _settle(tester);
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ActionChip, '250 mL'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await store.entries(kind: 'water'), hasLength(3));
      });
      await _settle(tester);
      expect(find.text('500 mL'), findsOneWidget);
      await tester.tap(find.text('个人'));
      await _settle(tester);
      expect(find.text('散步地点 · 公园'), findsOneWidget);
      expect(find.text('散步地点 · 海边'), findsOneWidget);
      expect(find.text('$earlier · 历史'), findsOneWidget);
      await tester.tap(find.byTooltip('设置'));
      await _settle(tester);
      expect(find.text('个人'), findsNothing);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      await tester.tap(find.text('财务'));
      await _settle(tester);
      expect(find.text('本月结余'), findsOneWidget);
      expect(find.text('记一笔'), findsNothing);
      expect(find.text('前往 Finance 对话'), findsNothing);
      await tester.tap(find.text('餐饮'));
      await _settle(tester);
      expect(find.text('12.50'), findsWidgets);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tester.binding.handlePopRoute();
      await _settle(tester);

      await tester.tap(destination('对话'));
      await _settle(tester);
      expect(find.text('近 6 个月收支'), findsOneWidget);
    },
  );
}
