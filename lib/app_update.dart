import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

final _releases = Uri.https('api.github.com', '/repos/musuyin/soxin/releases', {
  'per_page': '20',
});
const _maxApkBytes = 150 * 1024 * 1024;
const _timeout = Duration(seconds: 30);

class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static AppVersion? parse(Object? version) {
    if (version is! String) return null;
    final match = RegExp(
      r'^v?(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$',
    ).firstMatch(version);
    if (match == null) return null;
    return AppVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }

  @override
  int compareTo(AppVersion other) {
    final byMajor = major.compareTo(other.major);
    final byMinor = minor.compareTo(other.minor);
    return byMajor != 0
        ? byMajor
        : (byMinor != 0 ? byMinor : patch.compareTo(other.patch));
  }

  @override
  String toString() => '$major.$minor.$patch';
}

class UpdateRelease {
  const UpdateRelease._(
    this.version,
    this.url,
    this.digest,
    this.size,
    this.notes,
    this.preview,
  );

  final AppVersion version;
  final Uri url;
  final String digest;
  final int size;
  final String notes;
  final bool preview;

  static UpdateRelease? pick(
    Object? releases,
    AppVersion installed,
    List<String> abis,
  ) {
    if (releases is! List) throw const FormatException('GitHub 发布列表格式无效');
    UpdateRelease? latest;
    for (final release in releases.whereType<Map>()) {
      final tag = release['tag_name'];
      final version = AppVersion.parse(tag);
      if (release['draft'] != false ||
          version == null ||
          tag != 'v$version' ||
          version.compareTo(installed) <= 0 ||
          (latest != null && version.compareTo(latest.version) <= 0)) {
        continue;
      }
      final assets = release['assets'];
      if (assets is! List) continue;
      for (final abi in abis.where(
        const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains,
      )) {
        final name = 'SoXin-v$version-android-$abi.apk';
        final expectedUrl = Uri.https(
          'github.com',
          '/musuyin/soxin/releases/download/$tag/$name',
        );
        final asset = assets
            .whereType<Map>()
            .where(
              (item) =>
                  item['name'] == name &&
                  item['state'] == 'uploaded' &&
                  item['browser_download_url'] == expectedUrl.toString(),
            )
            .firstOrNull;
        final size = asset?['size'];
        final digest = asset?['digest'];
        if (size is! int ||
            size < 1 ||
            size > _maxApkBytes ||
            digest is! String ||
            !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
          continue;
        }
        final body = release['body'];
        latest = UpdateRelease._(
          version,
          expectedUrl,
          digest.substring(7).toLowerCase(),
          size,
          body is String
              ? String.fromCharCodes(body.trim().runes.take(2500))
              : '',
          release['prerelease'] == true,
        );
        break;
      }
    }
    return latest;
  }
}

class UpdateFeed {
  const UpdateFeed(this.client);
  final http.Client client;

  Future<UpdateRelease?> check(AppVersion installed, List<String> abis) async {
    final response = await client
        .send(
          http.Request('GET', _releases)
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'SoXin-Android',
            }),
        )
        .timeout(_timeout);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw StateError(switch (response.statusCode) {
        403 || 429 => 'GitHub 暂时限制了检查频率，请稍后重试。',
        _ => '暂时无法获取更新（HTTP ${response.statusCode}）。',
      });
    }
    final payload = <int>[];
    await for (final chunk in response.stream.timeout(_timeout)) {
      if (payload.length + chunk.length > 1024 * 1024) {
        throw const FormatException('GitHub 发布列表过大');
      }
      payload.addAll(chunk);
    }
    return UpdateRelease.pick(
      jsonDecode(utf8.decode(payload)),
      installed,
      abis,
    );
  }

  Future<File> download(
    UpdateRelease release,
    Directory cache, {
    required void Function(double) onProgress,
  }) async {
    final parent = await Directory(
      '${cache.path}${Platform.pathSeparator}soxin-updates',
    ).create(recursive: true);
    final attempt = await parent.createTemp('apk-');
    final file = File('${attempt.path}${Platform.pathSeparator}SoXin.apk');
    try {
      final response = await _downloadResponse(release.url);
      if (response.statusCode != 200 ||
          (response.contentLength != null &&
              response.contentLength != release.size)) {
        await response.stream.listen(null).cancel();
        throw StateError('APK 下载响应与发布信息不一致，请重试。');
      }
      var bytes = 0;
      final output = await file.open(mode: FileMode.write);
      try {
        await for (final chunk in response.stream.timeout(_timeout)) {
          bytes += chunk.length;
          if (bytes > release.size) throw StateError('APK 大小校验失败。');
          await output.writeFrom(chunk);
          onProgress(bytes / release.size);
        }
      } finally {
        await output.close();
      }
      if (bytes != release.size ||
          (await sha256.bind(file.openRead()).single).toString() !=
              release.digest) {
        throw StateError('APK 文件校验失败，请重新下载。');
      }
      return file;
    } catch (_) {
      await discardUpdate(file);
      rethrow;
    }
  }

  Future<http.StreamedResponse> _downloadResponse(Uri url) async {
    for (var hop = 0; hop < 5; hop++) {
      if (url.scheme != 'https' ||
          url.port != 443 ||
          url.userInfo.isNotEmpty ||
          !const {
            'github.com',
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(url.host)) {
        throw StateError('APK 下载地址超出了 GitHub 发布范围。');
      }
      final response = await client
          .send(http.Request('GET', url)..followRedirects = false)
          .timeout(_timeout);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      final location = response.headers['location'];
      await response.stream.listen(null).cancel();
      if (location == null) throw StateError('GitHub 下载重定向无效。');
      url = url.resolve(location);
    }
    throw StateError('GitHub 下载重定向次数过多。');
  }
}

Future<void> discardUpdate(File file) async {
  try {
    await file.parent.delete(recursive: true);
  } on FileSystemException {
    // Android can evict files from this directory at any time.
  }
}

typedef InstalledApp = ({AppVersion version, List<String> abis});

class AndroidUpdateInstaller {
  const AndroidUpdateInstaller();
  static const _channel = MethodChannel('app.soxin.soxin/update');

  Future<InstalledApp> installed() async {
    final info = await _channel.invokeMapMethod<String, Object?>('installed');
    final version = AppVersion.parse(info?['version']);
    if (version == null) throw StateError('无法读取本机版本。');
    return (version: version, abis: (info?['abis'] as List).cast<String>());
  }

  Future<bool> install(File file, AppVersion version) async =>
      await _channel.invokeMethod<String>('install', {
        'path': file.path,
        'version': version.toString(),
      }) ==
      'started';

  Future<void> openInstallSettings() =>
      _channel.invokeMethod<void>('openInstallSettings');
}
