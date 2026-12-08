import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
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
  late TimeOfDay bedtime;
  late TimeOfDay wakeTime;
  int? bedtimeDayOffset;
  final typed = <String, TextEditingController>{};
  bool saving = false;
  String? error;

  int get inferredBedtimeOffset => bedtime.compareTo(wakeTime) > 0 ? -1 : 0;

  DateTime get bedtimeDay =>
      shiftDay(day, bedtimeDayOffset ?? inferredBedtimeOffset);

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
          fields['start'] = _sleepTimestamp('start', bedtimeDay, bedtime);
          fields['end'] = _sleepTimestamp('end', day, wakeTime);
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

  DateTime? _originalSleepTime(String key) {
    final value = (widget.existing?.fields ?? widget.defaults)[key] as String?;
    // Read the recorded wall time even when an imported timestamp has an offset.
    if (value == null) return null;
    final zone = RegExp(r'(?:[zZ]|[+-]\d{2}(?::?\d{2})?)$').firstMatch(value);
    return DateTime.tryParse(
      zone != null && zone.start > 10 ? value.substring(0, zone.start) : value,
    );
  }

  String _sleepTimestamp(String key, DateTime date, TimeOfDay time) {
    final original = _originalSleepTime(key);
    if (original != null &&
        dayKey(original) == dayKey(date) &&
        TimeOfDay.fromDateTime(original) == time) {
      return (widget.existing?.fields ?? widget.defaults)[key] as String;
    }
    return DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).toIso8601String();
  }

  int _dayOffset(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  Future<void> _pickSleepTime({required bool start}) async {
    final current = start ? bedtime : wakeTime;
    var chosen = current;
    final label = start ? '入睡时间' : '醒来时间';
    final result = await showDialog<TimeOfDay>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: SizedBox(
          width: 240,
          height: 168,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.time,
            use24hFormat: true,
            initialDateTime: DateTime(2000, 1, 1, current.hour, current.minute),
            onDateTimeChanged: (value) =>
                chosen = TimeOfDay.fromDateTime(value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, chosen),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (start) {
        bedtime = result;
      } else {
        wakeTime = result;
      }
      error = null;
    });
  }

  Widget _sleepTimeTile(String label, TimeOfDay time, {required bool start}) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: start
            ? Text(
                bedtimeDayOffset == null && inferredBedtimeOffset == -1
                    ? '${dayKey(bedtimeDay)}（前一天）'
                    : dayKey(bedtimeDay),
              )
            : null,
        trailing: Text(
          MaterialLocalizations.of(context)
              .formatTimeOfDay(time, alwaysUse24HourFormat: true),
        ),
        onTap: saving ? null : () => _pickSleepTime(start: start),
      );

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
                label: Text(
                  kind == 'sleep' ? '醒来日期 ${dayKey(day)}' : dayKey(day),
                ),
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
              _sleepTimeTile('入睡时间', bedtime, start: true),
              _sleepTimeTile('醒来时间', wakeTime, start: false),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: saving
                      ? null
                      : () async {
                          final chosen = await pickDay(context, bedtimeDay);
                          if (chosen == null || !mounted) return;
                          setState(() {
                            final offset = _dayOffset(day, chosen);
                            bedtimeDayOffset = offset == inferredBedtimeOffset
                                ? null
                                : offset;
                            error = null;
                          });
                        },
                  child: const Text('调整入睡日期'),
                ),
              ),
            ],
            if (kind == 'body') ...[
              dropdown('metric', '项目', {
                ...bodyMetrics,
                for (final option in legacyBodyMetrics.entries)
                  if (widget.existing?.fields['metric'] == option.key)
                    option.key: option.value,
              }),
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
    if (widget.kind == 'sleep') {
      final start = _originalSleepTime('start');
      final end = _originalSleepTime('end');
      bedtime = start == null
          ? const TimeOfDay(hour: 23, minute: 0)
          : TimeOfDay.fromDateTime(start);
      wakeTime = end == null
          ? const TimeOfDay(hour: 7, minute: 0)
          : TimeOfDay.fromDateTime(end);
      if (start != null) {
        final offset = _dayOffset(day, start);
        if (offset != inferredBedtimeOffset) bedtimeDayOffset = offset;
      }
    }
  }
}
