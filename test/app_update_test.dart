import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soxin/app_update.dart';

const _apk = [1, 2, 3, 4];

Map<String, Object?> _release(
  String tag, {
  String abi = 'arm64-v8a',
  bool draft = false,
  bool preview = true,
  String? downloadUrl,
  String? digest,
}) {
  final name = 'SoXin-$tag-android-$abi.apk';
  return {
    'tag_name': tag,
    'draft': draft,
    'prerelease': preview,
    'body': 'Synthetic notes',
    'assets': [
      {
        'name': name,
        'state': 'uploaded',
        'size': _apk.length,
        'digest': digest ?? 'sha256:${sha256.convert(_apk)}',
        'browser_download_url':
            downloadUrl ??
            'https://github.com/musuyin/soxin/releases/download/$tag/$name',
      },
    ],
  };
}

void main() {
  const installed = AppVersion(0, 2, 0);
  const abis = ['arm64-v8a'];

  test('selects a compatible published preview in numeric version order', () {
    final update = UpdateRelease.pick(
      [
        _release('v0.9.0'),
        _release('v9.0.0', draft: true),
        _release('v8.0.0', abi: 'x86_64'),
        _release('v7.0.0', digest: ''),
        _release(
          'v6.0.0',
          downloadUrl:
              'https://github.com/elsewhere/releases/download/installer.apk',
        ),
        _release('v0.10.1'),
      ],
      installed,
      abis,
    );
    expect(update?.version.toString(), '0.10.1');
    expect(update?.preview, isTrue);
    expect(
      UpdateRelease.pick(
        [_release('v0.2.0'), _release('v0.1.0')],
        installed,
        abis,
      ),
      isNull,
    );
  });

  test('checks the official release list and verifies APK bytes after a GitHub redirect', () async {
    final client = MockClient((request) async {
      expect(request.followRedirects, isFalse);
      if (request.url.host == 'api.github.com') {
        expect(request.url.path, '/repos/musuyin/soxin/releases');
        return http.Response(jsonEncode([_release('v0.3.0')]), 200);
      }
      if (request.url.host == 'github.com') {
        return http.Response(
          '',
          302,
          headers: {
            'location': 'https://release-assets.githubusercontent.com/example',
          },
        );
      }
      expect(request.url.host, 'release-assets.githubusercontent.com');
      return http.Response.bytes(_apk, 200, headers: {'content-length': '4'});
    });
    addTearDown(client.close);
    final feed = UpdateFeed(client);
    final cache = await Directory.systemTemp.createTemp('soxin-update-test-');
    addTearDown(() => cache.delete(recursive: true));
    final update = (await feed.check(installed, abis))!;
    final progress = <double>[];
    final file = await feed.download(update, cache, onProgress: progress.add);
    expect(await file.readAsBytes(), _apk);
    expect(progress.last, 1);
    await discardUpdate(file);
    expect(await file.exists(), isFalse);
  });

  test(
    'rejects a different APK and cleans up the incomplete download',
    () async {
      final client = MockClient(
        (_) async => http.Response.bytes([5, 6, 7, 8], 200),
      );
      addTearDown(client.close);
      final cache = await Directory.systemTemp.createTemp('soxin-update-test-');
      addTearDown(() => cache.delete(recursive: true));
      final update = UpdateRelease.pick([_release('v0.3.0')], installed, abis)!;
      await expectLater(
        UpdateFeed(client).download(update, cache, onProgress: (_) {}),
        throwsStateError,
      );
      expect(
        await cache
            .list(recursive: true)
            .where((entry) => entry is File)
            .isEmpty,
        isTrue,
      );
    },
  );

  test('never follows a download redirect outside GitHub assets', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'github.com');
      return http.Response(
        '',
        302,
        headers: {'location': 'https://untrusted.example/installer.apk'},
      );
    });
    addTearDown(client.close);
    final cache = await Directory.systemTemp.createTemp('soxin-update-test-');
    addTearDown(() => cache.delete(recursive: true));
    final update = UpdateRelease.pick([_release('v0.3.0')], installed, abis)!;
    await expectLater(
      UpdateFeed(client).download(update, cache, onProgress: (_) {}),
      throwsStateError,
    );
  });
}
