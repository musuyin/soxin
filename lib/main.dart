import 'dart:async';
import 'dart:io';

import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'chat.dart';
import 'chat_project.dart';
import 'data_screen.dart';
import 'edit_entry.dart';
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
  bool openedData = false;
  ChatProject? project;
  ChatProject? initialProject;
  final openedProjects = <ChatProject>{};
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

  @override
  void initState() {
    super.initState();
    _loadProject();
  }

  Future<void> _loadProject() async {
    var value = ChatProject.general;
    try {
      final prefs = await widget.store.preferences();
      value = ChatProject.parse(prefs['chat_project']) ?? value;
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
    if (!mounted || project != null) return;
    setState(() {
      initialProject = project = value;
      openedProjects.add(value);
    });
  }

  void _selectProject(ChatProject value, {bool openChat = false}) {
    if (!openChat && project == value) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (openChat) tab = 0;
      project = value;
      openedProjects.add(value);
      refresh++;
    });
    unawaited(_rememberProject(value));
  }

  Future<void> _rememberProject(ChatProject value) async {
    try {
      await widget.store.savePreferences({'chat_project': value.name});
    } on Object catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Widget _workspace(ChatProject selected) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<ChatProject>(
            showSelectedIcon: false,
            segments: [
              for (final project in ChatProject.values)
                ButtonSegment(value: project, label: Text(project.label)),
            ],
            selected: {selected},
            onSelectionChanged: (choice) => _selectProject(choice.single),
          ),
        ),
      ),
      Expanded(
        child: IndexedStack(
          index: selected.index,
          children: [
            for (final project in ChatProject.values)
              if (openedProjects.contains(project))
                ChatScreen(
                  widget.store,
                  turns,
                  project: project,
                  refresh: refresh,
                  active: tab == 0 && project == selected,
                  restorePhoto: project == initialProject,
                )
              else
                const SizedBox(),
          ],
        ),
      ),
    ],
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
      title: Text(const ['对话', '数据'][tab]),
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
        if (project case final selected?)
          _workspace(selected)
        else
          const Center(child: CircularProgressIndicator()),
        if (openedData)
          DataScreen(
            widget.store,
            refresh: refresh,
            onOpenFinanceChat: () =>
                _selectProject(ChatProject.finance, openChat: true),
          )
        else
          const SizedBox(),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (value) => setState(() {
        if (tab == value) return;
        FocusManager.instance.primaryFocus?.unfocus();
        if (value == 1) openedData = true;
        tab = value;
        refresh++;
      }),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.chat_bubble_outline),
          selectedIcon: Icon(Icons.chat_bubble),
          label: '对话',
        ),
        NavigationDestination(
          icon: Icon(Icons.bar_chart_outlined),
          selectedIcon: Icon(Icons.bar_chart),
          label: '数据',
        ),
      ],
    ),
  );
}
