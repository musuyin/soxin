import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soxin/chat_project.dart';
import 'package:soxin/main.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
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
        await store.saveEntry(
          Entry('bill', 'finance', dayKey(DateTime.now()), {
            'direction': 'expense',
            'category': '餐饮',
            'currency': 'CNY',
            'minor': 1250,
          }),
        );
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

      Finder destination(String text) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(text),
      );
      await tester.tap(destination('数据'));
      await _settle(tester);
      expect(find.text('今天的日记'), findsOneWidget);
      const amount = '+250 mL';
      await tester.scrollUntilVisible(
        find.text(amount),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.runAsync(() async {
        await tester.tap(find.text(amount));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await store.entries(kind: 'water'), hasLength(2));
      });
      await _settle(tester);
      await tester.tap(find.text('财务'));
      await _settle(tester);
      expect(find.text('本月结余'), findsOneWidget);
      expect(find.text('记一笔'), findsNothing);
      await tester.tap(find.text('餐饮'));
      await _settle(tester);
      expect(find.text('12.50'), findsWidgets);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tester.binding.handlePopRoute();
      await _settle(tester);

      await tester.tap(find.text('前往 Finance 对话'));
      await _settle(tester);
      expect(find.text('近 6 个月收支'), findsOneWidget);
    },
  );
}
