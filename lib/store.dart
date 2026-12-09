import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'chat_project.dart';
import 'records.dart';
import 'turn_photo.dart';

String newId() => const Uuid().v4();
String utcNow() => DateTime.now().toUtc().toIso8601String();

class Store extends GeneratedDatabase {
  Store(super.executor);

  @override
  int get schemaVersion => 5;
  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
        CREATE TABLE records (
          id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, day TEXT NOT NULL,
          fields TEXT NOT NULL, revision INTEGER NOT NULL,
          created TEXT NOT NULL, updated TEXT NOT NULL
        )
      ''');
      await customStatement('CREATE INDEX records_date ON records(kind, day)');
      await customStatement('''
        CREATE UNIQUE INDEX profile_current
        ON records (json_extract(fields, '\$.field'))
        WHERE kind = 'profile' AND json_extract(fields, '\$.archived') = 0
      ''');
      await customStatement(
        'CREATE TABLE preferences (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
      );
      await customStatement(
        'CREATE TABLE conversations (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, created TEXT NOT NULL)',
      );
      await _addConversationProjects();
      await customStatement('''
        CREATE TABLE turns (
          id TEXT PRIMARY KEY NOT NULL, conversation TEXT NOT NULL REFERENCES conversations(id),
          input TEXT NOT NULL, reply TEXT, error TEXT, created TEXT NOT NULL,
          proposals TEXT, decision TEXT, settings TEXT,
          legacy_photo_count INTEGER, cost TEXT, balance TEXT
        )
      ''');
      await customStatement(
        'CREATE INDEX turns_conversation ON turns(conversation, created)',
      );
      await _createPhotos();
    },
    onUpgrade: (migrator, from, to) async {
      await transaction(() async {
        if (from < 2) await _addConversationProjects();
        if (from < 3) {
          await customStatement('ALTER TABLE photos RENAME TO single_photos');
          await _createPhotos();
          await customStatement(
            'INSERT INTO photos SELECT turn_id, 0, mime, bytes FROM single_photos',
          );
          await customStatement('DROP TABLE single_photos');
        }
        if (from < 4) {
          await customStatement('ALTER TABLE turns ADD COLUMN cost TEXT');
          await customStatement('ALTER TABLE turns ADD COLUMN balance TEXT');
        }
        if (from < 5) {
          await customStatement("""
            DELETE FROM records
            WHERE kind = 'body' AND json_extract(fields, '\$.metric') = 'thigh'
          """);
          const retired =
              "json_extract(value, '\$.kind') IS 'body' AND "
              "json_extract(value, '\$.fields.metric') IS 'thigh'";
          await customStatement('''
            UPDATE turns SET proposals = (
              SELECT json_group_array(json(value)) FROM json_each(turns.proposals)
              WHERE NOT ($retired)
            )
            WHERE EXISTS (SELECT 1 FROM json_each(turns.proposals) WHERE $retired)
          ''');
        }
      });
    },
    beforeOpen: (_) async => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<void> _createPhotos() => customStatement('''
    CREATE TABLE photos (
      turn_id TEXT NOT NULL REFERENCES turns(id), position INTEGER NOT NULL,
      mime TEXT NOT NULL, bytes BLOB NOT NULL, PRIMARY KEY (turn_id, position)
    )
  ''');

  Future<void> _addConversationProjects() async {
    await customStatement('''
      ALTER TABLE conversations ADD COLUMN project TEXT NOT NULL DEFAULT 'general'
      CHECK (project IN ('general', 'health', 'finance'))
    ''');
    await customStatement(
      'CREATE INDEX conversations_project ON conversations(project, created)',
    );
  }

  Future<Map<String, String>> preferences() async => {
    for (final row in await customSelect('SELECT * FROM preferences').get())
      row.read<String>('key'): row.read<String>('value'),
  };

  Future<void> savePreferences(Map<String, String> values) =>
      transaction(() async {
        for (final entry in values.entries) {
          await customStatement(
            'INSERT INTO preferences VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
            [entry.key, entry.value],
          );
        }
      });

  Entry _entry(QueryRow row) => Entry(
    row.read('id'),
    row.read('kind'),
    row.read('day'),
    jsonDecode(row.read('fields')) as Map<String, dynamic>,
    revision: row.read('revision'),
  );

  Future<List<Entry>> entries({
    String? kind,
    String? from,
    String? to,
    int? limit,
    String? currency,
    String? category,
    String? metric,
    bool currentProfile = false,
  }) async {
    final clauses = <String>[
      if (kind != null) 'kind = ?',
      if (from != null)
        kind == 'period' ? "json_extract(fields, '\$.end') >= ?" : 'day >= ?',
      if (to != null) 'day <= ?',
      if (currency != null) "json_extract(fields, '\$.currency') = ?",
      if (category != null) "json_extract(fields, '\$.category') = ?",
      if (metric != null) "json_extract(fields, '\$.metric') = ?",
      if (currentProfile) "json_extract(fields, '\$.archived') = 0",
    ];
    final includeWater = kind == null || kind == 'water';
    return (await customSelect(
      '${includeWater ? _dailyWaterView : ''} '
      'SELECT * FROM ${includeWater ? 'daily_records' : 'records'} '
      '${clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}'} '
      'ORDER BY day DESC, updated DESC, id ${limit == null ? '' : 'LIMIT ?'}',
      variables: [
        if (kind != null) Variable(kind),
        if (from != null) Variable(from),
        if (to != null) Variable(to),
        if (currency != null) Variable(currency),
        if (category != null) Variable(category),
        if (metric != null) Variable(metric),
        if (limit != null) Variable(limit),
      ],
    ).get()).map(_entry).toList();
  }

  static const _dailyWaterView = '''
    WITH daily_records AS (
      SELECT * FROM records WHERE kind != 'water'
      UNION ALL
      SELECT 'water-total:' || day, 'water', day,
        json_object('ml', coalesce(
          max(CASE WHEN id = 'water-total:' || day THEN json_extract(fields, '\$.ml') END),
          sum(json_extract(fields, '\$.ml'))
        ), 'note', ''),
        coalesce(max(CASE WHEN id = 'water-total:' || day THEN revision END), 0),
        min(created), max(updated)
      FROM records WHERE kind = 'water' GROUP BY day
    )
  ''';

  Future<void> changeWater(String day, num ml, {bool add = false}) =>
      transaction(() async {
        final current = (await entries(
          kind: 'water',
          from: day,
          to: day,
        )).firstOrNull;
        final total = add ? (current?.fields['ml'] as num? ?? 0) + ml : ml;
        await _saveEntry(
          Entry(waterRecordId(day), 'water', day, {
            'ml': total,
          }, revision: current?.revision ?? 0).validated(),
        );
      });

  Future<String?> firstHealthTrendDay() async => (await customSelect(
    "SELECT MIN(day) AS day FROM records WHERE kind IN ('meal', 'water', 'sleep', 'body')",
  ).getSingle()).readNullable<String>('day');

  Future<List<Entry>> periodsOn(String day) async => (await customSelect(
    "SELECT * FROM records WHERE kind = 'period' AND day <= ? AND json_extract(fields, '\$.end') >= ? ORDER BY day",
    variables: [Variable(day), Variable(day)],
  ).get()).map(_entry).toList();

  Future<Entry?> entry(String id) async {
    final row = await customSelect(
      'SELECT * FROM records WHERE id = ?',
      variables: [Variable(id)],
    ).getSingleOrNull();
    return row == null ? null : _entry(row);
  }

  Future<void> saveEntry(Entry draft) =>
      transaction(() => _saveEntry(draft.validated()));

  Future<void> _saveEntry(Entry value, {bool fromProposal = false}) async {
    if (value.kind == 'water' && value.fields['previous_ml'] != null) {
      final current = (await entries(
        kind: 'water',
        from: value.day,
        to: value.day,
      )).firstOrNull;
      if ((current?.fields['ml'] ?? 0) != value.fields['previous_ml']) {
        throw StateError('当天饮水量已变更，请重新请求修改');
      }
      value = Entry(value.id, value.kind, value.day, {
        'ml': value.fields['ml'],
        'note': '',
      }, revision: value.revision);
    }
    final existing = await entry(value.id);
    if ((existing?.revision ?? 0) != value.revision ||
        (existing != null && existing.kind != value.kind)) {
      throw StateError('记录已变更，请刷新后再试');
    }
    final now = utcNow();
    if (value.kind == 'profile' && value.fields['archived'] == false) {
      if (existing != null &&
          existing.fields['field'] != value.fields['field']) {
        throw StateError('请选择一个新的字段来保存');
      }
      if (fromProposal && existing == null) {
        final current = await customSelect(
          "SELECT id FROM records WHERE kind='profile' AND json_extract(fields, '\$.archived')=0 "
          "AND json_extract(fields, '\$.field')=?",
          variables: [Variable(value.fields['field'] as String)],
        ).getSingleOrNull();
        if (current != null) throw StateError('当前资料已变更，请重新请求修改');
      }
      await customStatement(
        '''
        UPDATE records
        SET fields = json_set(fields, '\$.archived', json('true')),
            revision = revision + 1, updated = ?
        WHERE kind = 'profile' AND json_extract(fields, '\$.field') = ?
          AND json_extract(fields, '\$.archived') = 0
      ''',
        [now, value.fields['field']],
      );
      if (existing != null) {
        value = Entry(newId(), value.kind, value.day, value.fields);
      }
    }
    if (existing == null || existing.id != value.id) {
      await customStatement(
        'INSERT INTO records VALUES (?, ?, ?, ?, 1, ?, ?)',
        [value.id, value.kind, value.day, jsonEncode(value.fields), now, now],
      );
    } else {
      await customStatement(
        'UPDATE records SET day = ?, fields = ?, updated = ?, revision = revision + 1 WHERE id = ?',
        [value.day, jsonEncode(value.fields), now, value.id],
      );
    }
  }

  Future<void> deleteEntry(Entry value) async {
    final count = await customUpdate(
      'DELETE FROM records WHERE id = ? AND revision = ?',
      variables: [Variable(value.id), Variable(value.revision)],
    );
    if (count == 0) throw StateError('记录已变更，请刷新后再试');
  }

  Future<List<Map<String, dynamic>>> conversations({
    ChatProject? project,
  }) async => (await customSelect(
    'SELECT * FROM conversations ${project == null ? '' : 'WHERE project = ? '}'
    'ORDER BY created DESC, id',
    variables: [if (project != null) Variable(project.name)],
  ).get()).map((row) => row.data).toList();

  Future<String> createConversation(
    String title, {
    ChatProject project = ChatProject.general,
  }) async {
    final id = newId();
    await customStatement(
      'INSERT INTO conversations (id, title, created, project) VALUES (?, ?, ?, ?)',
      [id, title, utcNow(), project.name],
    );
    return id;
  }

  Future<List<Map<String, dynamic>>> turns(
    String conversation, {
    int? limit,
    bool photoCount = false,
  }) async {
    final rows = await customSelect(
      '''
      SELECT turns.* ${photoCount ? ', (SELECT count(*) FROM photos WHERE turn_id = turns.id) AS photo_count' : ''}
      FROM turns WHERE conversation = ?
      ORDER BY created DESC, id DESC ${limit == null ? '' : 'LIMIT ?'}
    ''',
      variables: [Variable(conversation), if (limit != null) Variable(limit)],
    ).get();
    return rows.reversed.map((row) => row.data).toList();
  }

  Future<List<({String input, String reply})>> historyBefore(
    String conversation,
    String created,
    String id,
  ) async {
    final rows = await customSelect(
      '''
      SELECT input, reply FROM turns
      WHERE conversation = ? AND (created, id) < (?, ?) AND reply IS NOT NULL
      ORDER BY created DESC, id DESC LIMIT 10
      ''',
      variables: [Variable(conversation), Variable(created), Variable(id)],
    ).get();
    return [
      for (final row in rows.reversed)
        (input: row.read<String>('input'), reply: row.read<String>('reply')),
    ];
  }

  Future<Map<String, dynamic>> turn(String id, {bool photos = true}) async {
    final row = await customSelect(
      '''
      SELECT turns.*, conversations.project
      FROM turns JOIN conversations ON conversations.id = turns.conversation
      WHERE turns.id = ?
    ''',
      variables: [Variable(id)],
    ).getSingle();
    return {...row.data, if (photos) 'photos': await turnPhotos(id)};
  }

  Future<List<TurnPhoto>> turnPhotos(String id) async => [
    for (final row in await customSelect(
      'SELECT mime, bytes FROM photos WHERE turn_id = ? ORDER BY position',
      variables: [Variable(id)],
    ).get())
      TurnPhoto(row.read('mime'), row.read('bytes')),
  ];

  Future<void> addTurn(
    String id,
    String conversation,
    String input,
    String settings, {
    List<TurnPhoto> photos = const [],
  }) => transaction(() async {
    if (photos.length > maxTurnPhotos) {
      throw const FormatException('最多发送 8 张照片');
    }
    await customStatement(
      'INSERT INTO turns (id, conversation, input, created, settings) VALUES (?, ?, ?, ?, ?)',
      [id, conversation, input, utcNow(), settings],
    );
    for (final (position, photo) in photos.indexed) {
      photo.validate();
      await customStatement('INSERT INTO photos VALUES (?, ?, ?, ?)', [
        id,
        position,
        photo.mime,
        photo.bytes,
      ]);
    }
  });

  Future<void> changeTurnSettings(String id, Map<String, String> settings) =>
      customStatement(
        'UPDATE turns SET settings = ? WHERE id = ? AND reply IS NULL',
        [jsonEncode(settings), id],
      );

  Future<void> finishTurn(
    String id,
    String reply,
    List<Entry> proposals, {
    String? cost,
    String? warning,
  }) => customStatement(
    'UPDATE turns SET reply = ?, error = ?, proposals = ?, cost = ? WHERE id = ? AND reply IS NULL',
    [
      reply,
      warning,
      jsonEncode(proposals.map((entry) => entry.toJson()).toList()),
      cost,
      id,
    ],
  );

  Future<void> failTurn(String id, String error, {String? cost}) =>
      customStatement(
        'UPDATE turns SET error = ?, cost = ? WHERE id = ? AND reply IS NULL',
        [error, cost, id],
      );

  Future<void> saveReplyBalance(String id, String balance) => customStatement(
    'UPDATE turns SET balance = ? WHERE id = ? AND reply IS NOT NULL',
    [balance, id],
  );

  List<Entry> pendingProposals(Map<String, dynamic> turn) => [
    for (final item in jsonDecode(turn['proposals'] as String? ?? '[]') as List)
      Entry(
        item['id'],
        item['kind'],
        item['day'],
        Map<String, dynamic>.from(item['fields']),
        revision: item['revision'] as int,
      ).validated(),
  ];

  Future<void> decide(String id, {required bool accept}) =>
      transaction(() async {
        final row = await turn(id, photos: false);
        if (row['decision'] != null || row['reply'] == null) return;
        if (accept) {
          for (final value in pendingProposals(row)) {
            await _saveEntry(value, fromProposal: true);
          }
        }
        await customStatement('UPDATE turns SET decision = ? WHERE id = ?', [
          accept ? 'accepted' : 'dismissed',
          id,
        ]);
      });
}
