import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'edit_entry.dart';
import 'records.dart';
import 'store.dart';

const metrics = {
  'kcal': ('热量', 'kcal'),
  'water': ('饮水量', 'mL'),
  'sleep': ('睡眠时长', '小时'),
  'height': ('身高', 'cm'),
  'weight': ('体重', 'kg'),
  'chest': ('胸围', 'cm'),
  'waist': ('腰围', 'cm'),
  'hips': ('臀围', 'cm'),
  'arm': ('上臂围', 'cm'),
  'thigh': ('大腿围', 'cm'),
};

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
  bool addingWater = false;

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

  void _reload() => setState(() => records = _load());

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
    if (changed && mounted) _reload();
  }

  Future<void> _water(int ml) async {
    setState(() => addingWater = true);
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
      if (mounted) _reload();
    } on Object catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => addingWater = false);
    }
  }

  Widget _section(
    String title,
    IconData icon,
    VoidCallback add,
    List<Widget> children,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
        child: Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.only(left: 4),
              leading: Icon(icon),
              title: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              trailing: IconButton(
                tooltip: '添加$title',
                icon: const Icon(Icons.add),
                onPressed: add,
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _row(Entry entry) {
    final details = switch (entry.kind) {
      'meal' =>
        entry.fields['kcal'] == null
            ? '热量未填'
            : '${entry.fields['estimated'] == true ? '约 ' : ''}${valueText(entry.fields['kcal'])} kcal',
      'sleep' => '${entry.fields['start']} → ${entry.fields['end']}',
      _ => entry.fields['note'] as String,
    };
    final legacy = entry.fields['legacy_slot'] as String?;
    final subtitle = [
      if (details.isNotEmpty)
        details.replaceAll('T', ' ').replaceAll(':00.000', ''),
      if (legacy != null) '旧版餐次 $legacy',
    ].join(' · ');
    return ListTile(
      dense: true,
      title: Text(entry.kind == 'meal' ? entry.fields['note'] : entry.title),
      subtitle: subtitle.isEmpty ? null : Text(subtitle),
      trailing: const Icon(Icons.edit_outlined, size: 18),
      onTap: () => _edit(entry.kind, record: entry),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: records,
    builder: (context, snapshot) {
      final (entries, showPeriod) = snapshot.data ?? (<Entry>[], false);
      List<Entry> kind(String name) =>
          entries.where((entry) => entry.kind == name).toList();
      final water = kind('water')
          .fold<num>(0, (sum, entry) => sum + (entry.fields['ml'] as num));
      final loggedMeals = kind('meal');
      final kcal = trendPoints(loggedMeals, 'kcal', day, 1).first;
      final theme = Theme.of(context);
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Card(
            color: theme.colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: '前一天',
                        onPressed: () {
                          day = shiftDay(day, -1);
                          _reload();
                        },
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: TextButton(
                          onPressed: () async {
                            final value = await pickDay(context, day);
                            if (value != null && mounted) {
                              day = value;
                              _reload();
                            }
                          },
                          child: Text(
                            dayKey(day),
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '后一天',
                        onPressed: () {
                          day = shiftDay(day, 1);
                          _reload();
                        },
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    dayKey(day) == dayKey(DateTime.now()) ? '今天的日记' : '健康日记',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 8,
                    children: [
                      Text(
                        kcal.value == null
                            ? '热量  —'
                            : '热量  ${valueText(kcal.value!)} kcal${kcal.partial ? '（部分）' : ''}',
                      ),
                      Text(water == 0 ? '饮水  —' : '饮水  ${valueText(water)} mL'),
                      Text(
                        kind('sleep').isEmpty
                            ? '睡眠  —'
                            : '睡眠  ${valueText(kind('sleep').fold<double>(0, (sum, row) => sum + row.sleepHours))} 小时',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (snapshot.hasError)
            ListTile(
              title: const Text('无法读取日记'),
              trailing: TextButton(onPressed: _reload, child: const Text('重试')),
            ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator(),
          const SizedBox(height: 12),
          for (final (slot, label, icon) in [
            ('breakfast', '早餐', Icons.free_breakfast_outlined),
            ('lunch', '午餐', Icons.lunch_dining_outlined),
            ('dinner', '晚餐', Icons.dinner_dining_outlined),
            ('late_night', '夜宵', Icons.nightlight_outlined),
            ('snack', '加餐', Icons.apple_outlined),
          ])
            _section(
              label,
              icon,
              () => _edit('meal', defaults: {'slot': slot}),
              [
                for (final entry in loggedMeals.where(
                  (entry) => entry.fields['slot'] == slot,
                ))
                  _row(entry),
              ],
            ),
          _section('饮水', Icons.water_drop_outlined, () => _edit('water'), [
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                children: [
                  for (final amount in [150, 250, 500])
                    ActionChip(
                      label: Text('+$amount mL'),
                      onPressed: addingWater ? null : () => _water(amount),
                    ),
                ],
              ),
            ),
            ...kind('water').map(_row),
          ]),
          _section(
            '睡眠',
            Icons.bedtime_outlined,
            () => _edit('sleep'),
            kind('sleep').map(_row).toList(),
          ),
          _section(
            '身体测量',
            Icons.monitor_weight_outlined,
            () => _edit('body'),
            kind('body').map(_row).toList(),
          ),
          if (showPeriod)
            _section(
              '经期',
              Icons.calendar_month_outlined,
              () => _edit('period'),
              kind('period').map(_row).toList(),
            ),
          const SizedBox(height: 20),
          Text('趋势', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          for (final (id, meta) in metrics.entries.map(
            (value) => (value.key, value.value),
          ))
            ListTile(
              leading: const Icon(Icons.show_chart),
              title: Text(meta.$1),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => TrendScreen(widget.store, id, day),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class TrendScreen extends StatefulWidget {
  const TrendScreen(this.store, this.metric, this.end, {super.key});
  final Store store;
  final String metric;
  final DateTime end;

  @override
  State<TrendScreen> createState() => _TrendScreenState();
}

class _TrendScreenState extends State<TrendScreen> {
  int days = 7;
  int? selected;
  late final records = widget.store.entries(
    from: dayKey(shiftDay(widget.end, -89)),
    to: dayKey(widget.end),
  );

  @override
  Widget build(BuildContext context) {
    final (label, unit) = metrics[widget.metric]!;
    return Scaffold(
      appBar: AppBar(title: Text('$label趋势')),
      body: FutureBuilder(
        future: records,
        builder: (context, snapshot) {
          final points = trendPoints(
            snapshot.data ?? [],
            widget.metric,
            widget.end,
            days,
          );
          final active = selected == null ? null : points[selected!];
          final theme = Theme.of(context);
          return ListView(
            padding: const EdgeInsets.all(18),
            children: [
              SegmentedButton<int>(
                segments: [
                  for (final period in [7, 30, 90])
                    ButtonSegment(value: period, label: Text('$period 天')),
                ],
                selected: {days},
                onSelectionChanged: (value) => setState(() {
                  days = value.single;
                  selected = null;
                }),
              ),
              const SizedBox(height: 20),
              if (snapshot.hasError) const Text('无法读取趋势'),
              if (snapshot.connectionState == ConnectionState.waiting)
                const LinearProgressIndicator(),
              if (snapshot.hasData &&
                  points.every((point) => point.value == null))
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('此区间没有可绘制的数据'),
                ),
              Semantics(
                label: '$label折线图',
                child: LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    onTapUp: (tap) => setState(() {
                      selected =
                          ((tap.localPosition.dx - 14) /
                                  math.max(1, box.maxWidth - 28) *
                                  (days - 1))
                              .round()
                              .clamp(0, days - 1);
                    }),
                    child: CustomPaint(
                      size: const Size(double.infinity, 200),
                      painter: _Chart(
                        points,
                        theme.colorScheme.primary,
                        theme.colorScheme.outlineVariant,
                        selected,
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(points.first.day), Text(points.last.day)],
              ),
              if (active != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '${active.day} · ${active.value == null ? '无数据' : '${valueText(active.value!)} $unit'}${active.partial ? '（部分）' : ''}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              for (final point in points.reversed.where(
                (point) => point.value != null || point.partial,
              ))
                ListTile(
                  dense: true,
                  title: Text(point.day),
                  trailing: Text(
                    '${point.value == null ? '—' : '${valueText(point.value!)} $unit'}${point.partial ? '（部分）' : ''}',
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Chart extends CustomPainter {
  _Chart(this.points, this.accent, this.grid, this.selected);
  final List<TrendPoint> points;
  final Color accent;
  final Color grid;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final data = points
        .map((point) => point.value)
        .whereType<double>()
        .toList();
    final low = data.isEmpty ? 0.0 : data.reduce(math.min);
    final high = data.isEmpty ? 1.0 : data.reduce(math.max);
    final baseline = high == low ? low - 1 : low;
    final range = high == low ? 2.0 : high - low;
    final gridPaint = Paint()..color = grid;
    final linePaint = Paint()
      ..color = accent
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i <= 4; i++) {
      final y = 14 + (size.height - 28) * i / 4;
      canvas.drawLine(Offset(14, y), Offset(size.width - 14, y), gridPaint);
    }
    Offset? previous;
    for (var index = 0; index < points.length; index++) {
      final x = 14 + (size.width - 28) * index / (points.length - 1);
      if (selected == index) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, size.height),
          gridPaint..strokeWidth = 2,
        );
      }
      final value = points[index].value;
      if (value == null) {
        previous = null;
        continue;
      }
      final point = Offset(
        x,
        size.height - 14 - (size.height - 28) * (value - baseline) / range,
      );
      if (previous != null) canvas.drawLine(previous, point, linePaint);
      canvas.drawCircle(point, selected == index ? 5 : 2.8, linePaint);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(covariant _Chart oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.selected != selected ||
      oldDelegate.accent != accent ||
      oldDelegate.grid != grid;
}
