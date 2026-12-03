import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'backup.dart';
import 'chat_project.dart';
import 'edit_entry.dart';
import 'models.dart';
import 'project_overview.dart';
import 'records.dart';
import 'store.dart';
import 'turns.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen(
    this.store,
    this.coordinator, {
    super.key,
    required this.project,
    required this.refresh,
    required this.active,
    required this.restorePhoto,
  });
  final Store store;
  final Turns coordinator;
  final ChatProject project;
  final int refresh;
  final bool active;
  final bool restorePhoto;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final picker = ImagePicker();
  String? conversation;
  Uint8List? photo;
  String? mime;
  List<Map<String, dynamic>> threads = [];
  List<Map<String, dynamic>> messages = [];
  bool busy = false;
  bool loading = true;
  bool composingNew = false;
  String? activeId;
  int recordsRefresh = 0;
  int loadSequence = 0;

  @override
  void initState() {
    super.initState();
    _load(latest: widget.project == ChatProject.general);
    if (widget.restorePhoto && Platform.isAndroid) _restoreImage();
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && oldWidget.refresh != widget.refresh && !busy) _load();
    if (!oldWidget.active &&
        widget.active &&
        widget.project != ChatProject.general) {
      _scrollTo(latest: false);
    }
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool latest = false}) async {
    final request = ++loadSequence;
    try {
      final all = await widget.store.conversations(project: widget.project);
      final active =
          conversation ??
          (composingNew ? null : all.firstOrNull?['id'] as String?);
      final rows = active == null
          ? <Map<String, dynamic>>[]
          : await widget.store.turns(active);
      if (!mounted || request != loadSequence) return;
      setState(() {
        conversation = active;
        threads = all;
        messages = rows;
        loading = false;
      });
      if (latest) _scrollTo(latest: true);
    } on Object catch (error) {
      if (!mounted || request != loadSequence) return;
      setState(() => loading = false);
      showError(context, error);
    }
  }

  void _scrollTo({required bool latest}) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) {
          scroll.jumpTo(latest ? scroll.position.maxScrollExtent : 0);
        }
      });

  Future<void> _restoreImage() async {
    try {
      final result = await picker.retrieveLostData();
      final file = result.files?.firstOrNull;
      if (file != null) await _setPhoto(file);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Future<void> _setPhoto(XFile file) async {
    if (await file.length() > maxPhotoBytes) {
      throw const FormatException('照片须小于 5 MB');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxPhotoBytes) {
      throw const FormatException('照片格式或大小无效');
    }
    final name = file.name.toLowerCase();
    final type =
        file.mimeType ??
        (name.endsWith('.png')
            ? 'image/png'
            : name.endsWith('.webp')
            ? 'image/webp'
            : name.endsWith('.gif')
            ? 'image/gif'
            : name.endsWith('.jpg') || name.endsWith('.jpeg')
            ? 'image/jpeg'
            : '');
    if (!photoTypes.contains(type)) {
      throw const FormatException('请选择 JPEG、PNG、GIF 或 WebP 照片');
    }
    if (mounted) {
      setState(() {
        photo = bytes;
        mime = type;
      });
    }
  }

  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final file = await picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file != null) await _setPhoto(file);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Future<void> _send() async {
    final text = input.text.trim();
    if (busy || (text.isEmpty && photo == null)) return;
    if (text.length > 8000) {
      showError(context, const FormatException('消息须少于 8000 个字符'));
      return;
    }
    final id = newId();
    setState(() {
      busy = true;
      activeId = id;
    });
    try {
      final prefs = await widget.store.preferences();
      final models = ModelSettings.fromMap(prefs);
      final title = text.isEmpty
          ? '照片对话'
          : String.fromCharCodes(text.runes.take(24));
      final current =
          conversation ??
          await widget.store.createConversation(title, project: widget.project);
      await widget.store.addTurn(
        id,
        current,
        text,
        jsonEncode(models.values),
        photo: photo,
        mime: mime,
      );
      if (mounted) {
        input.clear();
        setState(() {
          conversation = current;
          composingNew = false;
          photo = null;
          mime = null;
        });
        await _load(latest: true);
      }
      await widget.coordinator.run(id);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          activeId = null;
        });
        await _load(latest: true);
      }
    }
  }

  Future<void> _retry(String id, {bool useCurrent = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      activeId = id;
    });
    try {
      if (useCurrent) {
        final prefs = ModelSettings.fromMap(await widget.store.preferences());
        await widget.store.changeTurnSettings(id, prefs.values);
      }
      await widget.coordinator.run(id);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          activeId = null;
        });
        await _load(latest: true);
      }
    }
  }

  void _newConversation() {
    loadSequence++;
    input.clear();
    setState(() {
      conversation = null;
      composingNew = true;
      messages = [];
      photo = null;
      mime = null;
    });
    _scrollTo(latest: false);
  }

  Future<void> _history() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          children: [
            ListTile(
              title: Text(
                '${widget.project.label} 对话历史',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (threads.isEmpty) const ListTile(title: Text('暂无对话')),
            for (final thread in threads)
              ListTile(
                title: Text(thread['title']),
                selected: conversation == thread['id'],
                onTap: () => Navigator.pop(context, thread['id']),
              ),
          ],
        ),
      ),
    );
    if (id == null || !mounted) return;
    setState(() {
      conversation = id;
      composingNew = false;
      input.clear();
      photo = null;
      mime = null;
    });
    await _load(latest: true);
  }

  Future<void> _decide(String id, bool accept) async {
    try {
      await widget.store.decide(id, accept: accept);
      if (mounted) {
        if (accept) setState(() => recordsRefresh++);
        await _load();
      }
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Widget _message(Map<String, dynamic> row) {
    final id = row['id'] as String;
    final theme = Theme.of(context);
    final pending = row['reply'] != null && row['decision'] == null
        ? widget.store.pendingProposals(row)
        : <Entry>[];
    final photo = row['photo'] as Uint8List?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Card(
            color: theme.colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (photo != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        photo,
                        width: 172,
                        height: 172,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const Text('照片无法显示'),
                      ),
                    ),
                  if (row['input'] != '') SelectableText(row['input']),
                  if ((row['legacy_photo_count'] as int? ?? 0) >
                      (photo == null ? 0 : 1))
                    const Text('部分旧版照片不可用'),
                ],
              ),
            ),
          ),
        ),
        if (row['reply'] != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child: SelectableText(row['reply']),
          )
        else if (row['legacy_photo_count'] != null)
          const ListTile(dense: true, title: Text('旧版会话未完成'))
        else if (activeId == id)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(),
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row['error'] ?? '消息待发送'),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: busy ? null : () => _retry(id),
                        child: const Text('重试'),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => _retry(id, useCurrent: true),
                        child: const Text('用当前模型重试'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (pending.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('待确认记录', style: theme.textTheme.titleMedium),
                  for (final entry in pending)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${entry.revision == 0 ? '新增' : '更新'} · ${entry.title}',
                      ),
                      subtitle: Text(
                        [
                          entry.day,
                          if (entry.kind == 'meal' &&
                              entry.fields['kcal'] != null)
                            '${entry.fields['estimated'] == true ? '约 ' : ''}${valueText(entry.fields['kcal'])} kcal',
                          if (entry.kind == 'finance')
                            '${entry.fields['currency']} ${amountText(entry.fields['minor'], entry.fields['currency'])}',
                          if (entry.kind == 'sleep')
                            '${entry.fields['start']} → ${entry.fields['end']}',
                          if (entry.kind != 'meal' &&
                              entry.kind != 'profile' &&
                              entry.fields['note'] != '')
                            entry.fields['note'],
                        ].join(' · '),
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => _decide(id, false),
                        child: const Text('忽略'),
                      ),
                      FilledButton(
                        onPressed: () => _decide(id, true),
                        child: const Text('确认写入'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (row['decision'] == 'accepted')
          const Padding(
            padding: EdgeInsets.only(left: 8),
            child: Text('记录已保存'),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                threads
                        .where((thread) => thread['id'] == conversation)
                        .firstOrNull?['title'] ??
                    '新对话',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: busy || loading ? null : _history,
              icon: const Icon(Icons.history),
              label: const Text('历史'),
            ),
            IconButton(
              tooltip: '新建对话',
              onPressed: busy || loading ? null : _newConversation,
              icon: const Icon(Icons.edit_square),
            ),
          ],
        ),
      ),
      Expanded(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : messages.isEmpty && widget.project == ChatProject.general
            ? const Center(child: Text('发消息或照片开始对话'))
            : ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                itemCount:
                    messages.length +
                    (widget.project == ChatProject.general ? 0 : 1),
                itemBuilder: (context, index) {
                  if (widget.project == ChatProject.general) {
                    return _message(messages[index]);
                  }
                  if (index > 0) return _message(messages[index - 1]);
                  return ProjectOverview(
                    widget.store,
                    widget.project,
                    refresh: widget.refresh + recordsRefresh,
                  );
                },
              ),
      ),
      if (photo != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Image.memory(photo!, width: 52, height: 52, fit: BoxFit.cover),
              IconButton(
                tooltip: '移除照片',
                onPressed: busy
                    ? null
                    : () => setState(() {
                        photo = null;
                        mime = null;
                      }),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: '添加照片',
              onPressed: busy || loading ? null : _pickPhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined),
            ),
            Expanded(
              child: TextField(
                controller: input,
                enabled: !busy && !loading,
                minLines: 1,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: widget.project == ChatProject.finance
                      ? '输入收支或查询账目'
                      : '输入消息',
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: '发送',
              onPressed: busy || loading ? null : _send,
              icon: const Icon(Icons.arrow_upward),
            ),
          ],
        ),
      ),
    ],
  );
}
