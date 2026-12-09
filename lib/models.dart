import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'model_usage.dart';

enum ApiKind { deepseek, compatible }

class ModelSettings {
  const ModelSettings(
    this.kind,
    this.address,
    this.chatModel,
    this.memoryModel,
    this.images,
  );
  const ModelSettings.defaults()
    : this(
        ApiKind.deepseek,
        'https://api.deepseek.com',
        'deepseek-flash',
        'deepseek-flash',
        true,
      );

  factory ModelSettings.fromMap(Map<dynamic, dynamic> source) {
    const defaults = ModelSettings.defaults();
    return ModelSettings(
      source['provider'] == 'compatible'
          ? ApiKind.compatible
          : ApiKind.deepseek,
      (source['endpoint'] as String?) ?? defaults.address,
      (source['chat_model'] as String?) ?? defaults.chatModel,
      (source['memory_model'] as String?) ?? defaults.memoryModel,
      source['images'] == null ? defaults.images : source['images'] == 'true',
    );
  }

  final ApiKind kind;
  final String address;
  final String chatModel;
  final String memoryModel;
  final bool images;

  Uri get endpoint {
    if (kind == ApiKind.deepseek) {
      return Uri.https('api.deepseek.com', '/responses');
    }
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('兼容 API 地址须为 HTTPS，且不含账号、查询参数或片段');
    }
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return uri.replace(
      path: path.endsWith('/chat/completions')
          ? path
          : '$path/chat/completions',
    );
  }

  String get keySlot => 'soxin-api-key:${endpoint.toString()}';

  Map<String, String> get values => {
    'provider': kind.name,
    'endpoint': address,
    'chat_model': chatModel,
    'memory_model': memoryModel,
    'images': images.toString(),
  };

  void validate() {
    endpoint;
    if (chatModel.trim().isEmpty ||
        memoryModel.trim().isEmpty ||
        chatModel.length > 200 ||
        memoryModel.length > 200) {
      throw const FormatException('请输入对话模型和记忆模型 ID');
    }
  }
}

class ApiKeys {
  const ApiKeys();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );

  Future<String?> read(ModelSettings settings) =>
      _storage.read(key: settings.keySlot);
  Future<void> write(ModelSettings settings, String key) =>
      _storage.write(key: settings.keySlot, value: key);
  Future<void> delete(ModelSettings settings) =>
      _storage.delete(key: settings.keySlot);
}

typedef ModelMessage = ({String role, String text, List<String> images});

enum ModelRequestStage { waiting, accepted }

abstract interface class ModelProvider {
  Future<String> complete(
    String model,
    String instructions,
    List<ModelMessage> messages, {
    bool json = false,
    void Function(ModelRequestStage)? onStage,
  });
}

abstract interface class MeteredModelProvider implements ModelProvider {
  ModelProvider metered(void Function(ModelUsage) record);
  Future<String?> balance();
}

class ModelApi implements MeteredModelProvider {
  ModelApi(this.settings, this.key, {this.client, this.onUsage});
  final ModelSettings settings;
  final String key;
  final http.Client? client;
  final void Function(ModelUsage)? onUsage;

  @override
  ModelProvider metered(void Function(ModelUsage) record) =>
      ModelApi(settings, key, client: client, onUsage: record);

  @override
  Future<String?> balance() async {
    if (settings.kind != ApiKind.deepseek) return null;
    final connection = client ?? http.Client();
    try {
      final request =
          http.Request('GET', Uri.https('api.deepseek.com', '/user/balance'))
            ..followRedirects = false
            ..headers['Authorization'] = 'Bearer $key';
      final read = await connection
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 3));
      if (read.statusCode != 200) return null;
      final data = jsonDecode(read.body);
      final balances = data is Map ? data['balance_infos'] : null;
      if (balances is! List) return null;
      final values = [
        for (final balance in balances.whereType<Map>())
          if (['CNY', 'USD'].contains(balance['currency']) &&
              balance['total_balance'] is String &&
              RegExp(r'^-?\d{1,18}(?:\.\d{1,12})?$')
                  .hasMatch(balance['total_balance']))
            '${balance['currency']} ${balance['total_balance']}',
      ];
      return values.isEmpty ? null : values.toSet().join(' / ');
    } on Object {
      return null;
    } finally {
      if (client == null) connection.close();
    }
  }

  @override
  Future<String> complete(
    String model,
    String instructions,
    List<ModelMessage> messages, {
    bool json = false,
    void Function(ModelRequestStage)? onStage,
  }) async {
    final responses = settings.kind == ApiKind.deepseek;
    final turns = [
      for (final message in messages)
        {
          'role': message.role,
          'content': message.images.isEmpty
              ? message.text
              : [
                  {
                    'type': responses ? 'input_text' : 'text',
                    'text': message.text.isEmpty ? '请查看附件中的照片。' : message.text,
                  },
                  for (final image in message.images)
                    if (responses)
                      {'type': 'input_image', 'image_url': image}
                    else
                      {
                        'type': 'image_url',
                        'image_url': {'url': image},
                      },
                ],
        },
    ];
    final body = <String, Object?>{'model': model};
    if (responses) {
      body.addAll({
        'instructions': instructions,
        'input': turns,
        'store': false,
        'max_output_tokens': 2048,
        if (json) 'reasoning': {'effort': 'none'},
        if (json)
          'text': {
            'format': {'type': 'json_object'},
          },
      });
    } else {
      body['messages'] = [
        {'role': 'system', 'content': instructions},
        ...turns,
      ];
      body['max_tokens'] = 2048;
    }
    final connection = client ?? http.Client();
    try {
      final result = await _send(
        connection,
        body,
        model,
        json,
        onStage,
        retryBlank: responses && json,
      );
      if (result != null) return result;
      // Some completed JSON-mode responses contain only whitespace.
      body.remove('text');
      body['instructions'] =
          '$instructions\nReturn exactly one JSON object with no Markdown or commentary.';
      return (await _send(connection, body, model, json, onStage))!;
    } finally {
      if (client == null) connection.close();
    }
  }

  Future<String?> _send(
    http.Client connection,
    Map<String, Object?> body,
    String model,
    bool json,
    void Function(ModelRequestStage)? onStage, {
    bool retryBlank = false,
  }) async {
    final responses = settings.kind == ApiKind.deepseek;
    var responseInfo = '';
    var responseBody = '';
    var usage = const ModelUsage(null, null, null);
    try {
      final request = _ModelRequest(settings.endpoint, onStage)
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer $key',
          'Content-Type': 'application/json; charset=utf-8',
        })
        ..body = jsonEncode(body);
      const timeout = Duration(minutes: 5);
      final response = await connection.send(request).timeout(timeout);
      final success = response.statusCode >= 200 && response.statusCode < 300;
      final requestId = response.headers['x-request-id'];
      responseInfo =
          'HTTP ${response.statusCode}'
          "${requestId == null ? '' : ' · 请求 ID $requestId'}";
      if (success) onStage?.call(ModelRequestStage.accepted);
      responseBody = await utf8.decoder
          .bind(response.stream.timeout(timeout))
          .join();
      if (!success) throw StateError('服务端拒绝了请求');
      final data = jsonDecode(responseBody);
      if (data is Map && onUsage != null) {
        usage = ModelUsage.read(
          data['usage'],
          deepseek: responses,
          openRouter: settings.endpoint.authority == 'openrouter.ai',
          model: model,
        );
      }
      final String result;
      var truncated = false;
      if (responses) {
        truncated =
            data['status'] == 'incomplete' &&
            data['incomplete_details']?['reason'] == 'max_output_tokens';
        if ((json || !truncated) &&
            data['status'] != null &&
            data['status'] != 'completed') {
          throw StateError('模型响应未完成');
        }
        result = [
          for (final item in data['output'] as List)
            if (item['type'] == 'message')
              for (final part in item['content'] as List)
                if (part['type'] == 'output_text') part['text'],
        ].join('\n');
      } else {
        final choice = data['choices'][0];
        truncated = choice['finish_reason'] == 'length';
        if (json && truncated) throw StateError('结构化响应超出输出上限');
        result = choice['message']['content'] as String;
      }
      if (result.trim().isEmpty) {
        if (retryBlank && data['status'] == 'completed') return null;
        throw StateError('模型未返回内容');
      }
      return truncated ? '${result.trim()}\n\n（回复已达模型输出上限。）' : result.trim();
    } on Object catch (error) {
      final details = [
        '$model · ${settings.endpoint}',
        if (responseInfo.isNotEmpty) responseInfo,
        error.toString(),
        if (responseBody.isNotEmpty) responseBody,
      ].join('\n');
      throw StateError(
        key.isEmpty ? details : details.replaceAll(key, '[密钥已隐藏]'),
      );
    } finally {
      onUsage?.call(usage);
    }
  }
}

class _ModelRequest extends http.Request {
  _ModelRequest(Uri endpoint, this.onStage) : super('POST', endpoint);

  final void Function(ModelRequestStage)? onStage;

  @override
  http.ByteStream finalize() {
    final body = super.finalize();
    return http.ByteStream(
      body.transform(
        StreamTransformer.fromHandlers(
          handleDone: (sink) {
            onStage?.call(ModelRequestStage.waiting);
            sink.close();
          },
        ),
      ),
    );
  }
}
