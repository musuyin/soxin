import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'backup.dart';
import 'chat_project.dart';
import 'edit_entry.dart';
import 'finance_records.dart' show financeTotal;
import 'models.dart';
import 'records.dart';
import 'store.dart';
import 'update_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen(this.store, this.initial, {super.key});
  final Store store;
  final Map<String, String> initial;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final prefs = {...widget.initial};
  late final original = ModelSettings.fromMap(prefs);
  late ApiKind provider = original.kind;
  late bool images = original.images;
  late final address = TextEditingController(
    text: original.kind == ApiKind.compatible ? original.address : '',
  );
  late final chat = TextEditingController(text: original.chatModel);
  late final memory = TextEditingController(text: original.memoryModel);
  late final personality = TextEditingController(
    text: prefs['chat_personality'],
  );
  final keyInput = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    for (final controller in [address, chat, memory, personality, keyInput]) {
      controller.dispose();
    }
    super.dispose();
  }

  ModelSettings get config => ModelSettings(
    provider,
    provider == ApiKind.deepseek
        ? const ModelSettings.defaults().address
        : address.text.trim(),
    chat.text.trim(),
    memory.text.trim(),
    images,
  );

  Future<void> perform(Future<String?> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await operation();
      if (mounted && result != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(result)));
      }
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> _save() async {
    final value = config;
    value.validate();
    if (keyInput.text.trim().isNotEmpty) {
      await const ApiKeys().write(value, keyInput.text.trim());
      if (mounted) keyInput.clear();
    }
    await widget.store.savePreferences(value.values);
    return '模型设置已保存';
  }

  Future<String?> _savePreference(String key, String value) async {
    await widget.store.savePreferences({key: value});
    if (mounted) setState(() => prefs[key] = value);
    return null;
  }

  Future<String?> _export() async {
    final csv = await widget.store.exportCsv();
    final bytes = Uint8List.fromList(utf8.encode(csv));
    if (bytes.length > maxBackupBytes) {
      throw const FormatException('备份超过 100 MB');
    }
    final path = await FilePicker.saveFile(
      fileName: 'soxin-${dayKey(DateTime.now())}.csv',
      bytes: bytes,
    );
    return path == null ? null : 'CSV 已导出';
  }

  Future<String?> _import() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );
    if (picked == null) return null;
    if ((await picked.length() ?? 0) > maxBackupBytes) {
      throw const FormatException('备份超过 100 MB');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in picked.readAsByteStream()) {
      if (bytes.length + chunk.length > maxBackupBytes) {
        throw const FormatException('备份超过 100 MB');
      }
      bytes.add(chunk);
    }
    final rows = parseBackup(utf8.decode(bytes.takeBytes()));
    if (!mounted) return null;
    final counts = <String, int>{};
    final finances = <String, List<Entry>>{};
    const names = {
      'record': '记录',
      'conversation': '会话',
      'turn': '对话轮次',
      'photo': '照片',
    };
    for (final row in rows) {
      final name = row.type == 'record'
          ? recordNames[row.record.kind]!
          : names[row.type]!;
      counts.update(name, (count) => count + 1, ifAbsent: () => 1);
      if (row.type == 'record' && row.data['kind'] == 'finance') {
        final record = row.record;
        (finances[record.fields['currency'] as String] ??= []).add(record);
      }
    }
    final financePreview = [
      for (final entry in finances.entries)
        '${entry.key}  收入 ${amountText(financeTotal(entry.value).income, entry.key)}'
            ' · 支出 ${amountText(financeTotal(entry.value).expense, entry.key)}',
    ];
    final accept = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导入预览'),
        content: SingleChildScrollView(
          child: Text(
            [
              if (counts.isEmpty) '文件没有记录',
              for (final entry in counts.entries)
                '${entry.key}  ${entry.value}',
              if (financePreview.isNotEmpty) ...[
                '',
                '文件中的账目总额',
                ...financePreview,
              ],
              '已有 ID 会跳过，重复的当前资料将保留为历史。',
            ].join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (accept != true) return null;
    final added = await widget.store.importCsv(rows);
    return '已导入 $added 项，跳过 ${rows.length - added} 项';
  }

  Widget _heading(String name) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 10),
    child: Text(name, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _options(
    String label,
    String key,
    Map<String, String> values, {
    String? fallback,
  }) => DropdownButtonFormField<String>(
    initialValue: values.containsKey(prefs[key])
        ? prefs[key]
        : (fallback ?? values.keys.first),
    decoration: InputDecoration(labelText: label),
    items: [
      for (final opt in values.entries)
        DropdownMenuItem(value: opt.key, child: Text(opt.value)),
    ],
    onChanged: busy
        ? null
        : (value) => perform(() => _savePreference(key, value!)),
  );

  Widget _permission(String label, String key, {bool enabled = false}) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: (prefs[key] ?? enabled.toString()) == 'true',
        onChanged: busy
            ? null
            : (value) => perform(() => _savePreference(key, value.toString())),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
      children: [
        if (Platform.isAndroid)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('应用更新'),
            trailing: const Icon(Icons.chevron_right),
            onTap: busy
                ? null
                : () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const UpdateScreen()),
                  ),
          ),
        _heading('会话刷新'),
        for (final project in ChatProject.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _options(project.label, SessionRefresh.key(project), {
              for (final choice in SessionRefresh.values)
                choice.name: choice.label,
            }, fallback: SessionRefresh.setting(project, prefs).name),
          ),
        _heading('对话人格'),
        TextField(
          controller: personality,
          enabled: !busy,
          minLines: 3,
          maxLines: 6,
          maxLength: 4000,
          decoration: const InputDecoration(
            labelText: '人格描述',
            hintText: '例如：称呼我为小林，语气温和，回答简洁。',
            alignLabelWithHint: true,
          ),
        ),
        const Text('保存后会随对话发送给模型。清空并保存可恢复默认风格。'),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: busy
                ? null
                : () {
                    FocusScope.of(context).unfocus();
                    perform(() async {
                      await _savePreference(
                        'chat_personality',
                        personality.text.trim(),
                      );
                      return '人格已保存';
                    });
                  },
            child: const Text('保存人格'),
          ),
        ),
        _heading('个人设置'),
        _options('性别', 'sex', const {
          'unspecified': '未设置',
          'female': '女',
          'male': '男',
          'other': '其他',
        }),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('出生日期'),
          subtitle: Text(
            prefs['birth_date']?.isNotEmpty == true
                ? prefs['birth_date']!
                : '用于每日静息代谢估算',
          ),
          onTap: busy
              ? null
              : () => perform(() async {
                  final selected = await showDatePicker(
                    context: context,
                    initialDate:
                        DateTime.tryParse(prefs['birth_date'] ?? '') ??
                        DateTime(2000, 1, 1),
                    firstDate: DateTime(1900),
                    lastDate: DateTime.now(),
                  );
                  return selected == null
                      ? null
                      : _savePreference('birth_date', dayKey(selected));
                }),
          trailing: prefs['birth_date']?.isNotEmpty == true
              ? IconButton(
                  tooltip: '清除出生日期',
                  onPressed: busy
                      ? null
                      : () => perform(() => _savePreference('birth_date', '')),
                  icon: const Icon(Icons.clear),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _options('经期入口', 'period_visibility', const {
          'default': '按性别设置',
          'show': '显示',
          'hide': '隐藏',
        }),
        _heading('模型与 API'),
        DropdownButtonFormField<ApiKind>(
          initialValue: provider,
          decoration: const InputDecoration(labelText: '提供商'),
          items: const [
            DropdownMenuItem(value: ApiKind.deepseek, child: Text('DeepSeek')),
            DropdownMenuItem(
              value: ApiKind.compatible,
              child: Text('OpenAI 兼容接口'),
            ),
          ],
          onChanged: busy
              ? null
              : (value) => setState(() {
                  provider = value!;
                  keyInput.clear();
                  if (provider == ApiKind.deepseek) {
                    if (chat.text.isEmpty) chat.text = 'deepseek-flash';
                    if (memory.text.isEmpty) memory.text = 'deepseek-flash';
                  }
                }),
        ),
        if (provider == ApiKind.compatible) ...[
          const SizedBox(height: 12),
          TextField(
            controller: address,
            decoration: const InputDecoration(
              labelText: 'API 地址',
              hintText: 'https://example.com/v1',
            ),
            keyboardType: TextInputType.url,
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: keyInput,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'API 密钥',
            hintText: '留空保留该地址的密钥',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: chat,
          decoration: const InputDecoration(labelText: '对话模型 ID'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: memory,
          decoration: const InputDecoration(labelText: '记忆模型 ID'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('图片输入'),
          value: images,
          onChanged: busy ? null : (value) => setState(() => images = value),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton(
              onPressed: busy ? null : () => perform(_save),
              child: const Text('保存模型设置'),
            ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => perform(() async {
                      final value = config;
                      value.validate();
                      final key = keyInput.text.trim().isEmpty
                          ? await const ApiKeys().read(value)
                          : keyInput.text.trim();
                      if (key == null || key.isEmpty) {
                        throw StateError('请填写 API 密钥');
                      }
                      await ModelApi(value, key).complete(
                        value.chatModel,
                        'Respond in one word.',
                        [(role: 'user', text: 'Say OK.', images: const [])],
                      );
                      return '对话模型连接成功';
                    }),
              child: const Text('测试连接'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => perform(() async {
                      await const ApiKeys().delete(config);
                      if (mounted) keyInput.clear();
                      return '已清除该地址的 API 密钥';
                    }),
              child: const Text('清除密钥'),
            ),
          ],
        ),
        _heading('对话可读取的本地数据'),
        const Text('提问时，相关记录会发送给配置的模型服务。'),
        _permission('健康记录', 'read_health', enabled: true),
        _permission('个人资料与活动', 'read_profile', enabled: true),
        _permission('财务', 'read_finance'),
        _permission('经期', 'read_period'),
        _heading('备份与恢复'),
        const Text('CSV 包含记录、对话和照片。请将文件保存在你信任的位置。'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : () => perform(_export),
              icon: const Icon(Icons.ios_share),
              label: const Text('导出 CSV'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : () => perform(_import),
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('导入 CSV'),
            ),
          ],
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: LinearProgressIndicator(),
          ),
      ],
    ),
  );
}
