import 'dart:io';

import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'chat.dart';
import 'edit_entry.dart';
import 'finance.dart';
import 'health.dart';
import 'models.dart';
import 'settings.dart';
import 'store.dart';
import 'turns.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final store = Store(
    driftDatabase(
      name: 'soxin',
      native: DriftNativeOptions(
        databaseDirectory: () async {
          final support = await getApplicationSupportDirectory();
          return Directory('${support.path}${Platform.pathSeparator}SoXin')
              .create(recursive: true);
        },
      ),
    ),
  );
  runApp(SoXin(store));
}

class SoXin extends StatelessWidget {
  const SoXin(this.store, {super.key, this.connect});
  final Store store;
  final ConnectModel? connect;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SoXin',
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: _Home(store, connect),
  );

  ThemeData _theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFF237968),
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        surfaceTintColor: colors.surface,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(18),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

class _Home extends StatefulWidget {
  const _Home(this.store, this.connect);
  final Store store;
  final ConnectModel? connect;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  int tab = 0;
  int refresh = 0;
  final openedTabs = {0};
  late final turns = Turns(
    widget.store,
    widget.connect ??
        (settings) async {
          final key = await const ApiKeys().read(settings);
          if (key == null || key.isEmpty) {
            throw StateError('请先在设置中填写并保存 API 密钥');
          }
          return ModelApi(settings, key);
        },
  );

  Future<void> _settings() async {
    try {
      final prefs = await widget.store.preferences();
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => SettingsScreen(widget.store, prefs),
        ),
      );
      if (mounted) setState(() => refresh++);
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(const ['健康', '财务', '对话'][tab]),
      actions: [
        IconButton(
          onPressed: _settings,
          icon: const Icon(Icons.settings_outlined),
          tooltip: '设置',
        ),
      ],
    ),
    body: IndexedStack(
      index: tab,
      children: [
        HealthScreen(widget.store, refresh: refresh),
        openedTabs.contains(1)
            ? FinanceScreen(widget.store, refresh: refresh)
            : const SizedBox(),
        openedTabs.contains(2)
            ? ChatScreen(widget.store, turns, refresh: refresh)
            : const SizedBox(),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (value) => setState(() {
        if (tab == value) return;
        openedTabs.add(value);
        tab = value;
        refresh++;
      }),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.favorite_outline),
          selectedIcon: Icon(Icons.favorite),
          label: '健康',
        ),
        NavigationDestination(
          icon: Icon(Icons.account_balance_wallet_outlined),
          selectedIcon: Icon(Icons.account_balance_wallet),
          label: '财务',
        ),
        NavigationDestination(
          icon: Icon(Icons.chat_bubble_outline),
          selectedIcon: Icon(Icons.chat_bubble),
          label: '对话',
        ),
      ],
    ),
  );
}
