import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'chat_project.dart';
import 'finance_records.dart';
import 'records.dart';
import 'store.dart';

class ProjectOverview extends StatefulWidget {
  const ProjectOverview(
    this.store,
    this.project, {
    super.key,
    required this.refresh,
  });

  final Store store;
  final ChatProject project;
  final int refresh;

  @override
  State<ProjectOverview> createState() => _ProjectOverviewState();
}

class _ProjectOverviewState extends State<ProjectOverview> {
  var today = DateTime.now();
  late Future<List<Entry>> rows = _load();

  Future<List<Entry>> _load() {
    final latest = dayKey(today);
    return switch (widget.project) {
      ChatProject.health => widget.store.entries(from: latest, to: latest),
      ChatProject.finance => widget.store.entries(
        kind: 'finance',
        from: dayKey(DateTime(today.year, today.month - 5)),
        to: latest,
      ),
      ChatProject.general => Future.value(const []),
    };
  }

  @override
  void didUpdateWidget(covariant ProjectOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) {
      today = DateTime.now();
      rows = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Entry>>(
    future: rows,
    builder: (context, snapshot) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: switch (snapshot.connectionState) {
            ConnectionState.waiting when !snapshot.hasData =>
              const LinearProgressIndicator(),
            _ when snapshot.hasError => TextButton(
              onPressed: () => setState(() {
                rows = _load();
              }),
              child: const Text('无法读取项目概览，点击重试'),
            ),
            _ =>
              widget.project == ChatProject.health
                  ? _HealthToday(today, snapshot.data ?? const [])
                  : _FinanceOverview(today, snapshot.data ?? const []),
          },
        ),
      );
    },
  );
}

class _HealthToday extends StatelessWidget {
  const _HealthToday(this.today, this.rows);
  final DateTime today;
  final List<Entry> rows;

  @override
  Widget build(BuildContext context) {
    final energy = trendPoints(rows, 'kcal', today, 1).single;
    final water = trendPoints(rows, 'water', today, 1).single.value;
    final sleep = trendPoints(rows, 'sleep', today, 1).single.value;
    final exercise = totalFor(
      rows.where((row) => row.kind == 'workout'),
      (row) => row.fields['kcal'],
    );
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('今日健康', style: theme.textTheme.titleMedium)),
            Text(dayKey(today), style: theme.textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            Text('餐食 ${rows.where((row) => row.kind == 'meal').length} 条'),
            Text(
              '热量 ${energy.value == null ? '—' : '${valueText(energy.value!)} kcal${energy.partial ? '（部分）' : ''}'}',
            ),
            Text('饮水 ${water == null ? '—' : '${valueText(water)} mL'}'),
            Text('睡眠 ${sleep == null ? '—' : '${valueText(sleep)} 小时'}'),
            Text(
              '锻炼 ${exercise.value == null ? '—' : '${valueText(exercise.value!)} kcal${exercise.partial ? '（部分）' : ''}'}',
            ),
          ],
        ),
      ],
    );
  }
}

class _FinanceOverview extends StatefulWidget {
  const _FinanceOverview(this.today, this.rows);
  final DateTime today;
  final List<Entry> rows;

  @override
  State<_FinanceOverview> createState() => _FinanceOverviewState();
}

class _FinanceOverviewState extends State<_FinanceOverview> {
  String? currency;
  int selectedMonth = 5;

  @override
  Widget build(BuildContext context) {
    final available =
        widget.rows
            .map((row) => row.fields['currency'] as String)
            .toSet()
            .toList()
          ..sort();
    final code = available.contains(currency)
        ? currency!
        : available.contains('CNY')
        ? 'CNY'
        : (available.firstOrNull ?? 'CNY');
    final months = financeMonths(widget.rows, widget.today, code);
    final current = months[selectedMonth];
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final incomeColor = dark ? Colors.green.shade300 : Colors.green.shade800;
    final expenseColor = dark ? Colors.red.shade300 : Colors.red.shade800;
    final text = Theme.of(context).textTheme;
    final hasData = months.any((month) => month.totals != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('近 6 个月收支', style: text.titleMedium)),
            if (available.length > 1)
              DropdownButton<String>(
                isDense: true,
                value: code,
                items: [
                  for (final choice in available)
                    DropdownMenuItem(value: choice, child: Text(choice)),
                ],
                onChanged: (value) => setState(() => currency = value),
              )
            else
              Text(code, style: text.bodySmall),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [_Legend(incomeColor, '收入'), _Legend(expenseColor, '支出')],
        ),
        const SizedBox(height: 4),
        Semantics(
          label: '近六个月收入及支出折线图',
          child: CustomPaint(
            size: const Size(double.infinity, 94),
            painter: _FinanceLines(
              months,
              selectedMonth,
              gridColor: colors.outlineVariant,
              incomeColor: incomeColor,
              expenseColor: expenseColor,
            ),
          ),
        ),
        Row(
          children: [
            for (final (index, month) in months.indexed)
              Expanded(
                child: Semantics(
                  selected: index == selectedMonth,
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setState(() => selectedMonth = index),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        '${month.month.month}月',
                        textAlign: TextAlign.center,
                        style: text.labelSmall?.copyWith(
                          color: index == selectedMonth ? colors.primary : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        Text(
          !hasData
              ? '近 6 个月暂无账目'
              : (current.totals == null
                    ? '${monthKey(current.month)} 暂无账目'
                    : '${monthKey(current.month)} · 收入 ${amountText(current.totals!.income, code)} · 支出 ${amountText(current.totals!.expense, code)}'),
          style: text.bodySmall,
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.label);
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 12, height: 3, color: color),
      const SizedBox(width: 5),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _FinanceLines extends CustomPainter {
  _FinanceLines(
    this.months,
    this.selected, {
    required this.gridColor,
    required this.incomeColor,
    required this.expenseColor,
  });

  final List<FinanceMonth> months;
  final int selected;
  final Color gridColor;
  final Color incomeColor;
  final Color expenseColor;

  @override
  void paint(Canvas canvas, Size size) {
    final padding = size.width / (months.length * 2);
    final bottom = size.height - 5;
    final grid = Paint()..color = gridColor;
    double x(int index) => padding * (1 + index * 2);
    for (var i = 0; i < 3; i++) {
      final y = 5 + (bottom - 5) * i / 2;
      canvas.drawLine(
        Offset(padding, y),
        Offset(size.width - padding, y),
        grid,
      );
    }
    canvas.drawLine(Offset(x(selected), 5), Offset(x(selected), bottom), grid);

    final maxValue = months.fold<int>(
      1,
      (high, month) => math.max(
        high,
        math.max(month.totals?.income ?? 0, month.totals?.expense ?? 0),
      ),
    );
    void series(Color color, int Function(FinanceTotal) value) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      Offset? previous;
      for (final (index, month) in months.indexed) {
        final totals = month.totals;
        if (totals == null) {
          previous = null;
          continue;
        }
        final point = Offset(
          x(index),
          bottom - (bottom - 5) * value(totals) / maxValue,
        );
        if (previous != null) canvas.drawLine(previous, point, paint);
        canvas.drawCircle(point, index == selected ? 4 : 2.5, paint);
        previous = point;
      }
    }

    series(incomeColor, (totals) => totals.income);
    series(expenseColor, (totals) => totals.expense);
  }

  @override
  bool shouldRepaint(covariant _FinanceLines oldDelegate) =>
      oldDelegate.months != months ||
      oldDelegate.selected != selected ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.incomeColor != incomeColor ||
      oldDelegate.expenseColor != expenseColor;
}
