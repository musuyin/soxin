import 'package:flutter/material.dart';

import 'finance.dart';
import 'health.dart';
import 'store.dart';

class DataScreen extends StatefulWidget {
  const DataScreen(
    this.store, {
    super.key,
    required this.refresh,
    required this.onOpenFinanceChat,
  });

  final Store store;
  final int refresh;
  final VoidCallback onOpenFinanceChat;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  bool showFinance = false;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: false,
                icon: Icon(Icons.favorite_outline),
                label: Text('健康'),
              ),
              ButtonSegment(
                value: true,
                icon: Icon(Icons.account_balance_wallet_outlined),
                label: Text('财务'),
              ),
            ],
            selected: {showFinance},
            onSelectionChanged: (choice) =>
                setState(() => showFinance = choice.single),
          ),
        ),
      ),
      Expanded(
        child: showFinance
            ? FinanceScreen(
                widget.store,
                refresh: widget.refresh,
                onOpenChat: widget.onOpenFinanceChat,
              )
            : HealthScreen(widget.store, refresh: widget.refresh),
      ),
    ],
  );
}
