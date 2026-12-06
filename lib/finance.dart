import 'package:flutter/material.dart';

import 'donut_chart.dart';
import 'edit_entry.dart';
import 'finance_records.dart';
import 'records.dart';
import 'store.dart';

class FinanceScreen extends StatefulWidget {
  const FinanceScreen(this.store, {super.key, required this.refresh});
  final Store store;
  final int refresh;

  @override
  State<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends State<FinanceScreen> {
  late DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  String currency = 'CNY';
  late Future<List<Entry>> records = _load();

  @override
  void didUpdateWidget(covariant FinanceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) records = _load();
  }

  Future<List<Entry>> _load() => widget.store.entries(
    kind: 'finance',
    from: dayKey(month),
    to: dayKey(DateTime(month.year, month.month + 1, 0)),
  );

  void _reload() => setState(() {
    records = _load();
  });

  void _move(int delta) {
    month = DateTime(month.year, month.month + delta);
    _reload();
  }

  Future<void> _details(FinanceCategory category) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView.builder(
        itemCount: category.entries.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return ListTile(
              title: Text(
                category.name,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              subtitle: Text(
                '本月合计 · $currency ${amountText(category.minor, currency)}',
              ),
            );
          }
          final row = category.entries[index - 1];
          return ListTile(
            title: Text(amountText(row.fields['minor'], currency)),
            subtitle: Text(
              [
                row.day,
                if (row.fields['note'] case final String note
                    when note.isNotEmpty)
                  note,
                if (row.fields['legacy_details'] case final List details)
                  for (final item in details)
                    '旧版明细 ${item['label']} · ${item['amountMinor'] == null ? '金额未填' : amountText(item['amountMinor'], currency)}',
              ].join('\n'),
            ),
          );
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: records,
    builder: (context, snapshot) {
      final ready =
          snapshot.connectionState == ConnectionState.done && snapshot.hasData;
      final all = ready ? snapshot.data! : <Entry>[];
      final codes = <String>{
        'CNY',
        ...currencies.keys,
        currency,
        ...all.map((row) => row.fields['currency'] as String),
      };
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '上个月',
                onPressed: () => _move(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () async {
                    final value = await pickDay(context, month);
                    if (value != null && mounted) {
                      month = DateTime(value.year, value.month);
                      _reload();
                    }
                  },
                  child: Text('${month.year} 年 ${month.month} 月'),
                ),
              ),
              IconButton(
                tooltip: '下个月',
                onPressed: () => _move(1),
                icon: const Icon(Icons.chevron_right),
              ),
              const SizedBox(width: 8),
              DropdownButton(
                value: currency,
                items: [
                  for (final code in codes)
                    DropdownMenuItem(value: code, child: Text(code)),
                ],
                onChanged: (value) => setState(() => currency = value!),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (snapshot.connectionState == ConnectionState.done &&
              snapshot.hasError)
            ListTile(
              title: const Text('无法读取账目'),
              trailing: TextButton(onPressed: _reload, child: const Text('重试')),
            ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator(),
          if (ready)
            ..._statement(
              context,
              all.where((row) => row.fields['currency'] == currency).toList(),
            ),
        ],
      );
    },
  );

  List<Widget> _statement(BuildContext context, List<Entry> rows) {
    if (rows.isEmpty) {
      return [
        Card(
          child: ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('本月暂无记录'),
            subtitle: Text('$currency · ${month.year} 年 ${month.month} 月'),
          ),
        ),
      ];
    }
    final totals = financeTotal(rows);
    return [
      Card(
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('本月结余'),
              Text(
                '$currency ${amountText(totals.net, currency)}',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  Text('收入  ${amountText(totals.income, currency)}'),
                  Text('支出  ${amountText(totals.expense, currency)}'),
                ],
              ),
            ],
          ),
        ),
      ),
      for (final (direction, label, total) in [
        ('expense', '支出分类', totals.expense),
        ('income', '收入分类', totals.income),
      ])
        if (financeCategories(rows, direction) case final categories
            when categories.isNotEmpty)
          _categoryChart(context, label, total, categories),
    ];
  }

  Widget _categoryChart(
    BuildContext context,
    String label,
    int total,
    List<FinanceCategory> categories,
  ) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(4, 12, 4, 0),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          children: [
            Text(label, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            DonutChart(
              values: [for (final category in categories) category.minor],
              center: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('本月合计 · $currency', style: theme.textTheme.labelMedium),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      amountText(total, currency),
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final (index, category) in categories.indexed)
              ListTile(
                dense: true,
                horizontalTitleGap: 12,
                minLeadingWidth: 0,
                leading: Icon(Icons.circle, size: 10, color: donutColor(index)),
                title: Text(category.name),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(amountText(category.minor, currency)),
                    const SizedBox(width: 12),
                    Text(shareText(category.minor, total)),
                    const Icon(Icons.chevron_right, size: 16),
                  ],
                ),
                onTap: () => _details(category),
              ),
          ],
        ),
      ),
    );
  }
}
