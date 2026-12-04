import 'package:flutter/material.dart';

import 'edit_entry.dart';
import 'records.dart';
import 'store.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen(this.store, {super.key, required this.refresh});
  final Store store;
  final int refresh;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<List<Entry>> rows = widget.store.entries(kind: 'profile');

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) {
      rows = widget.store.entries(kind: 'profile');
    }
  }

  Future<void> _edit([Entry? existing]) async {
    final changed = await editEntry(
      context,
      widget.store,
      'profile',
      existing == null ? DateTime.now() : parseDay(existing.day),
      existing: existing,
    );
    if (changed && mounted) {
      _reload();
    }
  }

  void _reload() => setState(() {
    rows = widget.store.entries(kind: 'profile');
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: TextButton(onPressed: _edit, child: const Text('新建资料')),
        ),
      ),
      Expanded(
        child: FutureBuilder(
          future: rows,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: _reload,
                  child: const Text('无法读取资料，点击重试'),
                ),
              );
            }
            if (snapshot.data!.isEmpty) {
              return const Center(child: Text('暂无资料'));
            }
            final byCategory = <String, List<Entry>>{};
            for (final row in snapshot.data!) {
              final tag = row.fields['tag'] as String;
              (byCategory[tag.isEmpty ? '未分类' : tag] ??= []).add(row);
            }
            final categories = byCategory.keys.toList()..sort();
            if (categories.remove('未分类')) categories.add('未分类');
            return ListView(
              children: [
                for (final category in categories)
                  ExpansionTile(
                    key: PageStorageKey(category),
                    title: Text(category),
                    initiallyExpanded: categories.length == 1,
                    children: [
                      for (final row
                          in (byCategory[category]!..sort((a, b) {
                            final byStatus =
                                (a.fields['archived'] == true ? 1 : 0)
                                    .compareTo(
                                      b.fields['archived'] == true ? 1 : 0,
                                    );
                            return byStatus == 0
                                ? b.day.compareTo(a.day)
                                : byStatus;
                          })))
                        ListTile(
                          title: Text(row.title),
                          subtitle: Text(
                            '${row.day} · ${row.fields['archived'] == true ? '历史' : '当前'}',
                          ),
                          onTap: () => _edit(row),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );
}
