const meals = {
  'breakfast': '早餐',
  'lunch': '午餐',
  'dinner': '晚餐',
  'late_night': '夜宵',
  'snack': '加餐',
};

const bodyMetrics = {
  'height': '身高',
  'weight': '体重',
  'shoulder_width': '肩宽',
  'chest': '胸围',
  'waist': '腰围',
  'hips': '臀围',
  'left_arm': '左上臂围',
  'right_arm': '右上臂围',
  'left_thigh': '左大腿围',
  'right_thigh': '右大腿围',
  'left_calf': '左小腿围',
  'right_calf': '右小腿围',
};

const legacyBodyMetrics = {'arm': '上臂围（未分侧）', 'thigh': '大腿围（未分侧）'};
const allBodyMetrics = {...bodyMetrics, ...legacyBodyMetrics};

const mealMacros = {
  'carbs_g': ('碳水', 4),
  'fat_g': ('脂肪', 9),
  'protein_g': ('蛋白质', 4),
};

String mealMacroText(Entry meal) {
  final parts = [
    for (final MapEntry(key: field, value: (label, factor))
        in mealMacros.entries)
      if (meal.fields[field] case final num grams)
        (label: label, grams: grams, kcal: grams * factor),
  ];
  final total = parts.fold<num>(0, (sum, part) => sum + part.kcal);
  final hasShares = parts.length == mealMacros.length && total > 0;
  return [
    for (final part in parts)
      '${part.label} ${valueText(part.grams)} g'
          '${hasShares ? '（${(100 * part.kcal / total).toStringAsFixed(1)}%）' : ''}',
  ].join(' · ');
}

const recordNames = {
  'meal': '餐食',
  'water': '饮水',
  'sleep': '睡眠',
  'body': '身体测量',
  'period': '经期',
  'finance': '账目',
  'profile': '个人资料',
  'workout': '运动',
  'activity': '活动',
};

const currencies = {
  'CNY': 2,
  'USD': 2,
  'EUR': 2,
  'HKD': 2,
  'TWD': 2,
  'JPY': 0,
  'GBP': 2,
  'AUD': 2,
  'CAD': 2,
  'CHF': 2,
  'KRW': 0,
  'SGD': 2,
  'MOP': 2,
  'NZD': 2,
  'MYR': 2,
  'THB': 2,
  'INR': 2,
  'KWD': 3,
  'BHD': 3,
  'BIF': 0,
  'CLP': 0,
  'DJF': 0,
  'GNF': 0,
  'ISK': 0,
  'KMF': 0,
  'PYG': 0,
  'RWF': 0,
  'UGX': 0,
  'VND': 0,
  'VUV': 0,
  'XAF': 0,
  'XOF': 0,
  'XPF': 0,
  'IQD': 3,
  'JOD': 3,
  'LYD': 3,
  'OMR': 3,
  'TND': 3,
  'CLF': 4,
  'UYW': 4,
};

String dayKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DateTime parseDay(String value) {
  final date = DateTime.tryParse(value);
  if (date == null || date.year < 1 || dayKey(date) != value) {
    throw const FormatException('日期应为有效的 YYYY-MM-DD');
  }
  return date;
}

DateTime shiftDay(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

String monthKey(DateTime date) => dayKey(date).substring(0, 7);
String waterRecordId(String day) => 'water-total:$day';
bool validId(String id) =>
    RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}$').hasMatch(id);
int currencyDigits(String currency) => currencies[currency] ?? 2;

String amountText(int amount, String currency) {
  final digits = currencyDigits(currency);
  final raw = amount.abs().toString().padLeft(digits + 1, '0');
  final sign = amount < 0 ? '-' : '';
  if (digits == 0) return '$sign$raw';
  return '$sign${raw.substring(0, raw.length - digits)}.${raw.substring(raw.length - digits)}';
}

String valueText(num value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toStringAsFixed(1);

class Entry {
  const Entry(this.id, this.kind, this.day, this.fields, {this.revision = 0});
  final String id;
  final String kind;
  final String day;
  final Map<String, dynamic> fields;
  final int revision;

  Entry validated() {
    parseDay(day);
    if (!validId(id) || !recordNames.containsKey(kind)) {
      throw const FormatException('记录类型或 ID 无效');
    }
    final data = <String, dynamic>{};

    String label(String key, {bool required = true, int length = 200}) {
      final value = fields[key] ?? '';
      if (value is! String ||
          value.length > length ||
          (required && value.trim().isEmpty)) {
        throw FormatException('字段 $key 无效');
      }
      return value.trim();
    }

    num number(String key, {num minimum = 0, required num maximum}) {
      final value = fields[key];
      if (value is! num ||
          !value.isFinite ||
          value < minimum ||
          value > maximum) {
        throw FormatException('字段 $key 的数值无效');
      }
      return value;
    }

    String choice(String key, Iterable<String> choices) {
      final value = label(key);
      if (!choices.contains(value)) throw FormatException('字段 $key 的选项无效');
      return value;
    }

    data['note'] = label(
      'note',
      required: kind == 'meal' || kind == 'profile',
      length: 3000,
    );
    switch (kind) {
      case 'meal':
        data['slot'] = choice('slot', meals.keys);
        if (fields['kcal'] != null) {
          data['kcal'] = number('kcal', maximum: 100000);
        }
        data['estimated'] = fields['estimated'] == true && data['kcal'] != null;
        for (final field in mealMacros.keys) {
          if (fields[field] != null) {
            data[field] = number(field, maximum: 25000);
          }
        }
        if (fields['legacy_slot'] != null) {
          data['legacy_slot'] = label('legacy_slot');
        }
      case 'water':
        data['ml'] = number(
          'ml',
          minimum: id == waterRecordId(day) ? 0 : 1,
          maximum: 100000,
        );
        if (id == waterRecordId(day) && fields['previous_ml'] != null) {
          data['previous_ml'] = number('previous_ml', maximum: 100000);
        }
        final time = label('time', required: false);
        if (time.isNotEmpty) {
          final timestamp = DateTime.tryParse(time);
          if (timestamp == null) throw const FormatException('饮水时间无效');
          data['time'] = timestamp.toIso8601String();
        }
      case 'sleep':
        final startValue = label('start');
        final endValue = label('end');
        final start = DateTime.tryParse(startValue);
        final end = DateTime.tryParse(endValue);
        if (start == null ||
            end == null ||
            !end.isAfter(start) ||
            end.difference(start) > const Duration(days: 7) ||
            !endValue.startsWith('${day}T')) {
          throw const FormatException('睡眠结束时间须晚于开始时间，并与记录日期一致');
        }
        parseDay(startValue.substring(0, 10));
        data.addAll({'start': startValue, 'end': endValue});
      case 'body':
        data['metric'] = choice('metric', allBodyMetrics.keys);
        data['value'] = number('value', minimum: 0.1, maximum: 1000);
      case 'period':
        final end = label('end');
        if (parseDay(end).isBefore(parseDay(day))) {
          throw const FormatException('结束日期须与开始日期相同或更晚');
        }
        data['end'] = end;
      case 'finance':
        data['direction'] = choice('direction', ['income', 'expense']);
        final category = label('category', required: false);
        data['category'] = category.isEmpty ? '未分类' : category;
        final currency = label('currency').toUpperCase();
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw const FormatException('币种须为三个英文字母');
        }
        data['currency'] = currency;
        final minor = number('minor', maximum: 9007199254740991);
        if (minor is! int) throw const FormatException('金额必须按整数最小货币单位存储');
        data['minor'] = minor;
        if (fields['legacy_details'] case final List details) {
          if (details.length > 50 ||
              details.any(
                (item) =>
                    item is! Map ||
                    item['label'] is! String ||
                    (item['label'] as String).length > 200 ||
                    (item['amountMinor'] != null &&
                        item['amountMinor'] is! int),
              )) {
            throw const FormatException('历史账单明细无效');
          }
          data['legacy_details'] = details
              .map(
                (item) => {
                  'label': item['label'],
                  'amountMinor': item['amountMinor'],
                },
              )
              .toList();
        }
      case 'profile':
        data['field'] = label('field').toLowerCase();
        data['tag'] = label('tag', required: false);
        data['archived'] = fields['archived'] == true;
      case 'workout':
        data['title'] = label('title');
        if (fields['kcal'] != null) {
          data['kcal'] = number('kcal', maximum: 100000);
        }
      case 'activity':
        data['title'] = label('title');
        for (final key in ['approximate_time', 'with_whom', 'location']) {
          if (fields[key] != null) {
            data[key] = label(key, required: false, length: 2000);
          }
        }
        if (fields['date_unknown'] == true) data['date_unknown'] = true;
      default:
        throw const FormatException('未知记录类型');
    }
    return Entry(id, kind, day, data, revision: revision);
  }

  String get title => switch (kind) {
    'meal' => '${meals[fields['slot']]} · ${fields['note']}',
    'water' => '${valueText(fields['ml'])} mL',
    'sleep' => '${valueText(sleepHours)} 小时',
    'period' => '$day 至 ${fields['end']}',
    'body' =>
      '${allBodyMetrics[fields['metric']]} · ${valueText(fields['value'])} ${fields['metric'] == 'weight' ? 'kg' : 'cm'}',
    'finance' =>
      '${fields['direction'] == 'income' ? '收入' : '支出'} · ${fields['category']}',
    'profile' => '${fields['field']} · ${fields['note']}',
    _ => '${fields['title']}',
  };

  double get sleepHours =>
      DateTime.parse(fields['end'])
          .difference(DateTime.parse(fields['start']))
          .inMinutes /
      60;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'day': day,
    'revision': revision,
    'fields': fields,
  };
}

class TrendPoint {
  const TrendPoint(
    this.day,
    this.value, {
    this.partial = false,
    this.carried = false,
  });
  final String day;
  final double? value;
  final bool partial;
  final bool carried;
}

({double? value, bool partial}) totalFor(
  Iterable<Entry> rows,
  num? Function(Entry) valueOf,
) {
  double? total;
  var partial = false;
  for (final row in rows) {
    final value = valueOf(row);
    if (value == null) {
      partial = true;
    } else {
      total = (total ?? 0) + value;
    }
  }
  return (value: total, partial: partial);
}

double bmi(double weight, double height) => weight / (height * height / 10000);

double? restingEnergy(double weight, double height, int? age, String? sex) {
  if (age == null || age < 18 || (sex != 'male' && sex != 'female')) {
    return null;
  }
  return 10 * weight + 6.25 * height - 5 * age + (sex == 'male' ? 5 : -161);
}

List<TrendPoint> trendPoints(
  List<Entry> entries,
  String metric,
  DateTime end,
  int days,
) {
  if (metric == 'bmi') {
    final weights = trendPoints(entries, 'weight', end, days);
    final heights = trendPoints(entries, 'height', end, days);
    return [
      for (var i = 0; i < weights.length; i++)
        TrendPoint(
          weights[i].day,
          weights[i].value == null || heights[i].value == null
              ? null
              : bmi(weights[i].value!, heights[i].value!),
          carried: weights[i].carried || heights[i].carried,
        ),
    ];
  }
  final grouped = <String, List<Entry>>{};
  for (final entry in entries) {
    final matches = switch (metric) {
      'kcal' => entry.kind == 'meal',
      'water' || 'sleep' => entry.kind == metric,
      _ => entry.kind == 'body' && entry.fields['metric'] == metric,
    };
    if (matches) (grouped[entry.day] ??= []).add(entry);
  }
  ({double? value, bool partial}) summarize(List<Entry> rows) =>
      allBodyMetrics.containsKey(metric)
      ? (value: (rows.first.fields['value'] as num).toDouble(), partial: false)
      : totalFor(
          rows,
          (entry) => switch (metric) {
            'kcal' => entry.fields['kcal'],
            'water' => entry.fields['ml'],
            'sleep' => entry.sleepHours,
            _ => null,
          },
        );
  final start = dayKey(shiftDay(end, 1 - days));
  final carries = metric == 'height' || metric == 'weight';
  String? priorDay;
  if (carries) {
    for (final key in grouped.keys) {
      if (key.compareTo(start) < 0 &&
          (priorDay == null || key.compareTo(priorDay) > 0)) {
        priorDay = key;
      }
    }
  }
  var previous = priorDay == null ? null : summarize(grouped[priorDay]!).value;
  return List.generate(days, (index) {
    final key = dayKey(shiftDay(end, index - days + 1));
    final rows = grouped[key];
    if (rows == null) {
      return TrendPoint(key, previous, carried: previous != null);
    }
    final observation = summarize(rows);
    if (carries) previous = observation.value;
    return TrendPoint(key, observation.value, partial: observation.partial);
  });
}
