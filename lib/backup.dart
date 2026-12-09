import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:drift/drift.dart';

import 'chat_project.dart';
import 'records.dart';
import 'store.dart';
import 'turn_photo.dart';

const _header = ['soxin_csv_v1', 'id', 'date', 'data_json'];
const _collections = ['record', 'conversation', 'turn', 'photo'];
const maxBackupBytes = 100 * 1024 * 1024;

class BackupRow {
  const BackupRow(this.type, this.id, this.date, this.data);
  final String type;
  final String id;
  final String date;
  final Map<String, dynamic> data;

  int get photoPosition => data['position'] as int? ?? 0;

  bool get isRetiredMeasurement =>
      type == 'record' &&
      data['kind'] == 'body' &&
      data['fields'] is Map &&
      data['fields']['metric'] == 'thigh';

  Entry get record => Entry(
    id,
    data['kind'],
    date,
    Map<String, dynamic>.from(data['fields']),
    revision: data['revision'] as int,
  ).validated();

  void validate() {
    if (!_collections.contains(type) || !validId(id)) {
      throw const FormatException('未知集合或 ID 无效');
    }
    if (type != 'record' &&
        type != 'photo' &&
        DateTime.tryParse(date) == null) {
      throw const FormatException('消息日期无效');
    }
    switch (type) {
      case 'record':
        if (record.revision < 1 ||
            DateTime.tryParse(data['created'] as String) == null ||
            DateTime.tryParse(data['updated'] as String) == null) {
          throw const FormatException('记录版本或时间无效');
        }
      case 'conversation':
        if (data['title'] is! String ||
            (data['title'] as String).trim().isEmpty ||
            (data['title'] as String).length > 200 ||
            (data.containsKey('project') &&
                ChatProject.parse(data['project']) == null)) {
          throw const FormatException('会话标题无效');
        }
      case 'turn':
        final decision = data['decision'];
        if (data['input'] is! String ||
            data['conversation'] is! String ||
            (data['reply'] != null && data['reply'] is! String) ||
            (data['cost'] != null &&
                (data['cost'] is! String ||
                    (data['cost'] as String).length > 240)) ||
            (data['legacy_photo_count'] != null &&
                (data['legacy_photo_count'] is! int ||
                    (data['legacy_photo_count'] as int) < 0)) ||
            (decision != null &&
                !['accepted', 'dismissed'].contains(decision))) {
          throw const FormatException('会话记录无效');
        }
      case 'photo':
        final encoded = data['bytes'] as String;
        if (photoPosition < 0 ||
            photoPosition >= maxTurnPhotos ||
            encoded.length > ((maxPhotoBytes + 2) ~/ 3) * 4) {
          throw const FormatException('照片格式或大小无效');
        }
        TurnPhoto(data['mime'], base64Decode(encoded)).validate();
    }
  }
}

List<BackupRow> parseBackup(String source) {
  final clean = source.startsWith('\uFEFF') ? source.substring(1) : source;
  final cells = const CsvToListConverter(
    shouldParseNumbers: false,
    allowInvalid: false,
  ).convert(clean, eol: _lineEnding(clean));
  if (cells.isEmpty ||
      cells.first.length != _header.length ||
      !_header.indexed.every((entry) => cells.first[entry.$1] == entry.$2)) {
    throw const FormatException('请选择 SoXin v1 CSV 文件');
  }
  final rows = <BackupRow>[];
  final keys = <(String, String, int)>{};
  for (var index = 1; index < cells.length; index++) {
    final row = cells[index];
    try {
      if (row.length != 4) throw const FormatException();
      final item = BackupRow(
        row[0] as String,
        row[1] as String,
        row[2] as String,
        jsonDecode(row[3] as String) as Map<String, dynamic>,
      );
      if (item.isRetiredMeasurement) continue;
      item.validate();
      final position = item.type == 'photo' ? item.photoPosition : 0;
      if (!keys.add((item.type, item.id, position))) {
        throw const FormatException();
      }
      rows.add(item);
    } on Object {
      throw FormatException('CSV 第 ${index + 1} 行无效或 ID 重复');
    }
  }
  return rows;
}

String _lineEnding(String text) {
  final index = text.indexOf('\n');
  return index > 0 && text[index - 1] == '\r' ? '\r\n' : '\n';
}

extension CsvBackup on Store {
  Future<String> exportCsv() => transaction(() async {
    final rows = <List<Object?>>[_header];
    for (final row in await customSelect(
      'SELECT * FROM records ORDER BY id',
    ).get()) {
      rows.add([
        'record',
        row.read<String>('id'),
        row.read<String>('day'),
        jsonEncode({
          'kind': row.read<String>('kind'),
          'fields': jsonDecode(row.read<String>('fields')),
          'revision': row.read<int>('revision'),
          'created': row.read<String>('created'),
          'updated': row.read<String>('updated'),
        }),
      ]);
    }
    for (final row in await conversations()) {
      rows.add([
        'conversation',
        row['id'],
        row['created'],
        jsonEncode({'title': row['title'], 'project': row['project']}),
      ]);
    }
    for (final row in await customSelect(
      'SELECT * FROM turns ORDER BY created, id',
    ).get()) {
      rows.add([
        'turn',
        row.read<String>('id'),
        row.read<String>('created'),
        jsonEncode({
          'conversation': row.read<String>('conversation'),
          'input': row.read<String>('input'),
          'reply': row.readNullable<String>('reply'),
          'cost': ?row.readNullable<String>('cost'),
          'decision': row.readNullable<String>('decision'),
          'legacy_photo_count': ?row.readNullable<int>('legacy_photo_count'),
        }),
      ]);
    }
    for (final row in await customSelect(
      'SELECT * FROM photos ORDER BY turn_id, position',
    ).get()) {
      rows.add([
        'photo',
        row.read<String>('turn_id'),
        '',
        jsonEncode({
          'mime': row.read<String>('mime'),
          'bytes': base64Encode(row.read('bytes')),
          if (row.read<int>('position') > 0)
            'position': row.read<int>('position'),
        }),
      ]);
    }
    return '\uFEFF${const ListToCsvConverter().convert(rows)}';
  });

  Future<int> importCsv(List<BackupRow> rows) => transaction(() async {
    var inserted = 0;
    for (final type in _collections) {
      for (final row in rows.where((row) => row.type == type)) {
        if (row.isRetiredMeasurement) continue;
        row.validate();
        final table = switch (type) {
          'record' => 'records',
          'conversation' => 'conversations',
          'turn' => 'turns',
          _ => 'photos',
        };
        final photo = type == 'photo';
        if (await customSelect(
              'SELECT 1 FROM $table WHERE ${photo ? 'turn_id = ? AND position = ?' : 'id = ?'}',
              variables: [
                Variable(row.id),
                if (photo) Variable(row.photoPosition),
              ],
            ).getSingleOrNull() !=
            null) {
          continue;
        }
        switch (type) {
          case 'record':
            var record = row.record;
            if (record.kind == 'profile' &&
                record.fields['archived'] == false) {
              final current = await customSelect(
                "SELECT id FROM records WHERE kind='profile' AND json_extract(fields, '\$.archived')=0 "
                "AND json_extract(fields, '\$.field')=?",
                variables: [Variable(record.fields['field'] as String)],
              ).getSingleOrNull();
              if (current != null) {
                record = Entry(record.id, record.kind, record.day, {
                  ...record.fields,
                  'archived': true,
                }, revision: record.revision);
              }
            }
            await customStatement(
              'INSERT INTO records VALUES (?, ?, ?, ?, ?, ?, ?)',
              [
                record.id,
                record.kind,
                record.day,
                jsonEncode(record.fields),
                record.revision,
                row.data['created'],
                row.data['updated'],
              ],
            );
          case 'conversation':
            await customStatement(
              'INSERT INTO conversations (id, title, created, project) VALUES (?, ?, ?, ?)',
              [
                row.id,
                row.data['title'],
                row.date,
                row.data['project'] ?? ChatProject.general.name,
              ],
            );
          case 'turn':
            await customStatement(
              'INSERT INTO turns (id, conversation, input, reply, decision, created, legacy_photo_count, cost) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
              [
                row.id,
                row.data['conversation'],
                row.data['input'],
                row.data['reply'],
                row.data['decision'],
                row.date,
                row.data['legacy_photo_count'],
                row.data['cost'],
              ],
            );
          case 'photo':
            await customStatement('INSERT INTO photos VALUES (?, ?, ?, ?)', [
              row.id,
              row.photoPosition,
              row.data['mime'],
              base64Decode(row.data['bytes']),
            ]);
        }
        inserted++;
      }
    }
    return inserted;
  });
}
