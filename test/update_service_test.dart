import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pulse_training_hub/services/update_service.dart';

void main() {
  group('UpdateService version comparison & bundle paths', () {
    test('normalizeVersion strips leading v and build/pre suffixes', () {
      expect(UpdateService.normalizeVersion('v1.3.0'), '1.3.0');
      expect(UpdateService.normalizeVersion('V2.0.1+14'), '2.0.1');
      expect(UpdateService.normalizeVersion('1.4.0-beta.1'), '1.4.0');
    });

    test('isNewerVersion compares semver accurately', () {
      expect(UpdateService.isNewerVersion('v1.4.0', '1.3.0'), isTrue);
      expect(UpdateService.isNewerVersion('v2.0.0', '1.9.9'), isTrue);
      expect(UpdateService.isNewerVersion('v1.3.1', '1.3.0'), isTrue);
      expect(UpdateService.isNewerVersion('v1.3.0', '1.3.0'), isFalse);
      expect(UpdateService.isNewerVersion('v1.2.9', '1.3.0'), isFalse);
      expect(UpdateService.isNewerVersion('invalid', '1.3.0'), isFalse);
    });

    test('resolveRunningAppBundlePath extracts .app root from executable', () {
      expect(
        UpdateService.resolveRunningAppBundlePath(
          executablePath:
              '/Applications/Pulse Training.app/Contents/MacOS/Pulse Training',
        ),
        '/Applications/Pulse Training.app',
      );
      expect(
        UpdateService.resolveRunningAppBundlePath(
          executablePath: '/usr/local/bin/dart',
        ),
        isNull,
      );
    });
  });

  group('UpdateService GitHub Releases API check', () {
    test('returns AppUpdateInfo with DMG url when newer release exists', () async {
      final client = MockClient((req) async {
        expect(req.url.host, 'api.github.com');
        expect(req.url.path, '/repos/faizaanmadhani/pulse/releases/latest');
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.4.0',
            'name': 'Pulse Training v1.4.0',
            'body': '36 bug fixes, AI Coach Skill, DnD & Stacked Plans.',
            'html_url': 'https://github.com/faizaanmadhani/pulse/releases/tag/v1.4.0',
            'draft': false,
            'prerelease': false,
            'assets': [
              {
                'name': 'Pulse-Training-macOS.dmg',
                'browser_download_url':
                    'https://github.com/faizaanmadhani/pulse/releases/download/v1.4.0/Pulse-Training-macOS.dmg',
              },
            ],
          }),
          200,
        );
      });

      final service = UpdateService(client: client);
      final info = await service.checkForUpdate(currentVersion: '1.3.0');
      expect(info, isNotNull);
      expect(info!.tagName, 'v1.4.0');
      expect(info.version, '1.4.0');
      expect(info.canAutoInstall, isTrue);
      expect(info.dmgAssetName, 'Pulse-Training-macOS.dmg');
    });

    test('returns null when remote release is same or older', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.3.0',
            'name': 'Pulse Training v1.3.0',
            'draft': false,
            'prerelease': false,
            'assets': [],
          }),
          200,
        );
      });

      final service = UpdateService(client: client);
      expect(await service.checkForUpdate(currentVersion: '1.3.0'), isNull);
    });
  });

  group('UpdateService sandbox data migration', () {
    test('copies existing JSON files from sandbox container without overwriting', () async {
      final tmpHome = await Directory.systemTemp.createTemp('pulse_mig_test_');
      addTearDown(() => tmpHome.delete(recursive: true));

      final sandboxDir = Directory(
        '${tmpHome.path}/Library/Containers/${UpdateService.bundleIdentifier}/Data/Library/Application Support/pulse_training_hub',
      );
      await sandboxDir.create(recursive: true);
      await File('${sandboxDir.path}/garmin_session.json')
          .writeAsString('{"token":"garmin_secret"}');
      await File('${sandboxDir.path}/strava_session.json')
          .writeAsString('{"token":"strava_secret"}');

      final targetDir = Directory(
        '${tmpHome.path}/Library/Application Support/pulse_training_hub',
      );
      await targetDir.create(recursive: true);
      await File('${targetDir.path}/strava_session.json')
          .writeAsString('{"token":"already_present"}');

      final copied = await UpdateService.migrateSandboxDataIfNeeded(
        homeDirOverride: tmpHome.path,
      );
      expect(copied, 1);
      expect(
        await File('${targetDir.path}/garmin_session.json').readAsString(),
        '{"token":"garmin_secret"}',
      );
      expect(
        await File('${targetDir.path}/strava_session.json').readAsString(),
        '{"token":"already_present"}',
      );
    });
  });
}
