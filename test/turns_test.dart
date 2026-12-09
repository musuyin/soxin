import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soxin/chat_project.dart';
import 'package:soxin/model_usage.dart';
import 'package:soxin/models.dart';
import 'package:soxin/records.dart';
import 'package:soxin/store.dart';
import 'package:soxin/turn_photo.dart';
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
    void Function(ModelRequestStage)? onStage,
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
      if (messages.last.images.isEmpty) return '{"proposals":[]}';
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
              'carbs_g': 9,
              'fat_g': 2,
              'protein_g': 6,
            },
          },
        ],
      });
    }
    sawPhoto =
        sawPhoto ||
        messages.last.images.length == 2 &&
            messages.last.images.first.startsWith('data:image/png;base64,');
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
    void Function(ModelRequestStage)? onStage,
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
  TestWidgetsFlutterBinding.ensureInitialized();

  test('converts OpenRouter costs and saved USD summaries to yuan', () {
    final usage = ModelUsage.read(
      {'cost': 0.01, 'total_tokens': 42},
      deepseek: false,
      openRouter: true,
      model: 'fixture',
    );
    expect(turnCost([usage], retry: false), '本轮开销 · 估算 ￥0.0666 · 42 tokens');
    expect(
      displayTurnCost('本次重试开销 · 已知部分 估算 USD <0.000001–0.01 · 42 tokens'),
      '本次重试开销 · 已知部分 估算 <￥0.000007–￥0.0666 · 42 tokens',
    );
  });

  test(
    'one DeepSeek turn totals three requests and saves the balance snapshot',
    () async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      final requests = <String>[];
      final api = ModelApi(
        const ModelSettings.defaults(),
        'fixture',
        client: MockClient((request) async {
          requests.add(request.url.path);
          if (request.method == 'GET') {
            return http.Response(
              '{"balance_infos":[{"currency":"CNY","total_balance":"10.50"}]}',
              200,
            );
          }
          final instructions =
              jsonDecode(request.body)['instructions'] as String;
          final response = switch (instructions) {
            _ when instructions.startsWith('Plan') => '{"queries":[]}',
            _ when instructions.startsWith('Extract') => '{"proposals":[]}',
            _ => 'Synthetic reply',
          };
          return http.Response(
            jsonEncode({
              'output': [
                {
                  'type': 'message',
                  'content': [
                    {'type': 'output_text', 'text': response},
                  ],
                },
              ],
              'usage': {
                'input_tokens': 200,
                'input_tokens_details': {'cached_tokens': 100},
                'output_tokens': 100,
              },
            }),
            200,
          );
        }),
      );
      final conversation = await store.createConversation('Synthetic');
      await store.addTurn('billed-turn', conversation, 'Example', '{}');
      await Turns(store, (_) async => api).run('billed-turn');
      final turn = await store.turn('billed-turn');
      expect(turn['cost'], '本轮开销 · 估算 ￥0.001506–￥0.003012 · 900 tokens');
      expect(turn['balance'], 'CNY 10.50');
      expect(requests, [
        '/responses',
        '/responses',
        '/responses',
        '/user/balance',
      ]);
    },
  );
  test(
    'keeps a truncated billed reply and reports extraction failure separately',
    () async {
      final store = Store(NativeDatabase.memory());
      addTearDown(store.close);
      final thread = await store.createConversation('Synthetic');
      await store.addTurn('partial', thread, 'Example', '{}');
      var calls = 0;
      final api = ModelApi(
        const ModelSettings.defaults(),
        'secret-for-test',
        client: MockClient((request) async {
          if (request.method == 'GET') return http.Response('{}', 200);
          calls++;
          final body = jsonDecode(request.body);
          final planner = body['instructions'].startsWith('Plan') as bool;
          if (body['instructions'].startsWith('Extract')) {
            return http.Response(
              'upstream error\nref=abc secret-for-test',
              502,
              headers: {'x-request-id': 'sample-id'},
            );
          }
          if (planner) expect(body['reasoning']['effort'], 'none');
          return http.Response(
            jsonEncode({
              'status': planner ? 'completed' : 'incomplete',
              if (!planner)
                'incomplete_details': {'reason': 'max_output_tokens'},
              'output': [
                {
                  'type': 'message',
                  'content': [
                    {
                      'type': 'output_text',
                      'text': planner
                          ? '{"queries":[]}'
                          : 'Synthetic partial answer',
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );
      final coordinator = Turns(store, (_) async => api);
      await coordinator.run('partial');
      await coordinator.run('partial', retry: true);
      final turn = await store.turn('partial');
      expect(calls, 3);
      expect(turn['reply'], 'Synthetic partial answer\n\n（回复已达模型输出上限。）');
      expect(turn['error'], contains('记录提取失败'));
      expect(turn['error'], contains('HTTP 502 · 请求 ID sample-id'));
      expect(turn['error'], contains('upstream error\nref=abc [密钥已隐藏]'));
      expect(turn['error'], isNot(contains('secret-for-test')));
    },
  );

  for (final repeatBlank in [false, true]) {
    test(
      'blank DeepSeek planner retries once (repeatBlank=$repeatBlank)',
      () async {
        final store = Store(NativeDatabase.memory());
        addTearDown(store.close);
        final thread = await store.createConversation('Synthetic');
        await store.addTurn('blank', thread, 'Example', '{}');
        final requests = <Map<String, dynamic>>[];
        final api = ModelApi(
          const ModelSettings.defaults(),
          'fixture',
          client: MockClient((request) async {
            if (request.method == 'GET') return http.Response('{}', 200);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            requests.add(body);
            final output = switch (requests.length) {
              1 => '   \n\n  ',
              2 => repeatBlank ? '   ' : '{"queries":[]}',
              3 => 'Synthetic reply',
              _ => '{"proposals":[]}',
            };
            return http.Response(
              jsonEncode({
                'status': 'completed',
                'output': [
                  {
                    'type': 'message',
                    'content': [
                      {'type': 'output_text', 'text': output},
                    ],
                  },
                ],
                'usage': {'input_tokens': 10, 'output_tokens': 5},
              }),
              200,
            );
          }),
        );
        await Turns(store, (_) async => api).run('blank');
        final turn = await store.turn('blank');
        expect(requests.length, repeatBlank ? 2 : 4);
        expect(requests.first['text']['format']['type'], 'json_object');
        expect(requests[1].containsKey('text'), isFalse);
        expect(requests[1]['input'], requests.first['input']);
        expect(requests[1]['reasoning'], {'effort': 'none'});
        expect(turn['cost'], contains(repeatBlank ? '30 tokens' : '60 tokens'));
        if (repeatBlank) {
          expect(turn['reply'], isNull);
          expect(turn['error'], contains('记忆检索失败'));
          expect(turn['error'], contains('模型未返回内容'));
        } else {
          expect(turn['reply'], 'Synthetic reply');
          expect(turn['error'], isNull);
        }
      },
    );
  }

  test('persists malformed provider output with the failing stage', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final thread = await store.createConversation('Synthetic');
    await store.addTurn('malformed', thread, 'Example', '{}');
    final api = ModelApi(
      const ModelSettings.defaults(),
      'test-key',
      client: MockClient(
        (_) async => http.Response('invalid response body', 200),
      ),
    );
    await Turns(store, (_) async => api).run('malformed');
    final turn = await store.turn('malformed');
    expect(turn['reply'], isNull);
    expect(turn['error'], contains('记忆检索失败'));
    expect(turn['error'], contains('deepseek-flash'));
    expect(turn['error'], contains('HTTP 200'));
    expect(turn['error'], contains('invalid response body'));
  });
  test('Health loads fresh daily totals without a retrieval query', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final models = FixtureModels();
    final coordinator = Turns(store, (_) async => models);
    final day = dayKey(DateTime.now());
    final id = await store.createConversation(
      'Synthetic',
      project: ChatProject.health,
    );
    await store.saveEntry(
      Entry('meal-today', 'meal', day, {
        'slot': 'lunch',
        'note': 'Synthetic rice',
        'kcal': 220,
      }),
    );
    await store.changeWater(day, 250);
    await store.addTurn('health-first', id, 'Hello', '{}');
    await coordinator.run('health-first');
    await store.changeWater(day, 150, add: true);
    await store.addTurn('health-second', id, 'Hello again', '{}');
    await coordinator.run('health-second');
    final chat = models.requests
        .where((r) => r.instructions.startsWith('你是 SoXin'))
        .toList();
    expect(chat.first.instructions, contains('"waterMl":250'));
    expect(chat.last.instructions, contains('"waterMl":400'));
    expect(chat.last.instructions, contains('"knownIntakeKcal":220.0'));
    await store.savePreferences({'read_health': 'false'});
    await store.addTurn('health-disabled', id, 'Hello again', '{}');
    await coordinator.run('health-disabled');
    expect(
      models.requests
          .lastWhere((r) => r.instructions.startsWith('你是 SoXin'))
          .instructions,
      isNot(contains('health_today')),
    );
  });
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
      photos: [
        TurnPhoto('image/png', Uint8List.fromList([1, 2, 3])),
        TurnPhoto('image/jpeg', Uint8List.fromList([4, 5, 6])),
      ],
    );
    await coordinator.run('meal');
    expect((await store.turn('meal'))['error'], endsWith('失败\nOffline'));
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
      expect((await store.turn('retry'))['error'], endsWith('失败\nOffline'));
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
        final stages = <ModelRequestStage>[];
        final output = await ModelApi(settings, 'fixture', client: client)
            .complete(settings.chatModel, 'fixture', [
              (
                role: 'user',
                text: 'Test',
                images: [
                  'data:image/png;base64,AQID',
                  'data:image/jpeg;base64,BAUG',
                ],
              ),
            ], onStage: stages.add);
        expect(output, 'OK');
        expect(stages, ModelRequestStage.values);
      }
    },
  );
}
