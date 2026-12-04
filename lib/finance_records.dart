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

class FinanceCategory {
  FinanceCategory(this.name);

  final String name;
  final entries = <Entry>[];
  int minor = 0;
}

List<FinanceCategory> financeCategories(
  Iterable<Entry> rows,
  String direction,
) {
  final result = <String, FinanceCategory>{};
  for (final row in rows.where((row) => row.fields['direction'] == direction)) {
    final name = row.fields['category'] as String;
    final category = result[name] ??= FinanceCategory(name);
    category.entries.add(row);
    category.minor += row.fields['minor'] as int;
  }
  return result.values.toList()..sort((a, b) {
    final byAmount = b.minor.compareTo(a.minor);
    return byAmount == 0 ? a.name.compareTo(b.name) : byAmount;
  });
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
