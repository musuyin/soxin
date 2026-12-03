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
      setState(() => rows = widget.store.entries(kind: 'profile'));
    }
  }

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
            if (snapshot.hasError) return const Center(child: Text('无法读取资料'));
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.data!.isEmpty) {
              return const Center(child: Text('暂无资料'));
            }
            return ListView(
              children: [
                for (final row in snapshot.data!)
                  ListTile(
                    title: Text(row.title),
                    subtitle: Text(
                      '${row.day} · ${row.fields['archived'] == true ? '历史' : '当前'}',
                    ),
                    onTap: () => _edit(row),
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );
}
