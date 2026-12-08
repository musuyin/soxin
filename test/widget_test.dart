import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:soxin/backup.dart';
import 'package:soxin/chat_project.dart';
import 'package:soxin/edit_entry.dart';
import 'package:soxin/main.dart';
import 'package:soxin/models.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

class _WaitingModel implements ModelProvider {
  final reply = Completer<String>();

  @override
  Future<String> complete(
    String model,
    String instructions,
    List<ModelMessage> messages, {
    bool json = false,
    void Function(ModelRequestStage)? onStage,
  }) async {
    if (instructions.startsWith('Plan')) return '{"queries":[]}';
    if (instructions.startsWith('Extract')) return '{"proposals":[]}';
    onStage?.call(ModelRequestStage.waiting);
    final text = await reply.future;
    onStage?.call(ModelRequestStage.accepted);
    return text;
  }
}

void main() {
  testWidgets('in-flight turn completes across pause and resume', (
    tester,
  ) async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final model = _WaitingModel();
    final calls = <String>[];
    const channel = MethodChannel('app.soxin.soxin/chat_background');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(SoXin(store, connect: (_) async => model));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), '合成测试消息');
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('发送'));
      await Future<void>.delayed(const Duration(milliseconds: 70));
    });
    await tester.pump();
    expect(find.text('等待回复'), findsOneWidget);
    expect(calls, ['start']);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.runAsync(() async {
      model.reply.complete('## 合成回复');
      await Future<void>.delayed(const Duration(milliseconds: 70));
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(find.text('发送成功'), findsOneWidget);
    expect(
      tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
      '## 合成回复',
    );
    expect(calls, ['start', 'replyReady', 'stop']);
  });
  testWidgets(
    'Health refreshes old sessions and opens today at its latest Markdown',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      await tester.runAsync(() async {
        final previous = shiftDay(DateTime.now(), -1).toUtc().toIso8601String();
        await store.importCsv([
          BackupRow('conversation', 'health-old', previous, {
            'title': '昨日健康',
            'project': 'health',
          }),
          BackupRow('turn', 'health-previous', previous, {
            'conversation': 'health-old',
            'input': '昨日记录',
            'reply': '昨日回复',
          }),
        ]);
      });
      await tester.pumpWidget(SoXin(store));
      await _settle(tester);
      await tester.tap(find.text('Health'));
      await _settle(tester);
      expect(find.text('新对话'), findsOneWidget);
      expect(find.text('昨日记录'), findsNothing);
      await tester.tap(find.text('历史'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(ListTile, '昨日健康'));
      await _settle(tester);
      expect(find.text('昨日记录'), findsOneWidget);
      final today = await tester.runAsync(() async {
        final id = await store.createConversation(
          '今日健康对话',
          project: ChatProject.health,
        );
        for (var i = 0; i < 28; i++) {
          await store.addTurn('health-$i', id, '记录 $i', '{}');
          await store.finishTurn('health-$i', '## 回复 $i', []);
        }
        return id;
      });
      expect(today, isNotNull);
      await tester.tap(find.text('历史'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(ListTile, '昨日健康'));
      await _settle(tester);
      await tester.tap(find.text('历史'));
      await _settle(tester);
      await tester.tap(find.text('今日健康对话'));
      await _settle(tester);
      expect(find.text('记录 27'), findsOneWidget);
      expect(find.text('记录 0'), findsNothing);
      expect(find.text('发送成功'), findsWidgets);
      final rendered = tester.widgetList<MarkdownBody>(
        find.byType(MarkdownBody),
      );
      expect(rendered.map((body) => body.data), contains('## 回复 27'));
      final overview = find.text('今日健康');
      final overviewPosition = tester.getTopLeft(overview);
      final messages = find.ancestor(
        of: find.text('记录 27'),
        matching: find.byType(ListView),
      );
      await tester.drag(messages, const Offset(0, 1300));
      await _settle(tester);
      expect(find.text('记录 27').hitTestable(), findsNothing);
      expect(tester.getTopLeft(overview), overviewPosition);
    },
  );
  testWidgets(
    'sleep wheels save overnight and same-day sleep on the wake date',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      final wakeDay = DateTime(2026, 1, 1);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => editEntry(context, store, 'sleep', wakeDay),
                child: const Text('Open sleep editor'),
              ),
            ),
          ),
        ),
      );

      Future<void> open() async {
        await tester.tap(find.text('Open sleep editor'));
        await _settle(tester);
      }

      Future<void> save() async {
        await tester.tap(find.text('保存'));
        await _settle(tester);
        expect(find.text('记录睡眠'), findsNothing);
      }

      await open();
      expect(find.text('2025-12-31（前一天）'), findsOneWidget);
      await save();

      await open();
      await tester.tap(find.text('入睡时间'));
      await _settle(tester);
      final hours = tester
          .widget<CupertinoPicker>(find.byType(CupertinoPicker).first)
          .scrollController!;
      hours.jumpToItem(hours.selectedItem + 3);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await _settle(tester);
      expect(find.text('02:00'), findsOneWidget);
      expect(find.text('2025-12-31（前一天）'), findsNothing);
      await save();

      final entries = await tester.runAsync(() => store.entries(kind: 'sleep'));
      expect(entries!.map((entry) => entry.day), ['2026-01-01', '2026-01-01']);
      expect(
        entries.map((entry) => entry.fields['start']),
        unorderedEquals(['2025-12-31T23:00:00.000', '2026-01-01T02:00:00.000']),
      );
    },
  );
  testWidgets(
    'settings groups open their own controls and return to the grid',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      await tester.pumpWidget(SoXin(store));
      await _settle(tester);
      await tester.tap(find.byTooltip('设置'));
      await _settle(tester);
      final firstRow = ['模型与 API', '对话人格', '会话刷新'];
      expect(
        firstRow.map((label) => tester.getTopLeft(find.text(label)).dy).toSet(),
        hasLength(1),
      );
      for (final entry in {
        '模型与 API': '测试连接',
        '会话刷新': 'Health',
        '个人设置': '出生日期',
        '读取权限': '个人资料与活动',
        '备份与恢复': '导入 CSV',
      }.entries) {
        await tester.tap(find.text(entry.key));
        await _settle(tester);
        expect(find.text(entry.value), findsOneWidget);
        expect(find.text('数据与隐私'), findsNothing);
        await tester.binding.handlePopRoute();
        await _settle(tester);
        expect(find.text('数据与隐私'), findsOneWidget);
      }
    },
  );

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
    expect(field, findsNothing);
    await tester.tap(find.text('对话人格'));
    await _settle(tester);
    const description = '请称呼我为小林。\n用简短的句子回答。';
    await tester.ensureVisible(field);
    await tester.enterText(field, description);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await _settle(tester);
    expect(find.text('人格已保存'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);

    expect(find.text('数据与隐私'), findsOneWidget);
    await tester.tap(find.text('对话人格'));
    await _settle(tester);
    await tester.ensureVisible(field);
    expect(tester.widget<TextField>(field).controller!.text, description);
    await tester.enterText(field, '');
    await tester.ensureVisible(save);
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
            'carbs_g': 20,
            'fat_g': 4,
            'protein_g': 10,
          }),
        );
        await store.saveEntry(
          Entry('workout', 'workout', dayKey(DateTime.now()), {
            'title': '室内骑行',
            'kcal': 340,
          }),
        );
        for (final (id, date, note) in [
          ('profile-1', earlier, '海边'),
          ('profile-2', dayKey(DateTime.now()), '公园'),
        ]) {
          await store.saveEntry(
            Entry(id, 'profile', date, {
              'field': '散步地点',
              'tag': '日常',
              'note': note,
            }),
          );
        }
        await store.saveEntry(
          Entry('profile-3', 'profile', dayKey(DateTime.now()), {
            'field': '语言',
            'tag': '基础',
            'note': '中文',
          }),
        );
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
      expect(find.text('锻炼 340 kcal'), findsOneWidget);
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
      expect(find.text('燕麦'), findsNothing);
      expect(find.text('热量单位 kcal'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('180 kcal')).textAlign,
        TextAlign.end,
      );
      expect(find.text('51.3%'), findsOneWidget);
      expect(find.widgetWithText(InkWell, '250 mL'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsNothing);
      Size tileSize(String label) => tester.getSize(
        find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
      );
      final mealHeight = tileSize('早餐').height;
      for (final label in ['饮水', '睡眠', '锻炼消耗']) {
        final tile = tileSize(label);
        expect(tile.height, mealHeight);
        expect(tile.width, greaterThan(tile.height));
      }
      final charts = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == '饮水量折线图',
      );
      expect(charts, findsOneWidget);
      expect(
        find.descendant(of: charts, matching: find.text('250')),
        findsOneWidget,
      );
      final earlier = dayKey(shiftDay(DateTime.now(), -12));
      expect(find.text(earlier), findsWidgets);
      await tester.ensureVisible(find.text('7 天'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('7 天'));
      await _settle(tester);
      expect(find.text(earlier), findsNothing);
      expect(find.text(dayKey(shiftDay(DateTime.now(), -6))), findsWidgets);
      await tester.drag(find.byType(ListView).first, const Offset(0, 2000));
      await _settle(tester);
      await tester.tap(find.text('早餐'));
      await _settle(tester);
      expect(find.text('燕麦'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('340'), findsOneWidget);
      await tester.tap(find.text('锻炼消耗'));
      await _settle(tester);
      expect(find.text('室内骑行'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      await tester.tap(find.text('饮水'));
      await _settle(tester);
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ActionChip, '+250 mL'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await store.entries(kind: 'water'), hasLength(2));
      });
      await _settle(tester);
      expect(find.widgetWithText(InkWell, '500 mL'), findsOneWidget);
      await tester.tap(find.text('个人'));
      await _settle(tester);
      expect(find.text('基础'), findsOneWidget);
      expect(find.text('散步地点 · 公园'), findsNothing);
      await tester.tap(find.text('日常'));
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
      await tester.ensureVisible(find.text('餐饮'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, '餐饮'),
          matching: find.text('100.0%'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('餐饮'));
      await _settle(tester);
      expect(find.text('12.50'), findsWidgets);
      expect(find.text('本月合计 · CNY 12.50'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tester.binding.handlePopRoute();
      await _settle(tester);

      await tester.drag(find.byType(ListView).first, const Offset(0, 2000));
      await _settle(tester);
      await tester.tap(find.byTooltip('下个月'));
      await tester.pump();
      expect(find.text('本月结余'), findsNothing);
      await _settle(tester);
      expect(find.text('本月暂无记录'), findsOneWidget);

      await tester.tap(destination('对话'));
      await _settle(tester);
      expect(find.text('近 6 个月收支'), findsOneWidget);
    },
  );
}
