import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soxin/backup.dart';
import 'package:soxin/finance.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';

void main() {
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
      expect(points[5].value, isNull);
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
      final thread = await source.createConversation('Synthetic chat');
      await source.addTurn(
        'turn',
        thread,
        'photo',
        '{}',
        photo: Uint8List.fromList([1, 2, 3]),
        mime: 'image/png',
      );
      await source.finishTurn('turn', 'reply', []);
      final csv = await source.exportCsv();
      final rows = parseBackup(csv);
      expect(await target.importCsv(rows), 4);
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
      expect((await target.turn('turn'))['photo'], [1, 2, 3]);
      expect(await target.exportCsv(), csv);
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
}
