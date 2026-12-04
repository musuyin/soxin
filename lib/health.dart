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

  Future<void> _water(int ml) async {
    try {
      final now = DateTime.now();
      final time = DateTime(
        day.year,
        day.month,
        day.day,
        now.hour,
        now.minute,
        now.second,
      );
      await widget.store.saveEntry(
        Entry(newId(), 'water', dayKey(day), {
          'ml': ml,
          'time': time.toIso8601String(),
        }),
      );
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
    if (entries.isEmpty && kind != 'water') {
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
              if (kind == 'water')
                Wrap(
                  spacing: 8,
                  children: [
                    for (final amount in [150, 250, 500])
                      ActionChip(
                        label: Text('$amount mL'),
                        onPressed: () {
                          Navigator.pop(sheet);
                          _water(amount);
                        },
                      ),
                  ],
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                  children: [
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
            : '${entry.fields['estimated'] == true ? '约 ' : ''}${valueText(entry.fields['kcal'])} kcal',
      'sleep' => '${entry.fields['start']} → ${entry.fields['end']}',
      _ => entry.fields['note'] as String,
    };
    return [
      entry.day,
      if (details.isNotEmpty)
        details.replaceAll('T', ' ').replaceAll(':00.000', ''),
      if (entry.fields['legacy_slot'] case final String legacy) '旧版餐次 $legacy',
    ].join(' · ');
  }

  String _mealSummary(List<Entry> entries) => switch (entries.length) {
    0 => '—',
    1 => entries.single.fields['note'] as String,
    final count => '$count 条',
  };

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
      final water = kind('water');
      final sleep = kind('sleep');
      final waterTotal = water.fold<num>(
        0,
        (sum, row) => sum + (row.fields['ml'] as num),
      );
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
          _DiaryGrid(
            meals: [
              for (final slot in meals.entries)
                _mealTile(slot.key, slot.value, loggedMeals, ready),
            ],
            drinksAndSleep: [
              _DiaryTile(
                '饮水',
                water.isEmpty ? '—' : '${valueText(waterTotal)} mL',
                ready ? () => _openRecords('饮水', 'water', water) : null,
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
              bodyMetrics[metric]!,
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
      _mealSummary(rows),
      ready
          ? () => _openRecords(label, 'meal', rows, defaults: {'slot': key})
          : null,
    );
  }
}

class _DiaryGrid extends StatelessWidget {
  const _DiaryGrid({required this.meals, required this.drinksAndSleep});

  final List<_DiaryTile> meals;
  final List<_DiaryTile> drinksAndSleep;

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
                  row(drinksAndSleep),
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
