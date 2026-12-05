import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Metadata for a newer Pulse release published on GitHub Releases.
class AppUpdateInfo {
  final String tagName;
  final String version;
  final String releaseName;
  final String releaseNotes;
  final String htmlUrl;
  final String? dmgDownloadUrl;
  final String? dmgAssetName;
  final DateTime? publishedAt;

  const AppUpdateInfo({
    required this.tagName,
    required this.version,
    required this.releaseName,
    required this.releaseNotes,
    required this.htmlUrl,
    this.dmgDownloadUrl,
    this.dmgAssetName,
    this.publishedAt,
  });

  bool get canAutoInstall =>
      dmgDownloadUrl != null && dmgDownloadUrl!.trim().isNotEmpty;
}

class UpdateException implements Exception {
  final String message;

  const UpdateException(this.message);

  @override
  String toString() => message;
}

/// Checks GitHub Releases for newer macOS versions of Pulse and performs
/// in-place `.app` bundle replacement without touching user data in
/// `~/Library/Application Support/pulse_training_hub/`.
class UpdateService {
  static const String repoOwner = 'faizaanmadhani';
  static const String repoName = 'pulse';
  static const String fallbackVersion = '1.4.0';
  static const String bundleIdentifier = 'com.example.pulseTrainingHub';
  static const Duration _httpTimeout = Duration(seconds: 15);

  final http.Client _client;
  final bool _ownsClient;

  UpdateService({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Resolves the running macOS `.app` bundle path from [executablePath]
  /// (e.g. `/Applications/Pulse Training.app/Contents/MacOS/Pulse Training`
  /// -> `/Applications/Pulse Training.app`).
  static String? resolveRunningAppBundlePath({String? executablePath}) {
    final exe = (executablePath ?? Platform.resolvedExecutable).trim();
    if (exe.isEmpty) return null;
    final parts = exe.split('/');
    for (int i = parts.length - 1; i >= 0; i--) {
      if (parts[i].endsWith('.app')) {
        return parts.sublist(0, i + 1).join('/');
      }
    }
    return null;
  }

  /// Reads `CFBundleShortVersionString` from the running `.app` bundle's
  /// `Contents/Info.plist`, falling back to [fallbackVersion] during dev/tests.
  static String resolveCurrentVersion({String? executablePath}) {
    try {
      final appBundle = resolveRunningAppBundlePath(
        executablePath: executablePath,
      );
      if (appBundle != null) {
        final plist = File('$appBundle/Contents/Info.plist');
        if (plist.existsSync()) {
          final content = plist.readAsStringSync();
          final match = RegExp(
            r'<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>',
          ).firstMatch(content);
          final parsed = match?.group(1)?.trim();
          if (parsed != null && parsed.isNotEmpty) {
            return normalizeVersion(parsed);
          }
        }
      }
    } catch (_) {}
    return fallbackVersion;
  }

  /// Strips leading `v`/`V` and any `+build` or `-prerelease` suffix.
  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx != -1) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx != -1) s = s.substring(0, dashIdx);
    return s.trim();
  }

  /// Returns `true` if [remoteVersion] is strictly newer than [currentVersion].
  static bool isNewerVersion(String remoteVersion, String currentVersion) {
    final remoteParts = _parseVersionParts(remoteVersion);
    final currentParts = _parseVersionParts(currentVersion);
    if (remoteParts == null || currentParts == null) return false;
    final maxLen = remoteParts.length > currentParts.length
        ? remoteParts.length
        : currentParts.length;
    for (int i = 0; i < maxLen; i++) {
      final r = i < remoteParts.length ? remoteParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (r != c) return r > c;
    }
    return false;
  }

  static List<int>? _parseVersionParts(String raw) {
    final norm = normalizeVersion(raw);
    if (norm.isEmpty) return null;
    final segments = norm.split('.');
    final out = <int>[];
    for (final seg in segments) {
      final parsed = int.tryParse(seg);
      if (parsed == null || parsed < 0) return null;
      out.add(parsed);
    }
    return out;
  }

  /// Migrates existing Pulse JSON files (Garmin/Strava sessions, cache, plans)
  /// from an older macOS App Sandbox container into the standard
  /// `~/Library/Application Support/pulse_training_hub/` directory so users
  /// never need to re-link accounts after upgrading from a sandboxed build.
  static Future<int> migrateSandboxDataIfNeeded({
    String? homeDirOverride,
  }) async {
    if (!Platform.isMacOS && homeDirOverride == null) return 0;
    final home = homeDirOverride ?? Platform.environment['HOME'];
    if (home == null || home.isEmpty) return 0;

    final sandboxDir = Directory(
      '$home/Library/Containers/$bundleIdentifier/Data/Library/Application Support/pulse_training_hub',
    );
    final targetDir = Directory(
      '$home/Library/Application Support/pulse_training_hub',
    );

    try {
      if (!await sandboxDir.exists()) return 0;
      // Avoid self-copy if still running inside a sandboxed container.
      if (sandboxDir.resolveSymbolicLinksSync() ==
          (await targetDir.exists()
              ? targetDir.resolveSymbolicLinksSync()
              : targetDir.path)) {
        return 0;
      }

      await targetDir.create(recursive: true);
      int copied = 0;
      await for (final entity in sandboxDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.endsWith('.json')) continue;
        final dest = File('${targetDir.path}/$name');
        if (await dest.exists()) continue;
        await entity.copy(dest.path);
        try {
          await Process.run('chmod', ['600', dest.path]);
        } catch (_) {}
        copied++;
      }
      return copied;
    } catch (_) {
      return 0;
    }
  }

  /// Queries GitHub Releases `/latest` and returns [AppUpdateInfo] if a newer
  /// release exists, or `null` if already up to date.
  Future<AppUpdateInfo?> checkForUpdate({String? currentVersion}) async {
    final current = normalizeVersion(currentVersion ?? resolveCurrentVersion());
    final uri = Uri.https(
      'api.github.com',
      '/repos/$repoOwner/$repoName/releases/latest',
    );
    final res = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'PulseTrainingHub',
          },
        )
        .timeout(_httpTimeout);

    if (res.statusCode == 404) {
      return null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw UpdateException(
        'GitHub update check failed (HTTP ${res.statusCode}).',
      );
    }

    final decoded = jsonDecode(res.body);
    if (decoded is! Map) {
      throw const UpdateException('Unexpected GitHub release payload.');
    }
    final data = Map<String, dynamic>.from(decoded);
    if (data['draft'] == true || data['prerelease'] == true) {
      return null;
    }

    final tagName = (data['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty || !isNewerVersion(tagName, current)) {
      return null;
    }

    String? dmgUrl;
    String? dmgName;
    final assets = data['assets'];
    if (assets is List) {
      for (final rawAsset in assets) {
        if (rawAsset is! Map) continue;
        final name = (rawAsset['name'] ?? '').toString();
        final url = (rawAsset['browser_download_url'] ?? '').toString();
        if (name.toLowerCase().endsWith('.dmg') && url.isNotEmpty) {
          dmgName = name;
          dmgUrl = url;
          break;
        }
      }
    }

    return AppUpdateInfo(
      tagName: tagName,
      version: normalizeVersion(tagName),
      releaseName: (data['name'] ?? tagName).toString().trim(),
      releaseNotes: (data['body'] ?? '').toString().trim(),
      htmlUrl: (data['html_url'] ??
              'https://github.com/$repoOwner/$repoName/releases/tag/$tagName')
          .toString()
          .trim(),
      dmgDownloadUrl: dmgUrl,
      dmgAssetName: dmgName,
      publishedAt: data['published_at'] != null
          ? DateTime.tryParse(data['published_at'].toString())
          : null,
    );
  }

  /// Downloads the `.dmg` asset from [info], mounts it, atomically swaps the
  /// running `.app` bundle via a detached helper script, and relaunches Pulse.
  /// All user data in `~/Library/Application Support/pulse_training_hub/` is
  /// untouched.
  Future<void> downloadAndInstallUpdate(
    AppUpdateInfo info, {
    void Function(double progress, String status)? onProgress,
    bool exitAfterSpawn = true,
  }) async {
    if (!Platform.isMacOS) {
      throw const UpdateException('In-place updates are only supported on macOS.');
    }
    final url = info.dmgDownloadUrl;
    if (url == null || url.isEmpty) {
      throw const UpdateException(
        'This release does not include a macOS .dmg asset.',
      );
    }

    final targetApp = resolveRunningAppBundlePath() ??
        '/Applications/Pulse Training.app';
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final dmgFile = File('${Directory.systemTemp.path}/pulse_update_$stamp.dmg');
    final mountDir = '${Directory.systemTemp.path}/pulse_update_mount_$stamp';

    onProgress?.call(0.05, 'Downloading ${info.tagName}…');

    final request = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = 'PulseTrainingHub';
    final streamed = await _client.send(request);
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw UpdateException(
        'Failed to download update DMG (HTTP ${streamed.statusCode}).',
      );
    }

    final totalBytes = streamed.contentLength ?? 0;
    int received = 0;
    final sink = dmgFile.openWrite();
    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          final frac = (received / totalBytes).clamp(0.0, 1.0);
          onProgress?.call(
            0.05 + frac * 0.75,
            'Downloading ${info.tagName} (${(frac * 100).round()}%)…',
          );
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    onProgress?.call(0.85, 'Mounting installer image…');
    final attach = await Process.run('hdiutil', [
      'attach',
      dmgFile.path,
      '-nobrowse',
      '-readonly',
      '-mountpoint',
      mountDir,
    ]);
    if (attach.exitCode != 0) {
      try {
        await dmgFile.delete();
      } catch (_) {}
      throw UpdateException(
        'Failed to mount update DMG: ${attach.stderr.toString().trim()}',
      );
    }

    final sourceApp = Directory('$mountDir/Pulse Training.app');
    if (!await sourceApp.exists()) {
      await Process.run('hdiutil', ['detach', mountDir, '-force']);
      try {
        await dmgFile.delete();
      } catch (_) {}
      throw const UpdateException(
        'Mounted DMG did not contain Pulse Training.app.',
      );
    }

    onProgress?.call(0.95, 'Installing ${info.tagName} & relaunching…');

    final currentPid = pid;
    final script = '''
PID=$currentPid
TARGET_APP=${_shellQuote(targetApp)}
SOURCE_APP=${_shellQuote(sourceApp.path)}
MOUNT_DIR=${_shellQuote(mountDir)}
DMG_PATH=${_shellQuote(dmgFile.path)}
BACKUP_APP="\${TARGET_APP}.pulse_update_bak"

i=0
while kill -0 "\$PID" 2>/dev/null && [ \$i -lt 50 ]; do
  sleep 0.2
  i=\$((i + 1))
done

rm -rf "\$BACKUP_APP"
if [ -d "\$TARGET_APP" ]; then
  mv "\$TARGET_APP" "\$BACKUP_APP" || exit 1
fi

if ditto "\$SOURCE_APP" "\$TARGET_APP"; then
  rm -rf "\$BACKUP_APP"
else
  rm -rf "\$TARGET_APP"
  if [ -d "\$BACKUP_APP" ]; then
    mv "\$BACKUP_APP" "\$TARGET_APP"
  fi
  hdiutil detach "\$MOUNT_DIR" -force >/dev/null 2>&1
  rm -f "\$DMG_PATH"
  exit 1
fi

xattr -cr "\$TARGET_APP" >/dev/null 2>&1 || true
hdiutil detach "\$MOUNT_DIR" -force >/dev/null 2>&1
rm -f "\$DMG_PATH"
open "\$TARGET_APP"
''';

    await Process.start(
      '/bin/sh',
      ['-c', script],
      mode: ProcessStartMode.detached,
    );

    if (exitAfterSpawn) {
      exit(0);
    }
  }

  static String _shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";
}
