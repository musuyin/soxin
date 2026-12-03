import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soxin/main.dart';
import 'package:soxin/store.dart';

void main() {
  testWidgets('opens the health diary and records water without credentials', (
    tester,
  ) async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    await tester.runAsync(() => store.preferences());
    await tester.pumpWidget(SoXin(store));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('今天的日记'), findsOneWidget);

    final amount = find.text('+250 mL');
    await tester.scrollUntilVisible(
      amount,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.runAsync(() async {
      await tester.tap(amount);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await store.entries(kind: 'water')).single.fields['ml'], 250);
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() => store.preferences());
    await tester.scrollUntilVisible(
      find.text('今天的日记'),
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.text('饮水  250 mL'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data)
          .whereType<String>()
          .join(', '),
    );

    await tester.tap(find.text('财务'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('本月结余'), findsOneWidget);
  });
}
