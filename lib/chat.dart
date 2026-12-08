import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:image_picker/image_picker.dart';

import 'chat_project.dart';
import 'edit_entry.dart';
import 'model_usage.dart';
import 'models.dart';
import 'project_overview.dart';
import 'records.dart';
import 'store.dart';
import 'turns.dart';
import 'turn_photo.dart';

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
  static const _pageSize = 24;
  final input = TextEditingController();
  final scroll = ScrollController();
  final picker = ImagePicker();
  String? conversation;
  List<TurnPhoto> photos = [];
  List<Map<String, dynamic>> threads = [];
  List<Map<String, dynamic>> messages = [];
  bool busy = false;
  bool loading = true;
  bool composingNew = false;
  String? activeId;
  ModelRequestStage? requestStage;
  bool picking = false;
  (SessionRefresh, DateTime?)? sessionPeriod;
  Timer? midnight;
  late final AppLifecycleListener lifecycle;
  int recordsRefresh = 0;
  int loadSequence = 0;
  int turnLimit = _pageSize;
  bool hasOlderTurns = false;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () {
        _scheduleRefresh();
        if (widget.active && !busy) _load();
      },
    );
    _scheduleRefresh();
    _load(latest: true);
    if (widget.restorePhoto && Platform.isAndroid) _restoreImage();
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active &&
        !busy &&
        (!oldWidget.active || oldWidget.refresh != widget.refresh)) {
      _load(latest: !oldWidget.active);
    }
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    midnight?.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load({bool latest = false}) async {
    final request = ++loadSequence;
    try {
      final prefs = await widget.store.preferences();
      final all = await widget.store.conversations(project: widget.project);
      final period = _period(prefs);
      final changed = sessionPeriod != null && sessionPeriod != period;
      final active = changed || (conversation == null && !composingNew)
          ? _latestInPeriod(all, period.$2)
          : conversation;
      final limit = changed ? _pageSize : turnLimit;
      final rows = active == null
          ? <Map<String, dynamic>>[]
          : await widget.store.turns(
              active,
              limit: limit + 1,
              photoCount: true,
            );
      if (!mounted || request != loadSequence) return;
      setState(() {
        conversation = active;
        if (changed) composingNew = false;
        sessionPeriod = period;
        threads = all;
        turnLimit = limit;
        hasOlderTurns = rows.length > limit;
        messages = hasOlderTurns ? rows.sublist(1) : rows;
        loading = false;
      });
      if (latest || changed) _scrollToLatest();
    } on Object catch (error) {
      if (!mounted || request != loadSequence) return;
      setState(() => loading = false);
      showError(context, error);
    }
  }

  (SessionRefresh, DateTime?) _period(Map<String, String> prefs) {
    final policy = SessionRefresh.setting(widget.project, prefs);
    return (policy, policy.periodStart(DateTime.now()));
  }

  String? _latestInPeriod(List<Map<String, dynamic>> all, DateTime? start) {
    final latest = all.firstOrNull;
    if (latest == null ||
        (start != null && DateTime.parse(latest['created']).isBefore(start))) {
      return null;
    }
    return latest['id'];
  }

  void _scheduleRefresh() {
    midnight?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    midnight = Timer(next.difference(now), () {
      _scheduleRefresh();
      if (widget.active && !busy) _load();
    });
  }

  void _scrollToLatest() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && scroll.hasClients) {
      scroll.jumpTo(0);
    }
  });

  Future<void> _restoreImage() async {
    picking = true;
    try {
      final result = await picker.retrieveLostData();
      if (result.exception != null) throw result.exception!;
      await _addPhotos(result.files ?? []);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> _addPhotos(List<XFile> files) async {
    if (files.isEmpty) return;
    if (files.length + photos.length > maxTurnPhotos) {
      throw const FormatException('一条消息最多发送 8 张照片');
    }
    final added = <TurnPhoto>[];
    for (final file in files) {
      added.add(await _readPhoto(file));
    }
    if (mounted) setState(() => photos.addAll(added));
  }

  Future<TurnPhoto> _readPhoto(XFile file) async {
    if (await file.length() > maxPhotoBytes) {
      throw const FormatException('单张照片须在 5 MiB 以内');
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
    return TurnPhoto(type, await file.readAsBytes())..validate();
  }

  Future<void> _pickPhoto() async {
    if (picking || busy) return;
    setState(() => picking = true);
    try {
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
      final remaining = maxTurnPhotos - photos.length;
      if (source == ImageSource.gallery && remaining > 1) {
        await _addPhotos(
          await picker.pickMultiImage(
            maxWidth: 1600,
            maxHeight: 1600,
            imageQuality: 85,
            limit: remaining,
          ),
        );
      } else {
        final file = await picker.pickImage(
          source: source,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 85,
        );
        if (file != null) await _addPhotos([file]);
      }
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> _send() async {
    final text = input.text.trim();
    if (busy || picking || (text.isEmpty && photos.isEmpty)) return;
    if (text.length > 8000) {
      showError(context, const FormatException('消息须少于 8000 个字符'));
      return;
    }
    final id = newId();
    setState(() {
      busy = true;
      activeId = id;
      requestStage = null;
    });
    try {
      await widget.coordinator.background.start();
      final prefs = await widget.store.preferences();
      final models = ModelSettings.fromMap(prefs);
      final title = text.isEmpty
          ? '照片对话'
          : String.fromCharCodes(text.runes.take(24));
      final period = _period(prefs);
      final selected = sessionPeriod == period
          ? conversation
          : _latestInPeriod(
              await widget.store.conversations(project: widget.project),
              period.$2,
            );
      final current = await widget.store.transaction(() async {
        final thread =
            selected ??
            await widget.store.createConversation(
              title,
              project: widget.project,
            );
        await widget.store.addTurn(
          id,
          thread,
          text,
          jsonEncode(models.values),
          photos: photos,
        );
        return thread;
      });
      if (mounted) {
        input.clear();
        setState(() {
          conversation = current;
          if (selected != current) turnLimit = _pageSize;
          sessionPeriod = period;
          composingNew = false;
          photos = [];
        });
        await _load(latest: true);
      }
      await widget.coordinator.run(id, onStage: _stage);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      await widget.coordinator.background.stop();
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
      requestStage = null;
    });
    try {
      await widget.coordinator.background.start();
      if (useCurrent) {
        final prefs = ModelSettings.fromMap(await widget.store.preferences());
        await widget.store.changeTurnSettings(id, prefs.values);
      }
      await widget.coordinator.run(id, onStage: _stage, retry: true);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      await widget.coordinator.background.stop();
      if (mounted) {
        setState(() {
          busy = false;
          activeId = null;
        });
        await _load(latest: true);
      }
    }
  }

  void _stage(ModelRequestStage value) {
    if (mounted) setState(() => requestStage = value);
  }

  void _newConversation() {
    loadSequence++;
    input.clear();
    setState(() {
      conversation = null;
      turnLimit = _pageSize;
      hasOlderTurns = false;
      composingNew = true;
      messages = [];
      photos = [];
    });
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
      turnLimit = _pageSize;
      composingNew = false;
      input.clear();
      photos = [];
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
    final photoCount = row['photo_count'] as int;
    final status = row['reply'] != null
        ? '发送成功'
        : activeId == id
        ? switch (requestStage) {
            null => '发送中',
            ModelRequestStage.waiting => '等待回复',
            ModelRequestStage.accepted => '发送成功 · 等待回复',
          }
        : null;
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
                  if (photoCount > 0)
                    _TurnAttachments(
                      key: ValueKey((id, photoCount)),
                      store: widget.store,
                      turn: id,
                      count: photoCount,
                      thumbnail: _thumbnail,
                    ),
                  if (row['input'] != '') SelectableText(row['input']),
                  if ((row['legacy_photo_count'] as int? ?? 0) > photoCount)
                    const Text('部分旧版照片不可用'),
                ],
              ),
            ),
          ),
        ),
        if (status != null)
          Align(
            alignment: Alignment.centerRight,
            child: Semantics(
              liveRegion: activeId == id,
              child: Text(status, style: theme.textTheme.labelSmall),
            ),
          ),
        if (row['reply'] != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child: _reply(row['reply']),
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
                  SelectableText(row['error'] ?? '消息待发送'),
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
        if (row['reply'] != null && row['error'] != null)
          SelectableText(row['error']),
        if (row['cost'] != null || row['balance'] != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Text(
              [
                if (row['cost'] case final String cost) displayTurnCost(cost),
                if (row['balance'] case final String balance)
                  '回复后余额 · $balance',
              ].join('\n'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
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
                            '${valueText(entry.fields['kcal'])} kcal${entry.fields['estimated'] == true ? '（估算）' : ''}',
                          if (entry.kind == 'meal' &&
                              mealMacroText(entry).isNotEmpty)
                            mealMacroText(entry),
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

  Widget _reply(String text) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SelectionArea(
      child: MarkdownBody(
        data: text,
        imageBuilder: (_, _, alt) => Text(alt ?? '图片'),
        onTapLink: (_, href, _) async {
          final uri = Uri.tryParse(href ?? '');
          if (uri == null ||
              uri.host.isEmpty ||
              !['https', 'http'].contains(uri.scheme)) {
            return;
          }
          await Clipboard.setData(ClipboardData(text: href!));
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('链接已复制')));
          }
        },
        styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
          p: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
          h1: theme.textTheme.titleLarge,
          h2: theme.textTheme.titleMedium,
          h3: theme.textTheme.titleSmall,
          blockSpacing: 12,
          code: TextStyle(
            fontFamily: 'monospace',
            backgroundColor: colors.surfaceContainerHigh,
          ),
          codeblockDecoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(8),
          ),
          blockquoteDecoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border(left: BorderSide(color: colors.primary, width: 3)),
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(TurnPhoto photo, double size) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: Image.memory(
      photo.bytes,
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    ),
  );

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
              onPressed: busy || loading || picking ? null : _history,
              icon: const Icon(Icons.history),
              label: const Text('历史'),
            ),
            IconButton(
              tooltip: '新建对话',
              onPressed: busy || loading || picking ? null : _newConversation,
              icon: const Icon(Icons.edit_square),
            ),
          ],
        ),
      ),
      if (widget.project == ChatProject.health)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _overview(),
        ),
      Expanded(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : messages.isEmpty
            ? widget.project == ChatProject.finance
                  ? ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      children: [_overview()],
                    )
                  : const Center(child: Text('发消息或照片开始对话'))
            : ListView.builder(
                reverse: true,
                controller: scroll,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                itemCount:
                    messages.length +
                    (hasOlderTurns ? 1 : 0) +
                    (widget.project == ChatProject.finance ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index < messages.length) {
                    final row = messages[messages.length - 1 - index];
                    return KeyedSubtree(
                      key: ValueKey(row['id']),
                      child: _message(row),
                    );
                  }
                  if (hasOlderTurns && index == messages.length) {
                    return TextButton(
                      onPressed: busy
                          ? null
                          : () {
                              turnLimit += _pageSize;
                              _load();
                            },
                      child: const Text('加载更早消息'),
                    );
                  }
                  return _overview();
                },
              ),
      ),
      if (busy && !messages.any((row) => row['id'] == activeId))
        const Text('发送中'),
      if (photos.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (index, photo) in photos.indexed)
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    _thumbnail(photo, 62),
                    IconButton.filledTonal(
                      tooltip: '移除第 ${index + 1} 张照片',
                      iconSize: 15,
                      visualDensity: VisualDensity.compact,
                      onPressed: busy || picking
                          ? null
                          : () => setState(() => photos.removeAt(index)),
                      icon: const Icon(Icons.close),
                    ),
                  ],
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
              onPressed:
                  busy || loading || picking || photos.length == maxTurnPhotos
                  ? null
                  : _pickPhoto,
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
              onPressed: busy || loading || picking ? null : _send,
              icon: const Icon(Icons.arrow_upward),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _overview() => ProjectOverview(
    widget.store,
    widget.project,
    key: ValueKey(dayKey(DateTime.now())),
    refresh: widget.refresh + recordsRefresh,
  );
}

class _TurnAttachments extends StatefulWidget {
  const _TurnAttachments({
    super.key,
    required this.store,
    required this.turn,
    required this.count,
    required this.thumbnail,
  });

  final Store store;
  final String turn;
  final int count;
  final Widget Function(TurnPhoto, double) thumbnail;

  @override
  State<_TurnAttachments> createState() => _TurnAttachmentsState();
}

class _TurnAttachmentsState extends State<_TurnAttachments> {
  late final photos = widget.store.turnPhotos(widget.turn);

  @override
  Widget build(BuildContext context) {
    final size = widget.count == 1 ? 160.0 : 100.0;
    return FutureBuilder(
      future: photos,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Text('无法读取照片');
        final loaded = snapshot.data;
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          alignment: WrapAlignment.end,
          children: loaded == null
              ? List.generate(
                  widget.count,
                  (_) => SizedBox.square(dimension: size),
                )
              : [for (final photo in loaded) widget.thumbnail(photo, size)],
        );
      },
    );
  }
}
