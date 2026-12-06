class ModelUsage {
  const ModelUsage(this.tokens, this.minimumUsd, this.maximumUsd);

  final int? tokens;
  final double? minimumUsd;
  final double? maximumUsd;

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
      return ModelUsage(tokens, cost.toDouble(), cost.toDouble());
    }
    // https://api-docs.deepseek.com/quick_start/pricing/ (2026-12-06)
    // Off-peak USD rates per million tokens. Peak rates are twice these rates.
    final rates = deepseek
        ? switch (model) {
            'deepseek-flash' ||
            'deepseek-v4-flash' ||
            'deepseek-v4-flash-vision-exp' => (0.003, 0.15, 0.6),
            'deepseek-v4-pro' => (0.022, 0.66, 1.98),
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
  final priced = requests.where((usage) => usage.maximumUsd != null).toList();
  final counted = requests.where((usage) => usage.tokens != null).toList();
  final tokens = counted.fold<int>(0, (sum, usage) => sum + usage.tokens!);
  final usageText = counted.isEmpty
      ? ''
      : ' · ${counted.length < requests.length ? '已知 ' : ''}$tokens tokens';
  if (priced.isEmpty) return '$label · 金额未知$usageText';
  final min = priced.fold<double>(0, (sum, usage) => sum + usage.minimumUsd!);
  final max = priced.fold<double>(0, (sum, usage) => sum + usage.maximumUsd!);
  String amount(double value) => value > 0 && value < 0.000001
      ? '<0.000001'
      : value
            .toStringAsFixed(6)
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
  final range = min == max ? amount(min) : '${amount(min)}–${amount(max)}';
  final estimate = min == max ? '' : '估算 ';
  final partial = priced.length < requests.length ? '已知部分 ' : '';
  return '$label · $partial${estimate}USD $range$usageText';
}
