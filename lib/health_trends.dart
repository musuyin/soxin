import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'records.dart';
import 'store.dart';

const _metrics = {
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

enum _Range {
  week('7 天'),
  month('30 天'),
  quarter('3 个月');

  const _Range(this.label);
  final String label;

  DateTime start(DateTime end) => switch (this) {
    week => shiftDay(end, -6),
    month => shiftDay(end, -29),
    quarter => DateTime(
      end.year,
      end.month - 3,
      math.min(end.day, DateTime(end.year, end.month - 2, 0).day),
    ),
  };
}

class HealthTrends extends StatefulWidget {
  const HealthTrends(
    this.store, {
    super.key,
    required this.end,
    required this.refresh,
    required this.onBodyRecords,
  });

  final Store store;
  final DateTime end;
  final (int, int) refresh;
  final void Function(String metric, List<Entry> rows) onBodyRecords;

  @override
  State<HealthTrends> createState() => _HealthTrendsState();
}

class _HealthTrendsState extends State<HealthTrends>
    with AutomaticKeepAliveClientMixin {
  _Range range = _Range.quarter;
  late Future<(String?, List<Entry>)> records = _load();

  @override
  bool get wantKeepAlive => true;

  @override
  void didUpdateWidget(covariant HealthTrends oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.end != widget.end || oldWidget.refresh != widget.refresh) {
      records = _load();
    }
  }

  Future<(String?, List<Entry>)> _load() async {
    final from = dayKey(_Range.quarter.start(widget.end));
    final to = dayKey(widget.end);
    final (first, rows) = await (
      widget.store.firstHealthTrendDay(),
      Future.wait([
        for (final kind in ['meal', 'water', 'sleep', 'body'])
          widget.store.entries(kind: kind, from: from, to: to),
      ]),
    ).wait;
    return (first, rows.expand((group) => group).toList());
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('趋势', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        SegmentedButton<_Range>(
          showSelectedIcon: false,
          segments: [
            for (final choice in _Range.values)
              ButtonSegment(value: choice, label: Text(choice.label)),
          ],
          selected: {range},
          onSelectionChanged: (value) => setState(() => range = value.single),
        ),
        const SizedBox(height: 8),
        FutureBuilder(
          future: records,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return ListTile(
                title: const Text('无法读取趋势'),
                trailing: TextButton(
                  onPressed: () => setState(() => records = _load()),
                  child: const Text('重试'),
                ),
              );
            }
            final (first, entries) = snapshot.data!;
            final end = dayKey(widget.end);
            final requestedStart = dayKey(range.start(widget.end));
            final start =
                first != null &&
                    first.compareTo(requestedStart) > 0 &&
                    first.compareTo(end) <= 0
                ? first
                : requestedStart;
            // Count calendar dates independently of daylight saving changes.
            final days =
                DateTime.parse('${end}T00:00:00Z')
                    .difference(DateTime.parse('${start}T00:00:00Z'))
                    .inDays +
                1;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final MapEntry(key: metric, value: (label, unit))
                    in _metrics.entries)
                  _TrendCard(
                    key: ValueKey((metric, start, end)),
                    label: label,
                    unit: unit,
                    points: trendPoints(entries, metric, widget.end, days),
                    onOpenRecords: bodyMetrics.containsKey(metric)
                        ? () => widget.onBodyRecords(metric, [
                            for (final row in entries)
                              if (row.kind == 'body' &&
                                  row.fields['metric'] == metric &&
                                  row.day.compareTo(start) >= 0)
                                row,
                          ])
                        : null,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _TrendCard extends StatefulWidget {
  const _TrendCard({
    super.key,
    required this.label,
    required this.unit,
    required this.points,
    required this.onOpenRecords,
  });

  final String label;
  final String unit;
  final List<TrendPoint> points;
  final VoidCallback? onOpenRecords;

  @override
  State<_TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends State<_TrendCard> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final points = widget.points;
    final latest = points.lastWhere(
      (point) => point.value != null || point.partial,
      orElse: () => points.last,
    );
    final hasData = latest.value != null || latest.partial;
    final active = selected == null ? latest : points[selected!];
    final value = active.value;
    final detail = value == null ? '—' : '${valueText(value)} ${widget.unit}';
    final dateStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.label, style: theme.textTheme.titleSmall),
                ),
                if (widget.onOpenRecords != null)
                  IconButton(
                    tooltip: '${widget.label}记录',
                    onPressed: widget.onOpenRecords,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                  ),
              ],
            ),
            if (!hasData)
              Text('此区间没有记录', style: dateStyle)
            else ...[
              Text(
                '${active.day} · $detail${active.partial ? '（部分）' : ''}',
                style: theme.textTheme.bodySmall,
              ),
              Semantics(
                label: '${widget.label}折线图',
                child: LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (tap) => setState(() {
                      selected =
                          ((tap.localPosition.dx - 14) /
                                  math.max(1, box.maxWidth - 28) *
                                  (points.length - 1))
                              .round()
                              .clamp(0, points.length - 1);
                    }),
                    child: CustomPaint(
                      size: const Size(double.infinity, 104),
                      painter: _Chart(
                        points,
                        colors.primary,
                        colors.outlineVariant,
                        selected,
                      ),
                    ),
                  ),
                ),
              ),
              if (points.length == 1)
                Center(child: Text(points.single.day, style: dateStyle))
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(child: Text(points.first.day, style: dateStyle)),
                    Flexible(
                      child: Text(
                        points.last.day,
                        style: dateStyle,
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
            ],
          ],
        ),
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
      final x = points.length == 1
          ? size.width / 2
          : 14 + (size.width - 28) * index / (points.length - 1);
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
