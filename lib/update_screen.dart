import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'app_update.dart';
import 'edit_entry.dart';

class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key});

  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  final _client = http.Client();
  final _installer = const AndroidUpdateInstaller();
  late final _feed = UpdateFeed(_client);
  InstalledApp? _installed;
  UpdateRelease? _release;
  File? _file;
  String? _status;
  double? _progress;
  bool _busy = false;
  bool _launchingInstaller = false;
  bool _requiresPermission = false;
  bool _handedToInstaller = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      _run(() async {
        final installed = await _installer.installed();
        if (mounted) setState(() => _installed = installed);
      }),
    );
  }

  @override
  void dispose() {
    _client.close();
    final file = _file;
    if (file != null && !_handedToInstaller) unawaited(discardUpdate(file));
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await operation();
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _status = switch (error) {
            PlatformException() => error.message ?? '安卓更新功能暂不可用。',
            TimeoutException() ||
            SocketException() ||
            http.ClientException() => '连接 GitHub 失败，请检查网络后重试。',
            _ => errorText(error),
          },
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _check() => _run(() async {
    final installed = _installed ?? await _installer.installed();
    if (!mounted) return;
    final prior = _file;
    final canDiscard = prior != null && !_handedToInstaller;
    setState(() {
      _installed = installed;
      _release = null;
      _file = null;
      _requiresPermission = false;
      _handedToInstaller = false;
    });
    if (canDiscard) await discardUpdate(prior);
    final release = await _feed.check(installed.version, installed.abis);
    if (!mounted) return;
    setState(() {
      _release = release;
      if (release == null) _status = '当前没有可安装的新版本。';
    });
  });

  Future<void> _download(UpdateRelease release) => _run(() async {
    final cache = await getTemporaryDirectory();
    if (!mounted) return;
    setState(() => _progress = 0);
    final file = await _feed.download(
      release,
      cache,
      onProgress: (progress) {
        if (mounted &&
            (progress == 1 || (progress - (_progress ?? 0)).abs() >= 0.01)) {
          setState(() => _progress = progress);
        }
      },
    );
    if (!mounted) {
      await discardUpdate(file);
      return;
    }
    setState(() {
      _file = file;
      _status = '下载完成，APK 已通过校验。';
    });
  });

  Future<void> _install(File file, UpdateRelease release) => _run(() async {
    if (!await file.exists()) {
      if (mounted) setState(() => _file = null);
      throw StateError('下载的安装包已失效，请重新下载。');
    }
    setState(() => _launchingInstaller = true);
    final bool started;
    try {
      started = await _installer.install(file, release.version);
    } finally {
      if (mounted) setState(() => _launchingInstaller = false);
    }
    if (!mounted) return;
    setState(() {
      _requiresPermission = !started;
      _handedToInstaller = started;
      _status = started
          ? '请在安卓系统安装器中确认更新。'
          : '请先在系统设置中允许 SoXin 安装未知应用，然后返回这里安装。';
    });
  });

  @override
  Widget build(BuildContext context) {
    final installed = _installed;
    final release = _release;
    final file = _file;
    final progress = _progress;
    final status = _status;
    return PopScope(
      canPop: !_launchingInstaller,
      child: Scaffold(
        appBar: AppBar(title: const Text('应用更新')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              installed == null ? '当前版本' : '当前版本 v${installed.version}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: _busy ? null : _check,
                child: const Text('检查更新'),
              ),
            ),
            if (release != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '可用版本 v${release.version}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${release.preview ? '预览版 · ' : ''}${(release.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                      ),
                      if (release.notes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(release.notes),
                        ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (_requiresPermission)
                            OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(_installer.openInstallSettings),
                              child: const Text('打开安装权限设置'),
                            ),
                          FilledButton(
                            onPressed: _busy
                                ? null
                                : file == null
                                ? () => _download(release)
                                : () => _install(file, release),
                            child: Text(file == null ? '下载更新' : '安装更新'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: progress,
                      semanticsLabel: '更新进度',
                    ),
                    if (progress != null)
                      Text(
                        progress == 1
                            ? '正在校验 APK'
                            : '已下载 ${(progress * 100).floor()}%',
                      ),
                  ],
                ),
              ),
            if (status != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Semantics(liveRegion: true, child: Text(status)),
              ),
          ],
        ),
      ),
    );
  }
}
