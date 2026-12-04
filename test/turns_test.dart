import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soxin/chat_project.dart';
import 'package:soxin/models.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';
import 'package:soxin/turns.dart';

class FixtureModels implements ModelProvider {
  final models = <String>[];
  final requests = <({String instructions, ModelMessage input})>[];
  bool offline = false;
  bool sawPhoto = false;
  bool recalled = false;

  @override
  Future<String> complete(
    String model,
    String instructions,
    List<ModelMessage> messages, {
    bool json = false,
  }) async {
    if (offline) throw StateError('Offline');
    models.add(model);
    requests.add((instructions: instructions, input: messages.last));
    if (instructions.startsWith('Plan')) {
      if (!messages.last.text.contains('recall')) return '{"queries":[]}';
      final today = dayKey(DateTime.now());
      return jsonEncode({
        'queries': [
          {'kind': 'meal', 'from': today, 'to': today},
        ],
      });
    }
    if (instructions.startsWith('Extract')) {
      if (messages.last.image == null) return '{"proposals":[]}';
      final today = dayKey(DateTime.now());
      return jsonEncode({
        'proposals': [
          {
            'kind': 'meal',
            'day': today,
            'fields': {
              'slot': 'dinner',
              'note': 'Synthetic soup',
              'kcal': 80,
              'estimated': true,
            },
          },
        ],
      });
    }
    sawPhoto =
        sawPhoto ||
        messages.last.image?.startsWith('data:image/png;base64,') == true;
    recalled = recalled || instructions.contains('Synthetic soup');
    return 'Fixture reply';
  }
}

class FinanceFixture implements ModelProvider {
  final prompts = <String>[];
  final today = dayKey(DateTime.now());

  @override
  Future<String> complete(
    String model,
    String instructions,
    List<ModelMessage> messages, {
    bool json = false,
  }) async {
    prompts.add(instructions);
    if (instructions.startsWith('Plan')) {
      return jsonEncode({
        'queries': [
          {'kind': 'finance', 'from': today, 'to': today, 'currency': 'CNY'},
          {'kind': 'water', 'from': today, 'to': today},
        ],
      });
    }
    if (instructions.startsWith('Extract')) {
      return jsonEncode({
        'proposals': [
          {
            'kind': 'finance',
            'id': 'fixture-bill',
            'day': today,
            'fields': {'minor': 2000},
          },
          {
            'kind': 'water',
            'day': today,
            'fields': {'ml': 123},
          },
        ],
      });
    }
    return 'Fixture reply';
  }
}

void main() {
  test('Finance applies AI edits only after confirmation and filters other domains', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final fixture = FinanceFixture();
    await store.savePreferences({'read_finance': 'true'});
    await store.saveEntry(
      Entry('fixture-water', 'water', fixture.today, {
        'ml': 333,
        'note': 'Private health fixture',
      }),
    );
    await store.saveEntry(
      Entry('fixture-bill', 'finance', fixture.today, {
        'currency': 'CNY',
        'direction': 'expense',
        'category': 'Food',
        'minor': 1250,
        'legacy_details': [
          {'label': 'Legacy component', 'amountMinor': 500},
        ],
      }),
    );
    final thread = await store.createConversation(
      'Finance fixture',
      project: ChatProject.finance,
    );
    await store.addTurn('finance-turn', thread, 'Correct the bill', '{}');
    await Turns(store, (_) async => fixture).run('finance-turn');
    expect(fixture.prompts.join(), contains('fixture-bill'));
    expect(fixture.prompts.join(), isNot(contains('Private health fixture')));
    expect(fixture.prompts.join(), isNot(contains('Legacy component')));
    final turn = await store.turn('finance-turn');
    expect(store.pendingProposals(turn).single.kind, 'finance');
    expect((await store.entry('fixture-bill'))!.fields['minor'], 1250);
    await store.decide('finance-turn', accept: true);
    await store.decide('finance-turn', accept: true);
    final changed = (await store.entry('fixture-bill'))!;
    expect(changed.fields['minor'], 2000);
    expect(changed.fields['legacy_details'], hasLength(1));
    expect(changed.revision, 2);
    expect(await store.entries(kind: 'water'), hasLength(1));
  });

  test('photo retry, confirmation and new conversation recall', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final fixture = FixtureModels()..offline = true;
    final coordinator = Turns(store, (_) async => fixture);
    final first = await store.createConversation('Synthetic');
    final settings = jsonEncode({
      ...const ModelSettings.defaults().values,
      'chat_model': 'chat-fixture',
      'memory_model': 'memory-fixture',
    });
    await store.addTurn(
      'meal',
      first,
      'Record this',
      settings,
      photo: Uint8List.fromList([1, 2, 3]),
      mime: 'image/png',
    );
    await coordinator.run('meal');
    expect((await store.turn('meal'))['error'], 'Offline');
    fixture.offline = false;
    await coordinator.run('meal');
    expect(fixture.models, [
      'memory-fixture',
      'chat-fixture',
      'memory-fixture',
    ]);
    expect(fixture.sawPhoto, true);
    expect(await store.entries(), isEmpty);
    await store.decide('meal', accept: true);
    await store.decide('meal', accept: true);
    await coordinator.run('meal');
    expect(await store.entries(), hasLength(1));

    final second = await store.createConversation('Recall');
    await store.addTurn('recall', second, 'recall the meal', settings);
    await coordinator.run('recall');
    expect((await store.turn('recall'))['reply'], 'Fixture reply');
    expect(fixture.recalled, true);
  });

  test(
    'uses the saved personality only for chat, including on retry',
    () async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      final fixture = FixtureModels();
      final coordinator = Turns(store, (_) async => fixture);
      final conversation = await store.createConversation(
        'Personality fixture',
        project: ChatProject.health,
      );

      Future<void> expectPersonality(String id, String? description) async {
        fixture.requests.clear();
        await coordinator.run(id);
        expect((await store.turn(id))['reply'], 'Fixture reply');
        expect(fixture.requests, hasLength(3));
        final chat = fixture.requests[1];
        expect(chat.instructions, contains(ChatProject.health.instructions));
        expect(chat.input.text, 'How did I sleep?');
        if (description == null) {
          expect(chat.instructions, isNot(contains('人格偏好')));
        } else {
          expect(chat.instructions, contains(description));
          expect(
            fixture.requests[0].instructions,
            isNot(contains(description)),
          );
          expect(
            fixture.requests[2].instructions,
            isNot(contains(description)),
          );
        }
      }

      const first = 'Use a calm tone.\nCall me River.';
      await store.savePreferences({'chat_personality': first});
      await store.addTurn('saved', conversation, 'How did I sleep?', '{}');
      await expectPersonality('saved', first);

      await store.addTurn('retry', conversation, 'How did I sleep?', '{}');
      fixture.offline = true;
      await coordinator.run('retry');
      expect((await store.turn('retry'))['error'], 'Offline');
      const updated = 'Call me Lake.';
      await store.savePreferences({'chat_personality': updated});
      fixture.offline = false;
      await expectPersonality('retry', updated);
      expect(fixture.requests[1].instructions, isNot(contains(first)));

      await store.savePreferences({'chat_personality': ''});
      await store.addTurn('cleared', conversation, 'How did I sleep?', '{}');
      await expectPersonality('cleared', null);
      expect(fixture.requests[1].instructions, isNot(contains(updated)));
    },
  );

  test(
    'model proposal rechecks the revision before applying the batch',
    () async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      const value = Entry('water', 'water', '2026-10-01', {'ml': 200});
      await store.saveEntry(value);
      final first = await store.createConversation('Synthetic');
      await store.addTurn('draft', first, 'Update water', '{}');
      await store.finishTurn('draft', 'Suggested edit', [
        const Entry('water', 'water', '2026-10-01', {'ml': 300}, revision: 1),
      ]);
      await store.saveEntry(
        const Entry('water', 'water', '2026-10-01', {'ml': 250}, revision: 1),
      );
      await expectLater(store.decide('draft', accept: true), throwsStateError);
      expect((await store.entry('water'))!.fields['ml'], 250);
      expect((await store.turn('draft'))['decision'], isNull);
    },
  );

  test(
    'provider uses the configured HTTPS protocol and encodes image input',
    () async {
      for (final settings in [
        const ModelSettings.defaults(),
        const ModelSettings(
          ApiKind.compatible,
          'https://api.example.test/v1',
          'example',
          'memory',
          true,
        ),
      ]) {
        final isDeepSeek = settings.kind == ApiKind.deepseek;
        final client = MockClient((request) async {
          expect(
            request.url.path,
            isDeepSeek ? '/responses' : '/v1/chat/completions',
          );
          expect(request.headers['Authorization'], 'Bearer fixture');
          expect(request.followRedirects, false);
          final body = jsonDecode(request.body);
          expect(body['model'], settings.chatModel);
          final messages = body[isDeepSeek ? 'input' : 'messages'] as List;
          expect(
            isDeepSeek ? body['instructions'] : messages.first['content'],
            'fixture',
          );
          expect(
            messages.last['content'][1]['type'],
            isDeepSeek ? 'input_image' : 'image_url',
          );
          return http.Response(
            jsonEncode(
              isDeepSeek
                  ? {
                      'status': 'completed',
                      'output': [
                        {
                          'type': 'message',
                          'content': [
                            {'type': 'output_text', 'text': 'OK'},
                          ],
                        },
                      ],
                    }
                  : {
                      'choices': [
                        {
                          'message': {'content': 'OK'},
                        },
                      ],
                    },
            ),
            200,
          );
        });
        final output = await ModelApi(settings, 'fixture', client: client)
            .complete(settings.chatModel, 'fixture', [
              (role: 'user', text: 'Test', image: 'data:image/png;base64,AQID'),
            ]);
        expect(output, 'OK');
      }
    },
  );
}
