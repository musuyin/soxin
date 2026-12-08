import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'edit_entry.dart';
import 'health_trends.dart';
import 'records.dart';
import 'store.dart';

class HealthScreen extends StatefulWidget {
  const HealthScreen(this.store, {super.key, required this.refresh});
  final Store store;
  final int refresh;

  @override
  State<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends State<HealthScreen> {
  DateTime day = DateTime.now();
  late Future<(List<Entry>, bool)> records = _load();
  int edits = 0;

  @override
  void didUpdateWidget(covariant HealthScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) records = _load();
  }

  Future<(List<Entry>, bool)> _load() async {
    final date = dayKey(day);
    final settings = await widget.store.preferences();
    final showPeriod = switch (settings['period_visibility']) {
      'show' => true,
      'hide' => false,
      _ => settings['sex'] == 'female',
    };
    final rows = await widget.store.entries(from: date, to: date);
    return (
      [
        ...rows.where((row) => row.kind != 'period'),
        if (showPeriod) ...await widget.store.periodsOn(date),
      ],
      showPeriod,
    );
  }

  void _setDay(DateTime date) => setState(() {
    day = date;
    records = _load();
  });

  void _saved() => setState(() {
    edits++;
    records = _load();
  });

  Future<void> _edit(
    String kind, {
    Entry? record,
    Map<String, dynamic> defaults = const {},
  }) async {
    final changed = await editEntry(
      context,
      widget.store,
      kind,
      record == null ? day : parseDay(record.day),
      existing: record,
      defaults: defaults,
    );
    if (changed && mounted) _saved();
  }

  Future<void> _water(num total) async {
    final date = dayKey(day);
    final form = GlobalKey<FormState>();
    var value = total.toString();
    final change = await showDialog<(num, bool)>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('当日饮水'),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: value,
                decoration: const InputDecoration(labelText: '当日总量（mL）'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (text) => value = text,
                validator: (text) {
                  final ml = num.tryParse(text?.trim() ?? '');
                  return ml == null || !ml.isFinite || ml < 0 || ml > 100000
                      ? '请输入 0–100000 mL'
                      : null;
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final amount in [150, 250, 500])
                    ActionChip(
                      label: Text('+$amount mL'),
                      onPressed: () => Navigator.pop(dialog, (amount, true)),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(dialog, (num.parse(value.trim()), false));
              }
            },
            child: const Text('保存总量'),
          ),
        ],
      ),
    );
    if (change == null || !mounted) return;
    try {
      await widget.store.changeWater(date, change.$1, add: change.$2);
      if (mounted) _saved();
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Future<void> _openRecords(
    String label,
    String kind,
    List<Entry> entries, {
    Map<String, dynamic> defaults = const {},
  }) async {
    if (entries.isEmpty && kind != 'workout') {
      await _edit(kind, defaults: defaults);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: 0.7,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(label, style: Theme.of(sheet).textTheme.titleLarge),
                    if (!legacyBodyMetrics.containsKey(defaults['metric']))
                      TextButton(
                        onPressed: () {
                          Navigator.pop(sheet);
                          _edit(kind, defaults: defaults);
                        },
                        child: const Text('新增记录'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                  children: [
                    if (entries.isEmpty)
                      const ListTile(title: Text('当天暂无锻炼记录')),
                    for (final entry in entries)
                      ListTile(
                        title: Text(
                          entry.kind == 'meal'
                              ? entry.fields['note']
                              : entry.title,
                        ),
                        subtitle: Text(_details(entry)),
                        trailing: const Icon(Icons.edit_outlined, size: 18),
                        onTap: () {
                          Navigator.pop(sheet);
                          _edit(kind, record: entry);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _details(Entry entry) {
    final details = switch (entry.kind) {
      'meal' =>
        entry.fields['kcal'] == null
            ? '热量未填'
            : '${valueText(entry.fields['kcal'])} kcal${entry.fields['estimated'] == true ? '（估算）' : ''}',
      'sleep' => '${entry.fields['start']} → ${entry.fields['end']}',
      'workout' => [
        if (entry.fields['kcal'] case final num kcal)
          '${valueText(kcal)} kcal'
        else
          '热量未填',
        if (entry.fields['note'] != '') entry.fields['note'],
      ].join(' · '),
      _ => entry.fields['note'] as String,
    };
    return [
      entry.day,
      if (details.isNotEmpty)
        details.replaceAll('T', ' ').replaceAll(':00.000', ''),
      if (entry.kind == 'meal' && mealMacroText(entry).isNotEmpty)
        mealMacroText(entry),
      if (entry.fields['legacy_slot'] case final String legacy) '旧版餐次 $legacy',
    ].join(' · ');
  }

  String _energy(Iterable<Entry> entries) {
    final total = totalFor(entries, (row) => row.fields['kcal']);
    if (total.value == null) return '—';
    return valueText(total.value!);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: records,
    builder: (context, snapshot) {
      final ready =
          snapshot.connectionState == ConnectionState.done && snapshot.hasData;
      final (entries, showPeriod) = ready ? snapshot.data! : (<Entry>[], false);
      List<Entry> kind(String name) =>
          entries.where((entry) => entry.kind == name).toList();
      final loggedMeals = kind('meal');
      final water = kind('water').firstOrNull;
      final sleep = kind('sleep');
      final workout = kind('workout');
      final waterTotal = water?.fields['ml'] as num?;
      final sleepTotal = sleep.fold<double>(
        0,
        (sum, row) => sum + row.sleepHours,
      );
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '前一天',
                onPressed: () => _setDay(shiftDay(day, -1)),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () async {
                    final value = await pickDay(context, day);
                    if (value != null && mounted) _setDay(value);
                  },
                  child: Text(
                    dayKey(day),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              IconButton(
                tooltip: '后一天',
                onPressed: () => _setDay(shiftDay(day, 1)),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 4, bottom: 4),
            child: Text(
              '热量单位 kcal',
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          _DiaryGrid(
            meals: [
              for (final slot in meals.entries)
                _mealTile(slot.key, slot.value, loggedMeals, ready),
            ],
            dailyTotals: [
              _DiaryTile(
                '饮水',
                waterTotal == null ? '—' : '${valueText(waterTotal)} mL',
                ready ? () => _water(waterTotal ?? 0) : null,
              ),
              _DiaryTile(
                '锻炼消耗',
                _energy(workout),
                ready ? () => _openRecords('当日锻炼', 'workout', workout) : null,
              ),
              _DiaryTile(
                '睡眠',
                sleep.isEmpty ? '—' : '${valueText(sleepTotal)} 小时',
                ready ? () => _openRecords('睡眠', 'sleep', sleep) : null,
              ),
            ],
          ),
          if (snapshot.hasError)
            ListTile(
              title: const Text('无法读取日记'),
              trailing: TextButton(
                onPressed: () => _setDay(day),
                child: const Text('重试'),
              ),
            ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator(),
          if (showPeriod)
            ListTile(
              leading: const Icon(Icons.calendar_month_outlined),
              title: const Text('经期'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openRecords('经期', 'period', kind('period')),
            ),
          const SizedBox(height: 20),
          HealthTrends(
            widget.store,
            end: day,
            refresh: (widget.refresh, edits),
            onBodyRecords: (metric, rows) => _openRecords(
              allBodyMetrics[metric]!,
              'body',
              rows,
              defaults: {'metric': metric},
            ),
          ),
        ],
      );
    },
  );

  _DiaryTile _mealTile(
    String key,
    String label,
    List<Entry> meals,
    bool ready,
  ) {
    final rows = meals.where((entry) => entry.fields['slot'] == key).toList();
    return _DiaryTile(
      label,
      _energy(rows),
      ready
          ? () => _openRecords(label, 'meal', rows, defaults: {'slot': key})
          : null,
    );
  }
}

class _DiaryGrid extends StatelessWidget {
  const _DiaryGrid({required this.meals, required this.dailyTotals});

  final List<_DiaryTile> meals;
  final List<_DiaryTile> dailyTotals;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Material(
          color: colors.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(16),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final scaledText = MediaQuery.textScalerOf(context).scale(14);
              final rowHeight = math.max(
                (box.maxWidth - meals.length + 1) / meals.length,
                scaledText * 2 + 16,
              );
              Widget row(List<_DiaryTile> tiles) => SizedBox(
                height: rowHeight,
                child: Row(
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0)
                        VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: colors.outlineVariant,
                        ),
                      Expanded(child: tiles[i]),
                    ],
                  ],
                ),
              );
              return Column(
                children: [
                  row(meals),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: colors.outlineVariant,
                  ),
                  row(dailyTotals),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DiaryTile extends StatelessWidget {
  const _DiaryTile(this.label, this.value, this.onTap);

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge,
            ),
          ],
        ),
      ),
    );
  }
}
