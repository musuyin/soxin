import 'records.dart';

class FinanceTotal {
  const FinanceTotal(this.income, this.expense);
  final int income;
  final int expense;
  int get net => income - expense;
}

FinanceTotal financeTotal(Iterable<Entry> entries) {
  var income = 0;
  var expense = 0;
  for (final row in entries) {
    final amount = row.fields['minor'] as int;
    if (row.fields['direction'] == 'income') {
      income += amount;
    } else {
      expense += amount;
    }
  }
  return FinanceTotal(income, expense);
}

Map<String, List<Entry>> financeCategories(
  Iterable<Entry> rows,
  String direction,
) {
  final result = <String, List<Entry>>{};
  for (final row in rows.where((row) => row.fields['direction'] == direction)) {
    (result[row.fields['category'] as String] ??= []).add(row);
  }
  int amount(List<Entry> items) =>
      items.fold(0, (sum, row) => sum + (row.fields['minor'] as int));
  final sorted = result.entries.toList()
    ..sort((a, b) {
      final byAmount = amount(b.value).compareTo(amount(a.value));
      return byAmount == 0 ? a.key.compareTo(b.key) : byAmount;
    });
  return Map.fromEntries(sorted);
}

class FinanceMonth {
  const FinanceMonth(this.month, this.totals);

  final DateTime month;
  final FinanceTotal? totals;
}

List<FinanceMonth> financeMonths(
  Iterable<Entry> entries,
  DateTime today,
  String currency,
) {
  final through = dayKey(today);
  final groups = <String, List<Entry>>{};
  for (final row in entries) {
    if (row.kind == 'finance' &&
        row.fields['currency'] == currency &&
        row.day.compareTo(through) <= 0) {
      (groups[row.day.substring(0, 7)] ??= []).add(row);
    }
  }
  return List.generate(6, (index) {
    final month = DateTime(today.year, today.month - 5 + index);
    final rows = groups[monthKey(month)];
    return FinanceMonth(month, rows == null ? null : financeTotal(rows));
  });
}
