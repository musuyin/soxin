import 'package:flutter/material.dart';

import 'edit_entry.dart';
import 'finance_records.dart';
import 'records.dart';
import 'store.dart';

class FinanceScreen extends StatefulWidget {
  const FinanceScreen(
    this.store, {
    super.key,
    required this.refresh,
    required this.onOpenChat,
  });
  final Store store;
  final int refresh;
  final VoidCallback onOpenChat;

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

  void _reload() => setState(() => records = _load());

  void _move(int delta) {
    month = DateTime(month.year, month.month + delta);
    _reload();
  }

  Future<void> _details(
    String category,
    List<Entry> entries,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        children: [
          ListTile(
            title: Text(
              category,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          for (final row in entries)
            ListTile(
              title: Text(amountText(row.fields['minor'], currency)),
              subtitle: Text(
                [
                  row.day,
                  row.fields['note'],
                  if (row.fields['legacy_details'] case final List details)
                    for (final item in details)
                      '旧版明细 ${item['label']} · ${item['amountMinor'] == null ? '金额未填' : amountText(item['amountMinor'], currency)}',
                ].where((value) => value != '').join(' · '),
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: records,
    builder: (context, snapshot) {
      final all = snapshot.data ?? <Entry>[];
      final rows = all
          .where((row) => row.fields['currency'] == currency)
          .toList();
      final totals = financeTotal(rows);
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
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: widget.onOpenChat,
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('前往 Finance 对话'),
            ),
          ),
          if (snapshot.hasError)
            ListTile(
              title: const Text('无法读取账目'),
              trailing: TextButton(onPressed: _reload, child: const Text('重试')),
            ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator(),
          for (final (direction, label) in [
            ('expense', '支出分类'),
            ('income', '收入分类'),
          ]) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
              child: Text(label, style: Theme.of(context).textTheme.titleLarge),
            ),
            if (financeCategories(rows, direction).isEmpty)
              const ListTile(title: Text('本月暂无记录')),
            for (final category in financeCategories(rows, direction).entries)
              Card(
                child: ListTile(
                  title: Text(category.key),
                  subtitle: Text('${category.value.length} 笔'),
                  trailing: Text(
                    amountText(
                      direction == 'income'
                          ? financeTotal(category.value).income
                          : financeTotal(category.value).expense,
                      currency,
                    ),
                  ),
                  onTap: () => _details(category.key, category.value),
                ),
              ),
          ],
        ],
      );
    },
  );
}
