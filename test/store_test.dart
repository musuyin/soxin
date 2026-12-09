import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soxin/backup.dart';
import 'package:soxin/chat_project.dart';
import 'package:soxin/finance_records.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';
import 'package:soxin/turn_photo.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('body measurements keep their side and survive CSV restore', () async {
    final temp = await Directory.systemTemp.createTemp('soxin-body-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/diary.sqlite');
    final source = Store(NativeDatabase(file));
    final restored = Store(NativeDatabase.memory());
    addTearDown(restored.close);
    final day = DateTime(2026, 3, 2);
    const measurements = {
      'shoulder_width': 44,
      'left_arm': 28,
      'right_arm': 29,
      'left_thigh': 53,
      'right_thigh': 54,
      'left_calf': 35,
      'right_calf': 36,
      'arm': 30,
    };
    for (final measurement in measurements.entries) {
      await source.saveEntry(
        Entry(measurement.key, 'body', dayKey(day), {
          'metric': measurement.key,
          'value': measurement.value,
        }),
      );
    }
    await source.customStatement('''
      INSERT INTO records
      SELECT 'old-thigh', kind, day, json_set(fields, '\$.metric', 'thigh'),
             revision, created, updated FROM records WHERE id = 'left_thigh'
    ''');
    final thread = await source.createConversation('Synthetic');
    await source.addTurn('mixed', thread, 'Synthetic', '{}');
    await source.finishTurn('mixed', 'Saved reply', [
      for (final metric in ['thigh', 'left_thigh'])
        Entry('proposal-$metric', 'body', dayKey(day), {
          'metric': metric,
          'value': 55,
        }),
    ]);
    final backup = await source.exportCsv();
    await source.customStatement('PRAGMA user_version = 4');
    await source.close();
    final upgraded = Store(NativeDatabase(file));
    addTearDown(upgraded.close);
    expect(
      (await upgraded.entries(kind: 'body')).map((row) => row.id),
      unorderedEquals(measurements.keys),
    );
    expect(
      upgraded.pendingProposals(await upgraded.turn('mixed')).single.id,
      'proposal-left_thigh',
    );
    await restored.importCsv(parseBackup(backup));
    final rows = await restored.entries(kind: 'body');
    expect(rows, hasLength(measurements.length));
    for (final measurement in measurements.entries) {
      expect(
        trendPoints(rows, measurement.key, day, 1).single.value,
        measurement.value,
      );
    }
    expect(rows.singleWhere((row) => row.id == 'arm').title, contains('未分侧'));
    await expectLater(
      restored.saveEntry(
        Entry('retired', 'body', dayKey(day), {'metric': 'thigh', 'value': 55}),
      ),
      throwsFormatException,
    );
  });

  test('retry history ends at the requested turn in a long thread', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final thread = await store.createConversation('Synthetic thread');
    const created = '2026-03-02T09:00:00.000Z';
    await store.importCsv([
      for (var i = 0; i < 30; i++)
        BackupRow('turn', 'turn-${i.toString().padLeft(2, '0')}', created, {
          'conversation': thread,
          'input': 'Input $i',
          'reply': i == 12 || i == 14 ? null : 'Reply $i',
        }),
    ]);
    final history = await store.historyBefore(thread, created, 'turn-14');
    expect(history.map((row) => row.input), [
      for (var i = 3; i < 14; i++)
        if (i != 12) 'Input $i',
    ]);
  });

  test('conversation refresh defaults and local calendar boundaries', () {
    expect(
      SessionRefresh.setting(ChatProject.general, {}),
      SessionRefresh.never,
    );
    expect(
      SessionRefresh.setting(ChatProject.health, {}),
      SessionRefresh.daily,
    );
    expect(
      SessionRefresh.setting(ChatProject.finance, {}),
      SessionRefresh.monthly,
    );
    expect(
      SessionRefresh.setting(ChatProject.finance, {
        'chat_refresh_finance': 'weekly',
      }),
      SessionRefresh.weekly,
    );
    final time = DateTime(2026, 12, 1, 18);
    expect(SessionRefresh.daily.periodStart(time), DateTime(2026, 12, 1));
    expect(SessionRefresh.weekly.periodStart(time), DateTime(2026, 11, 30));
    expect(SessionRefresh.monthly.periodStart(time), DateTime(2026, 12, 1));
    expect(SessionRefresh.never.periodStart(time), isNull);
  });
  test(
    'records persist offline and chart distinguishes zero, partial and missing',
    () async {
      final temp = await Directory.systemTemp.createTemp('soxin-test-');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/diary.sqlite');
      final first = Store(NativeDatabase(file));
      await first.saveEntry(
        const Entry('diet-a', 'meal', '2026-09-02', {
          'slot': 'lunch',
          'note': 'Soup',
          'kcal': 0,
        }),
      );
      await first.saveEntry(
        const Entry('diet-b', 'meal', '2026-09-02', {
          'slot': 'snack',
          'note': 'Tea',
        }),
      );
      await first.saveEntry(
        const Entry('sleep', 'sleep', '2026-09-03', {
          'start': '2026-09-02T23:30:00',
          'end': '2026-09-03T07:00:00',
        }),
      );
      await first.close();
      final second = Store(NativeDatabase(file));
      addTearDown(second.close);
      final rows = await second.entries();
      final points = trendPoints(rows, 'kcal', DateTime(2026, 9, 4), 7);
      expect(points[4].value, 0);
      expect(points[4].partial, true);
      expect(points[3].value, isNull);
      expect(points[5].value, isNull);
      expect(points[5].carried, isFalse);
      expect(rows.first.sleepHours, 7.5);
    },
  );

  test(
    'profile replacement archives its old value and stale edits fail',
    () async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      await store.saveEntry(
        const Entry('profile', 'profile', '2026-09-01', {
          'field': ' City ',
          'note': 'A',
        }),
      );
      final current = (await store.entry('profile'))!;
      await store.saveEntry(
        Entry(current.id, current.kind, '2026-09-02', {
          'field': 'city',
          'note': 'B',
        }, revision: current.revision),
      );
      final rows = await store.entries(kind: 'profile');
      expect(rows.map((row) => row.fields['archived']), [false, true]);
      expect(rows.first.fields['note'], 'B');
      await expectLater(store.saveEntry(current), throwsStateError);
    },
  );

  test(
    'CSV restores records, conversations and photos with idempotent merging',
    () async {
      final source = Store(NativeDatabase.memory());
      final target = Store(NativeDatabase.memory());
      addTearDown(source.close);
      addTearDown(target.close);
      const note = 'Synthetic, "quoted"\nand multiline';
      await source.saveEntry(
        const Entry('001', 'finance', '2026-09-01', {
          'direction': 'expense',
          'currency': 'CNY',
          'category': 'Dining',
          'minor': 1250,
          'note': note,
        }),
      );
      final thread = await source.createConversation(
        'Synthetic chat',
        project: ChatProject.finance,
      );
      await source.addTurn(
        'turn',
        thread,
        'photo',
        '{}',
        photos: [
          TurnPhoto('image/png', Uint8List.fromList([1, 2, 3])),
          TurnPhoto('image/jpeg', Uint8List.fromList([4, 5, 6])),
        ],
      );
      await source.finishTurn('turn', 'reply', []);
      final csv = await source.exportCsv();
      final rows = parseBackup(csv);
      expect(await target.importCsv(rows), 5);
      expect(await target.importCsv(rows), 0);
      final transactions = await target.entries(
        kind: 'finance',
        currency: 'CNY',
      );
      expect(transactions.single.id, '001');
      expect(transactions.single.fields['note'], note);
      expect(financeTotal(transactions).net, -1250);
      expect(amountText(1250, 'CNY'), '12.50');
      expect(amountText(1250, 'JPY'), '1250');
      final photos = (await target.turn('turn'))['photos'] as List<TurnPhoto>;
      expect(photos.map((photo) => photo.mime), ['image/png', 'image/jpeg']);
      expect(photos.map((photo) => photo.bytes), [
        [1, 2, 3],
        [4, 5, 6],
      ]);
      expect((await target.turn('turn'))['project'], 'finance');
      expect(await target.exportCsv(), csv);
      await target.importCsv([
        BackupRow('conversation', 'old-thread', utcNow(), {'title': 'Legacy'}),
      ]);
      expect(
        (await target.conversations(project: ChatProject.general)).single['id'],
        'old-thread',
      );
    },
  );

  test('a failed CSV restore rolls back prior inserts', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final time = utcNow();
    await expectLater(
      store.importCsv([
        BackupRow('conversation', 'thread', time, {'title': 'Synthetic'}),
        BackupRow('turn', 'turn', time, {
          'conversation': 'missing',
          'input': 'Test',
        }),
      ]),
      throwsA(isA<Exception>()),
    );
    expect(await store.conversations(), isEmpty);
  });

  test(
    'upgrading the v0.1 database keeps existing conversations in General',
    () async {
      final db = sqlite3.openInMemory();
      db.execute('''
      CREATE TABLE records (id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, fields TEXT NOT NULL);
      CREATE TABLE conversations (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, created TEXT NOT NULL);
      CREATE TABLE turns (id TEXT PRIMARY KEY NOT NULL, conversation TEXT NOT NULL REFERENCES conversations(id),
        input TEXT NOT NULL, reply TEXT, proposals TEXT);
      CREATE TABLE photos (turn_id TEXT PRIMARY KEY NOT NULL, mime TEXT NOT NULL, bytes BLOB NOT NULL);
      INSERT INTO conversations VALUES ('legacy', 'Old chat', '2026-12-01T00:00:00Z');
      INSERT INTO turns VALUES ('message', 'legacy', 'Test', 'Saved reply', NULL);
      INSERT INTO photos VALUES ('message', 'image/png', X'010203');
      PRAGMA user_version = 1;
    ''');
      final store = Store(NativeDatabase.opened(db));
      addTearDown(store.close);
      expect(
        (await store.conversations(project: ChatProject.general)).single['id'],
        'legacy',
      );
      expect(await store.conversations(project: ChatProject.finance), isEmpty);
      expect((await store.turn('message'))['reply'], 'Saved reply');
      expect(
        ((await store.turn('message'))['photos'] as List<TurnPhoto>)
            .single
            .bytes,
        [1, 2, 3],
      );
      final thread = await store.createConversation(
        'New project',
        project: ChatProject.finance,
      );
      expect(
        (await store.conversations(project: ChatProject.finance)).single['id'],
        thread,
      );
    },
  );

  test(
    'daily water overrides legacy events and rejects a stale proposal',
    () async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      const day = '2026-12-01';
      await store.saveEntry(
        const Entry('old-water-1', 'water', day, {'ml': 150}),
      );
      await store.saveEntry(
        const Entry('old-water-2', 'water', day, {'ml': 100}),
      );
      Future<Entry> daily() async =>
          (await store.entries(kind: 'water')).single;
      expect((await daily()).fields['ml'], 250);
      final conversation = await store.createConversation('Synthetic');
      await store.addTurn('draft-water', conversation, 'Add water', '{}');
      await store.finishTurn('draft-water', 'Synthetic reply', [
        Entry(waterRecordId(day), 'water', day, {
          'ml': 350,
          'previous_ml': 250,
        }),
      ]);
      await store.changeWater(day, 250, add: true);
      await expectLater(
        store.decide('draft-water', accept: true),
        throwsStateError,
      );
      await Future.wait([
        store.changeWater(day, 150, add: true),
        store.changeWater(day, 250, add: true),
      ]);
      final result = await daily();
      expect(result.fields['ml'], 900);
      expect(result.revision, 3);
      await store.changeWater(day, 0);
      expect((await daily()).fields['ml'], 0);
      final days = parseBackup(await store.exportCsv())
          .where((row) => row.type == 'record' && row.id == waterRecordId(day));
      expect(days.single.record.fields['ml'], 0);
    },
  );

  test('BMI uses measurements by date and metabolism requires age and sex', () {
    const measurements = [
      Entry('weight-old', 'body', '2026-10-31', {
        'metric': 'weight',
        'value': 70,
      }),
      Entry('height', 'body', '2026-11-02', {'metric': 'height', 'value': 175}),
      Entry('weight-new', 'body', '2026-11-03', {
        'metric': 'weight',
        'value': 72,
      }),
    ];
    final points = trendPoints(measurements, 'bmi', DateTime(2026, 11, 4), 4);
    expect(points.first.value, isNull);
    expect(points[1].value, closeTo(22.86, 0.01));
    expect(points[2].value, closeTo(23.51, 0.01));
    expect(points[3].value, points[2].value);
    expect(points[3].carried, isTrue);
    expect(restingEnergy(70, 175, 30, 'male'), 1648.75);
    expect(restingEnergy(70, 175, null, 'male'), isNull);
  });

  test('only height and weight carry forward across a missing day', () {
    const day = '2026-11-01';
    const rows = [
      Entry('meal', 'meal', day, {'kcal': 250}),
      Entry('water', 'water', day, {'ml': 200}),
      Entry('sleep', 'sleep', day, {
        'start': '2026-10-31T23:00:00',
        'end': '2026-11-01T07:00:00',
      }),
      Entry('height', 'body', day, {'metric': 'height', 'value': 175}),
      Entry('weight', 'body', day, {'metric': 'weight', 'value': 65}),
      Entry('waist', 'body', day, {'metric': 'waist', 'value': 70}),
    ];
    for (final metric in [
      'kcal',
      'water',
      'sleep',
      'waist',
      'height',
      'weight',
    ]) {
      final points = trendPoints(rows, metric, DateTime(2026, 11, 2), 2);
      expect(points.first.value, isNotNull, reason: metric);
      final carries = metric == 'height' || metric == 'weight';
      expect(
        points.last.value,
        carries ? points.first.value : null,
        reason: metric,
      );
      expect(points.last.carried, carries, reason: metric);
    }
  });

  test('six month chart crosses years, skips empty months and keeps currencies separate', () {
    Entry row(
      String id,
      String day,
      String currency,
      String direction,
      int minor,
    ) => Entry(id, 'finance', day, {
      'currency': currency,
      'direction': direction,
      'minor': minor,
    });
    final series = financeMonths(
      [
        row('a', '2025-09-01', 'CNY', 'expense', 300),
        row('b', '2025-09-01', 'USD', 'expense', 700),
        row('c', '2026-02-01', 'CNY', 'income', 1000),
        row('d', '2026-02-28', 'CNY', 'income', 500),
      ],
      DateTime(2026, 2, 7),
      'CNY',
    );
    expect(series.map((month) => monthKey(month.month)), [
      '2025-09',
      '2025-10',
      '2025-11',
      '2025-12',
      '2026-01',
      '2026-02',
    ]);
    expect(series.first.totals?.expense, 300);
    expect(series[1].totals, isNull);
    expect(series.last.totals?.income, 1000);
  });
}
