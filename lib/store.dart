import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'chat_project.dart';
import 'records.dart';

String newId() => const Uuid().v4();
String utcNow() => DateTime.now().toUtc().toIso8601String();

class Store extends GeneratedDatabase {
  Store(super.executor);

  @override
  int get schemaVersion => 2;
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
          legacy_photo_count INTEGER
        )
      ''');
      await customStatement(
        'CREATE INDEX turns_conversation ON turns(conversation, created)',
      );
      await customStatement('''
        CREATE TABLE photos (turn_id TEXT PRIMARY KEY NOT NULL REFERENCES turns(id),
          mime TEXT NOT NULL, bytes BLOB NOT NULL)
      ''');
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) await transaction(_addConversationProjects);
    },
    beforeOpen: (_) async => customStatement('PRAGMA foreign_keys = ON'),
  );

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
    return (await customSelect(
      'SELECT * FROM records ${clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}'} '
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
    bool photos = true,
  }) async {
    final rows = await customSelect(
      '''
      SELECT turns.* ${photos ? ', photos.mime AS mime, photos.bytes AS photo' : ''}
      FROM turns ${photos ? 'LEFT JOIN photos ON photos.turn_id = turns.id' : ''} WHERE conversation = ?
      ORDER BY created DESC, id DESC ${limit == null ? '' : 'LIMIT ?'}
    ''',
      variables: [Variable(conversation), if (limit != null) Variable(limit)],
    ).get();
    return rows.reversed.map((row) => row.data).toList();
  }

  Future<Map<String, dynamic>> turn(String id) async => (await customSelect(
    '''
    SELECT turns.*, conversations.project, photos.mime AS mime, photos.bytes AS photo
    FROM turns JOIN conversations ON conversations.id = turns.conversation
    LEFT JOIN photos ON photos.turn_id = turns.id WHERE turns.id = ?
  ''',
    variables: [Variable(id)],
  ).getSingle()).data;

  Future<void> addTurn(
    String id,
    String conversation,
    String input,
    String settings, {
    Uint8List? photo,
    String? mime,
  }) => transaction(() async {
    await customStatement(
      'INSERT INTO turns (id, conversation, input, created, settings) VALUES (?, ?, ?, ?, ?)',
      [id, conversation, input, utcNow(), settings],
    );
    if (photo != null) {
      await customStatement('INSERT INTO photos VALUES (?, ?, ?)', [
        id,
        mime,
        photo,
      ]);
    }
  });

  Future<void> changeTurnSettings(String id, Map<String, String> settings) =>
      customStatement(
        'UPDATE turns SET settings = ? WHERE id = ? AND reply IS NULL',
        [jsonEncode(settings), id],
      );

  Future<void> finishTurn(String id, String reply, List<Entry> proposals) =>
      customStatement(
        'UPDATE turns SET reply = ?, error = NULL, proposals = ? WHERE id = ? AND reply IS NULL',
        [
          reply,
          jsonEncode(proposals.map((entry) => entry.toJson()).toList()),
          id,
        ],
      );

  Future<void> failTurn(String id, String error) => customStatement(
    'UPDATE turns SET error = ? WHERE id = ? AND reply IS NULL',
    [error, id],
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
        final row = await turn(id);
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
