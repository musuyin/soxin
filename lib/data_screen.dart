import 'package:flutter/material.dart';

import 'finance.dart';
import 'health.dart';
import 'profile.dart';
import 'store.dart';

enum _DataSection { health, finance, profile }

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
  _DataSection section = _DataSection.health;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<_DataSection>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _DataSection.health, label: Text('健康')),
              ButtonSegment(value: _DataSection.finance, label: Text('财务')),
              ButtonSegment(
                value: _DataSection.profile,
                label: Text('个人资料与历史'),
              ),
            ],
            selected: {section},
            onSelectionChanged: (choice) =>
                setState(() => section = choice.single),
          ),
        ),
      ),
      Expanded(
        child: switch (section) {
          _DataSection.health => HealthScreen(
            widget.store,
            refresh: widget.refresh,
          ),
          _DataSection.finance => FinanceScreen(
            widget.store,
            refresh: widget.refresh,
            onOpenChat: widget.onOpenFinanceChat,
          ),
          _DataSection.profile => ProfileScreen(
            widget.store,
            refresh: widget.refresh,
          ),
        },
      ),
    ],
  );
}
