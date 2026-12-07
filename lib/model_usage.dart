// Rounded December 2026 reference rate for an offline currency estimate.
const _yuanPerDollar = 6.66;

class ModelUsage {
  const ModelUsage(this.tokens, this.minimumYuan, this.maximumYuan);

  final int? tokens;
  final double? minimumYuan;
  final double? maximumYuan;

  static ModelUsage read(
    Object? data, {
    required bool deepseek,
    required bool openRouter,
    required String model,
  }) {
    if (data is! Map) return const ModelUsage(null, null, null);
    int? count(Object? value) => value is int && value >= 0 ? value : null;
    final input = count(data[deepseek ? 'input_tokens' : 'prompt_tokens']);
    final output = count(
      data[deepseek ? 'output_tokens' : 'completion_tokens'],
    );
    final tokens =
        count(data['total_tokens']) ??
        (input != null && output != null ? input + output : null);
    final cost = data['cost'];
    if (openRouter && cost is num && cost.isFinite && cost >= 0) {
      final yuan = cost * _yuanPerDollar;
      if (yuan.isFinite) return ModelUsage(tokens, yuan, yuan);
    }
    // https://api-docs.deepseek.com/zh-cn/quick_start/pricing/ (2026-12-07)
    // Off-peak yuan rates per million tokens. Peak rates are twice these rates.
    final rates = deepseek
        ? switch (model) {
            'deepseek-flash' ||
            'deepseek-v4-flash' ||
            'deepseek-v4-flash-vision-exp' => (0.02, 1.0, 4.0),
            'deepseek-v4-pro' => (0.15, 4.5, 13.5),
            _ => null,
          }
        : null;
    final details = data['input_tokens_details'];
    final cached = details is Map ? count(details['cached_tokens']) : null;
    if (rates == null ||
        input == null ||
        output == null ||
        cached == null ||
        cached > input) {
      return ModelUsage(tokens, null, null);
    }
    final (hit, miss, generated) = rates;
    final low =
        (cached * hit + (input - cached) * miss + output * generated) / 1000000;
    return ModelUsage(tokens, low, low * 2);
  }
}

String turnCost(List<ModelUsage> requests, {required bool retry}) {
  final label = retry ? '本次重试开销' : '本轮开销';
  final priced = requests.where((usage) => usage.maximumYuan != null).toList();
  final counted = requests.where((usage) => usage.tokens != null).toList();
  final tokens = counted.fold<int>(0, (sum, usage) => sum + usage.tokens!);
  final usageText = counted.isEmpty
      ? ''
      : ' · ${counted.length < requests.length ? '已知 ' : ''}$tokens tokens';
  if (priced.isEmpty) return '$label · 金额未知$usageText';
  final min = priced.fold<double>(0, (sum, usage) => sum + usage.minimumYuan!);
  final max = priced.fold<double>(0, (sum, usage) => sum + usage.maximumYuan!);
  final range = min == max ? _amount(min) : '${_amount(min)}–${_amount(max)}';
  final partial = priced.length < requests.length ? '已知部分 ' : '';
  return '$label · $partial估算 $range$usageText';
}

String _amount(double value) {
  if (value > 0 && value < 0.000001) return '<￥0.000001';
  final rounded = value.toStringAsFixed(6);
  return '￥${rounded.contains('.') ? rounded.replaceFirst(RegExp(r'\.?0+$'), '') : rounded}';
}

// Older turns and CSV backups store the previously formatted USD summary.
String displayTurnCost(String summary) => summary.replaceFirstMapped(
  RegExp(r'^(本轮开销|本次重试开销) · (已知部分 )?(?:估算 )?USD ([^ ·]+)'),
  (match) {
    final amounts = match[3]!.split('–');
    final converted = <String>[];
    for (final amount in amounts) {
      final usd = double.tryParse(amount.replaceFirst('<', ''));
      final yuan = usd == null ? null : usd * _yuanPerDollar;
      if (yuan == null || !yuan.isFinite || yuan < 0) return match[0]!;
      converted.add('${amount.startsWith('<') ? '<' : ''}${_amount(yuan)}');
    }
    return '${match[1]} · ${match[2] ?? ''}估算 ${converted.join('–')}';
  },
);
