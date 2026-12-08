import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/sync_peer.dart';

/// Persisted snapshot of this device's LAN sync identity and trusted peers.
class PairedPeerStoreData {
  final String deviceId;
  final String deviceName;
  final List<PairedPeerRecord> peers;

  const PairedPeerStoreData({
    required this.deviceId,
    required this.deviceName,
    this.peers = const [],
  });

  PairedPeerStoreData copyWith({
    String? deviceId,
    String? deviceName,
    List<PairedPeerRecord>? peers,
  }) {
    return PairedPeerStoreData(
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      peers: peers ?? this.peers,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': PairedPeerStore.schemaVersion,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'peers': peers.map((p) => p.toJson()).toList(),
      };

  factory PairedPeerStoreData.fromJson(Map<String, dynamic> json) {
    final rawPeers = json['peers'];
    final peers = <PairedPeerRecord>[];
    if (rawPeers is List) {
      for (final item in rawPeers) {
        if (item is Map) {
          final record = PairedPeerRecord.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (record.deviceId.isNotEmpty &&
              record.sharedSecretBase64.isNotEmpty) {
            peers.add(record);
          }
        }
      }
    }
    return PairedPeerStoreData(
      deviceId: (json['deviceId'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? '',
      peers: peers,
    );
  }
}

/// Persists local device identity (`deviceId` UUID v4 + friendly name) and
/// trusted [PairedPeerRecord] entries in Application Support.
class PairedPeerStore {
  static const int schemaVersion = 1;
  static final Map<String, Future<void>> _locks = {};
  static int _tmpCounter = 0;

  final String? customFilePath;

  const PairedPeerStore({this.customFilePath});

  static Future<T> _synchronized<T>(
    String path,
    Future<T> Function() action,
  ) async {
    final previous = _locks[path] ?? Future<void>.value();
    final completer = Completer<void>();
    _locks[path] = completer.future;
    try {
      try {
        await previous;
      } catch (_) {}
      return await action();
    } finally {
      if (identical(_locks[path], completer.future)) {
        _locks.remove(path);
      }
      completer.complete();
    }
  }

  File _getStoreFile() {
    if (customFilePath != null && customFilePath!.isNotEmpty) {
      return File(customFilePath!);
    }
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return File(
        '$home/Library/Application Support/pulse_training_hub/paired_peers.json',
      );
    }
    return File(
      '${Directory.systemTemp.path}/pulse_training_hub_paired_peers.json',
    );
  }

  /// Generates a cryptographically random UUID v4 string.
  static String generateUuidV4([Random? rng]) {
    final random = rng ?? Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-'
        '${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-'
        '${h.substring(20, 32)}';
  }

  static String _defaultDeviceName() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) {
        return host.replaceAll('.local', '');
      }
    } catch (_) {}
    return Platform.isIOS ? 'Pulse iPhone' : 'Pulse Mac';
  }

  /// Loads the persisted peer store, or returns `null` if missing/corrupt.
  Future<PairedPeerStoreData?> load() async {
    final file = _getStoreFile();
    return _synchronized(file.path, () async {
      try {
        if (!await file.exists()) return null;
        final raw = await file.readAsString();
        if (raw.trim().isEmpty) return null;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return null;
        final data = PairedPeerStoreData.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (data.deviceId.isEmpty) return null;
        return data;
      } catch (_) {
        return null;
      }
    });
  }

  /// Loads or initializes the local device identity and paired peer list.
  Future<PairedPeerStoreData> loadOrCreate({String? defaultDeviceName}) async {
    final existing = await load();
    if (existing != null && existing.deviceId.isNotEmpty) {
      if (existing.deviceName.isNotEmpty) return existing;
      final updated = existing.copyWith(
        deviceName: defaultDeviceName ?? _defaultDeviceName(),
      );
      await save(updated);
      return updated;
    }

    final created = PairedPeerStoreData(
      deviceId: generateUuidV4(),
      deviceName: defaultDeviceName ?? _defaultDeviceName(),
      peers: const [],
    );
    await save(created);
    return created;
  }

  /// Atomically writes [data] to disk via a unique `.tmp` file + rename and
  /// restricts permissions to `0600` on macOS/Linux.
  Future<void> save(PairedPeerStoreData data) async {
    final file = _getStoreFile();
    await _synchronized(file.path, () async {
      await file.parent.create(recursive: true);
      final encoded = jsonEncode(data.toJson());
      final tmpFile = File(
        '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.${_tmpCounter++}',
      );
      var renamed = false;

      try {
        await tmpFile.writeAsString(encoded, flush: true);
        if (!Platform.isWindows && !Platform.isIOS) {
          try {
            await Process.run('chmod', ['600', tmpFile.path]);
          } catch (_) {}
        }

        await tmpFile.rename(file.path);
        renamed = true;

        if (!Platform.isWindows && !Platform.isIOS) {
          try {
            await Process.run('chmod', ['600', file.path]);
          } catch (_) {}
        }
      } finally {
        if (!renamed && await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
      }
    });
  }

  Future<PairedPeerStoreData> upsertPeer(PairedPeerRecord record) async {
    final current = await loadOrCreate();
    final updatedPeers = List<PairedPeerRecord>.from(current.peers);
    final idx = updatedPeers.indexWhere((p) => p.deviceId == record.deviceId);
    if (idx >= 0) {
      updatedPeers[idx] = record;
    } else {
      updatedPeers.add(record);
    }
    final next = current.copyWith(peers: updatedPeers);
    await save(next);
    return next;
  }

  Future<PairedPeerStoreData> removePeer(String deviceId) async {
    final current = await loadOrCreate();
    final updatedPeers =
        current.peers.where((p) => p.deviceId != deviceId).toList();
    final next = current.copyWith(peers: updatedPeers);
    await save(next);
    return next;
  }

  Future<void> clear() async {
    final file = _getStoreFile();
    await _synchronized(file.path, () async {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    });
  }
}
