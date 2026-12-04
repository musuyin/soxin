import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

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

class ModelApi implements ModelProvider {
  ModelApi(this.settings, this.key, {this.client});
  final ModelSettings settings;
  final String key;
  final http.Client? client;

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
      final request = _ModelRequest(settings.endpoint, onStage)
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer $key',
          'Content-Type': 'application/json; charset=utf-8',
        })
        ..body = jsonEncode(body);
      final response = await connection
          .send(request)
          .timeout(const Duration(seconds: 60));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(switch (response.statusCode) {
          401 || 403 => 'API 授权失败，请检查设置里的密钥',
          429 => 'API 请求受限，请稍后重试',
          400 || 404 || 422 => '模型或输入格式不可用（HTTP ${response.statusCode}）',
          _ => '模型服务暂不可用（HTTP ${response.statusCode}）',
        });
      }
      onStage?.call(ModelRequestStage.accepted);
      final data = jsonDecode(
        await response.stream.bytesToString().timeout(
          const Duration(seconds: 60),
        ),
      );
      final String result;
      if (responses) {
        if (data['status'] != null && data['status'] != 'completed') {
          throw StateError('模型响应未完成');
        }
        result = [
          for (final item in data['output'] as List)
            if (item['type'] == 'message')
              for (final part in item['content'] as List)
                if (part['type'] == 'output_text') part['text'],
        ].join('\n');
      } else {
        result = data['choices'][0]['message']['content'] as String;
      }
      if (result.trim().isEmpty) throw StateError('模型未返回内容');
      return result.trim();
    } on TimeoutException {
      throw StateError('模型请求超时，可以重试');
    } on SocketException {
      throw StateError('无法连接模型服务，可以重试');
    } on http.ClientException {
      throw StateError('无法连接模型服务，可以重试');
    } on FormatException {
      throw StateError('模型返回了无法读取的响应');
    } on TypeError {
      throw StateError('模型返回了无法读取的响应');
    } on RangeError {
      throw StateError('模型返回了无法读取的响应');
    } finally {
      if (client == null) connection.close();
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
