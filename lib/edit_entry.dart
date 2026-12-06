import 'package:flutter/material.dart';

import 'records.dart';
import 'store.dart';

String errorText(Object error) => switch (error) {
  FormatException() => error.message,
  StateError() => error.message.toString(),
  _ => '操作失败，请重试。',
};

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(errorText(error))));
}

Future<DateTime?> pickDay(BuildContext context, DateTime initial) =>
    showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year < 1900 ? initial.year : 1900),
      lastDate: DateTime(initial.year > 2100 ? initial.year : 2100, 12, 31),
    );

Future<bool> editEntry(
  BuildContext context,
  Store store,
  String kind,
  DateTime day, {
  Entry? existing,
  Map<String, dynamic> defaults = const {},
}) async {
  if (kind == 'finance') throw StateError('请通过对话更新账目');
  return await showDialog<bool>(
        context: context,
        builder: (_) => _Editor(store, kind, day, existing, defaults),
      ) ??
      false;
}

class _Editor extends StatefulWidget {
  const _Editor(this.store, this.kind, this.day, this.existing, this.defaults);
  final Store store;
  final String kind;
  final DateTime day;
  final Entry? existing;
  final Map<String, dynamic> defaults;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late DateTime day = widget.day;
  late final fields = {...widget.defaults, ...?widget.existing?.fields};
  final typed = <String, TextEditingController>{};
  bool saving = false;
  String? error;

  @override
  void dispose() {
    for (final controller in typed.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget text(
    String key,
    String label, {
    bool numeric = false,
    int lines = 1,
    String? example,
  }) => TextField(
    controller: typed.putIfAbsent(
      key,
      () => TextEditingController(text: fields[key]?.toString()),
    ),
    decoration: InputDecoration(labelText: label, hintText: example),
    keyboardType: numeric
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    maxLines: lines,
  );

  Widget dropdown(String key, String label, Map<String, String> choices) =>
      DropdownButtonFormField<String>(
        initialValue: fields[key] as String? ?? choices.keys.first,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final option in choices.entries)
            DropdownMenuItem(value: option.key, child: Text(option.value)),
        ],
        onChanged: (value) => setState(() => fields[key] = value),
      );

  String input(String key) => typed[key]?.text.trim() ?? '';

  Future<void> save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      fields['note'] = input('note');
      switch (widget.kind) {
        case 'meal':
          fields['slot'] ??= meals.keys.first;
          fields['kcal'] = input('kcal').isEmpty
              ? null
              : (num.tryParse(input('kcal')) ??
                    (throw const FormatException('热量应为数字')));
          for (final MapEntry(key: field, value: (label, _))
              in mealMacros.entries) {
            final value = input(field);
            fields[field] = value.isEmpty
                ? null
                : num.tryParse(value) ?? (throw FormatException('$label应为数字'));
          }
        case 'water':
          fields['ml'] = num.tryParse(input('ml'));
          fields['time'] ??=
              '${dayKey(day)}T${TimeOfDay.now().hour.toString().padLeft(2, '0')}:${TimeOfDay.now().minute.toString().padLeft(2, '0')}:00';
        case 'sleep':
          final start = _sleepTime(input('start'), shiftDay(day, -1));
          final end = _sleepTime(input('end'), day);
          fields.addAll({
            'start': start.toIso8601String(),
            'end': end.toIso8601String(),
          });
          day = end;
        case 'body':
          fields['metric'] ??= bodyMetrics.keys.first;
          fields['value'] = num.tryParse(input('value'));
        case 'period':
          fields['end'] = input('end');
        case 'profile':
          fields['field'] = input('field');
          fields['tag'] = input('tag');
        case 'workout':
          fields['title'] = input('title');
          fields['kcal'] = input('kcal').isEmpty
              ? null
              : (num.tryParse(input('kcal')) ??
                    (throw const FormatException('热量应为数字')));
        case 'activity':
          fields['title'] = input('title');
      }
      await widget.store.saveEntry(
        Entry(
          widget.existing?.id ?? newId(),
          widget.kind,
          dayKey(day),
          fields,
          revision: widget.existing?.revision ?? 0,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          error = errorText(e);
          saving = false;
        });
      }
    }
  }

  DateTime _sleepTime(String value, DateTime fallback) {
    final timeOnly = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
    final normalized = value.replaceFirst(' ', 'T');
    final time = DateTime.tryParse(
      timeOnly.hasMatch(value) ? '${dayKey(fallback)}T$value' : normalized,
    );
    if (time == null ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}T([01]\d|2[0-3]):[0-5]\d').hasMatch(
          timeOnly.hasMatch(value) ? time.toIso8601String() : normalized,
        )) {
      throw const FormatException('请输入 HH:mm 或 YYYY-MM-DD HH:mm');
    }
    if (!timeOnly.hasMatch(value)) parseDay(normalized.substring(0, 10));
    return time;
  }

  Future<void> _delete() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条记录？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() => saving = true);
    try {
      await widget.store.deleteEntry(widget.existing!);
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          error = errorText(e);
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    return AlertDialog(
      title: Text(
        '${widget.existing == null ? '记录' : '编辑'}${recordNames[kind]}',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.calendar_today_outlined),
                onPressed: saving
                    ? null
                    : () async {
                        final chosen = await pickDay(context, day);
                        if (chosen != null && mounted) {
                          setState(() => day = chosen);
                        }
                      },
                label: Text(dayKey(day)),
              ),
            ),
            if (kind == 'meal') ...[
              dropdown('slot', '餐次', meals),
              text('kcal', '热量（kcal，可留空）', numeric: true),
              for (final MapEntry(key: field, value: (label, _))
                  in mealMacros.entries)
                text(field, '$label（g，可留空）', numeric: true),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('估算热量'),
                value: fields['estimated'] == true,
                onChanged: (value) =>
                    setState(() => fields['estimated'] = value),
              ),
            ],
            if (kind == 'water') text('ml', '饮水量（mL）', numeric: true),
            if (kind == 'sleep') ...[
              text('start', '入睡（仅填时间时为前一天）', example: '23:30'),
              text('end', '醒来（仅填时间时为所选日期）', example: '07:30'),
            ],
            if (kind == 'body') ...[
              dropdown('metric', '项目', bodyMetrics),
              text(
                'value',
                fields['metric'] == 'weight' ? '测量值（kg）' : '测量值（cm）',
                numeric: true,
              ),
            ],
            if (kind == 'period') text('end', '结束日期', example: dayKey(day)),
            if (kind == 'profile') ...[
              text('field', '字段'),
              text('tag', '分类（可选）'),
            ],
            if (kind == 'workout' || kind == 'activity') text('title', '名称'),
            if (kind == 'workout')
              text('kcal', '消耗热量（kcal，可留空）', numeric: true),
            text('note', switch (kind) {
              'meal' => '餐食内容',
              'profile' => '内容',
              _ => '备注（可选）',
            }, lines: 2),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: saving ? null : _delete,
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: saving ? null : save, child: const Text('保存')),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.kind == 'period') fields['end'] ??= dayKey(day);
  }
}
