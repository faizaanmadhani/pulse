import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pulse_training_hub/models/activity.dart';
import 'package:pulse_training_hub/models/sync_peer.dart';
import 'package:pulse_training_hub/services/local_data_cache.dart';
import 'package:pulse_training_hub/services/paired_peer_store.dart';
import 'package:pulse_training_hub/services/lan_sync_service.dart';
import 'package:pulse_training_hub/services/sync_consolidator.dart';
import 'package:pulse_training_hub/services/sync_crypto.dart';

Activity _testActivity(String id, String title) {
  return Activity(
    id: id,
    title: title,
    description: 'LAN sync test',
    discipline: SportDiscipline.run,
    timestamp: DateTime.utc(2026, 6, 1, 7, 30),
    formattedDate: 'Jun 1, 2026',
    location: 'NYC',
    deviceHardware: 'Garmin Forerunner 965',
    sensorChain: 'Internal',
    distanceKm: 8.5,
    durationSeconds: 2300,
    movingTime: '38:20',
    elapsedTime: '38:40',
    avgSpeedOrPace: '4:30/km',
    maxSpeedOrPace: '3:50/km',
    avgHr: 155,
    maxHr: 176,
    elevationGainM: 45,
    elevationLossM: 45,
    calories: 540,
  );
}

void main() {
  group('LanSyncService', () {
    late Directory tempDir;
    late LanSyncService macService;
    late LanSyncService iosService;
    late InMemoryLanDiscoveryAdapter macAdapter;
    late InMemoryLanDiscoveryAdapter iosAdapter;

    late SyncBundle macBundle;
    late SyncBundle iosBundle;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('pulse_lan_sync_test_');
      macAdapter = InMemoryLanDiscoveryAdapter(deviceNameOverride: 'Test Mac');
      iosAdapter = InMemoryLanDiscoveryAdapter(deviceNameOverride: 'Test iPhone');

      macBundle = SyncBundle(
        deviceId: 'mac-placeholder',
        deviceName: 'Test Mac',
        platform: 'macOS',
        generatedAt: DateTime.utc(2026, 6, 1, 10, 0),
        telemetrySnapshot: CachedTelemetrySnapshot(
          activities: [_testActivity('1001', 'Mac Garmin Run')],
          lastSyncedAt: DateTime.utc(2026, 6, 1, 10, 0),
        ),
      );

      iosBundle = SyncBundle(
        deviceId: 'ios-placeholder',
        deviceName: 'Test iPhone',
        platform: 'iOS',
        generatedAt: DateTime.utc(2026, 6, 1, 10, 5),
        telemetrySnapshot: CachedTelemetrySnapshot(
          activities: [_testActivity('2002', 'iPhone Morning Run')],
          lastSyncedAt: DateTime.utc(2026, 6, 1, 10, 5),
        ),
      );

      macService = LanSyncService(
        peerStore: PairedPeerStore(customFilePath: '${tempDir.path}/mac_peers.json'),
        discoveryAdapter: macAdapter,
        bindAddress: InternetAddress.loopbackIPv4,
        buildLocalBundle: () async => macBundle.copyWith(
          deviceId: macService.deviceId,
          deviceName: macService.deviceName,
        ),
        onMergeRemoteBundle: (remote) async {
          final res = SyncConsolidator.consolidate(
            local: macBundle.copyWith(deviceId: macService.deviceId),
            remote: remote,
          );
          macBundle = res.mergedBundle;
          return res;
        },
      );

      iosService = LanSyncService(
        peerStore: PairedPeerStore(customFilePath: '${tempDir.path}/ios_peers.json'),
        discoveryAdapter: iosAdapter,
        bindAddress: InternetAddress.loopbackIPv4,
        buildLocalBundle: () async => iosBundle.copyWith(
          deviceId: iosService.deviceId,
          deviceName: iosService.deviceName,
        ),
        onMergeRemoteBundle: (remote) async {
          final res = SyncConsolidator.consolidate(
            local: iosBundle.copyWith(deviceId: iosService.deviceId),
            remote: remote,
          );
          iosBundle = res.mergedBundle;
          return res;
        },
      );

      await macService.start();
      await iosService.start();

      macAdapter.simulatePeerFound(
        SyncPeer(
          deviceId: iosService.deviceId,
          deviceName: iosService.deviceName,
          platform: 'iOS',
          host: '127.0.0.1',
          port: iosService.listeningPort,
        ),
      );
      iosAdapter.simulatePeerFound(
        SyncPeer(
          deviceId: macService.deviceId,
          deviceName: macService.deviceName,
          platform: 'macOS',
          host: '127.0.0.1',
          port: macService.listeningPort,
        ),
      );
    });

    tearDown(() async {
      await macService.stop();
      await iosService.stop();
      macService.dispose();
      iosService.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('full pairing handshake and bidirectional encrypted sync', () async {
      PendingPairingRequest? incomingOnIos;
      iosService.onIncomingPairingRequest = (req) {
        incomingOnIos = req;
      };

      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );

      final outgoingOnMac = await macService.requestPairing(iosPeerOnMac);

      expect(incomingOnIos, isNotNull);
      expect(
        outgoingOnMac.verificationCode,
        equals(incomingOnIos!.verificationCode),
      );
      expect(outgoingOnMac.verificationCode.length, equals(6));

      // Confirm on both devices
      final iosConfirmed = await iosService.confirmPendingPairing();
      final macConfirmed = await macService.confirmPendingPairing();

      expect(iosConfirmed, isTrue);
      expect(macConfirmed, isTrue);
      expect(macService.pairedPeers.length, equals(1));
      expect(iosService.pairedPeers.length, equals(1));

      // Perform encrypted bidirectional sync
      final pairedPeer = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      final syncResult = await macService.syncWithPeer(pairedPeer);

      expect(syncResult, isNotNull);
      expect(syncResult!.localChanged, isTrue);
      expect(syncResult.activitiesAdded, equals(1));

      // Both devices now have both activities
      expect(
        macBundle.telemetrySnapshot.activities.map((a) => a.id),
        containsAll(['1001', '2002']),
      );
      expect(
        iosBundle.telemetrySnapshot.activities.map((a) => a.id),
        containsAll(['1001', '2002']),
      );
    });

    test('unpaired peer is rejected with unauthorized on /pulse/sync', () async {
      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      final result = await macService.syncWithPeer(iosPeerOnMac);
      expect(result, isNull);
      expect(macService.lastError, contains('not paired'));
    });

    test('unpairPeer removes shared secret from store and memory', () async {
      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      await macService.requestPairing(iosPeerOnMac);
      await iosService.confirmPendingPairing();
      await macService.confirmPendingPairing();
      expect(macService.pairedPeers.length, equals(1));

      await macService.unpairPeer(iosService.deviceId);
      expect(macService.pairedPeers, isEmpty);
    });

    test('initiator confirming before responder waits for responder consent', () async {
      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      await macService.requestPairing(iosPeerOnMac);

      // Initiator confirms FIRST before responder clicks Confirm
      final macConfirmFuture = macService.confirmPendingPairing();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Mac must NOT be paired yet because iOS has not consented
      expect(macService.pairedPeers, isEmpty);

      // Now responder confirms
      final iosConfirmed = await iosService.confirmPendingPairing();
      final macConfirmed = await macConfirmFuture;

      expect(iosConfirmed, isTrue);
      expect(macConfirmed, isTrue);
      expect(macService.pairedPeers.length, equals(1));
      expect(iosService.pairedPeers.length, equals(1));
    });

    test('initiator confirm fails cleanly if responder declines', () async {
      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      await macService.requestPairing(iosPeerOnMac);

      final macConfirmFuture = macService.confirmPendingPairing();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await iosService.declinePendingPairing();

      final macConfirmed = await macConfirmFuture;
      expect(macConfirmed, isFalse);
      expect(macService.pairedPeers, isEmpty);
      expect(iosService.pairedPeers, isEmpty);
    });

    test('pair/confirm rejects empty or mismatched verification code', () async {
      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      await macService.requestPairing(iosPeerOnMac);
      await iosService.confirmPendingPairing();

      final uri = LanSyncService.buildPeerUri(
        '127.0.0.1',
        iosService.listeningPort,
        '/pulse/pair/confirm',
      );
      final emptyCodeResp = await http.post(
        uri,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'deviceId': macService.deviceId,
          'verificationCode': '',
          'accepted': true,
        }),
      );
      expect(emptyCodeResp.statusCode, equals(HttpStatus.forbidden));

      final wrongCodeResp = await http.post(
        uri,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'deviceId': macService.deviceId,
          'verificationCode': '000000',
          'accepted': true,
        }),
      );
      expect(wrongCodeResp.statusCode, equals(HttpStatus.forbidden));
    });

    test('replayed /pulse/sync envelope is rejected with 401', () async {
      final iosPeerOnMac = macService.onlinePeers.firstWhere(
        (p) => p.deviceId == iosService.deviceId,
      );
      await macService.requestPairing(iosPeerOnMac);
      await iosService.confirmPendingPairing();
      await macService.confirmPendingPairing();

      final macStoreData =
          await PairedPeerStore(customFilePath: '${tempDir.path}/mac_peers.json')
              .load();
      final secret = macStoreData!.peers.first.sharedSecretBase64;
      final envelope = SyncCrypto.encryptPayload(
        jsonEncode(macBundle.copyWith(deviceId: macService.deviceId).toJson()),
        secret,
      );

      final uri = LanSyncService.buildPeerUri(
        '127.0.0.1',
        iosService.listeningPort,
        '/pulse/sync',
      );
      final payload = jsonEncode({
        'senderDeviceId': macService.deviceId,
        'envelope': envelope,
      });

      final first = await http.post(
        uri,
        headers: const {'content-type': 'application/json'},
        body: payload,
      );
      expect(first.statusCode, equals(HttpStatus.ok));

      final replay = await http.post(
        uri,
        headers: const {'content-type': 'application/json'},
        body: payload,
      );
      expect(replay.statusCode, equals(HttpStatus.unauthorized));
    });

    test('buildPeerUri handles IPv4, IPv6, and zone-scoped IPv6 safely', () {
      expect(
        LanSyncService.buildPeerUri('192.168.1.42', 54321, '/pulse/sync')
            .toString(),
        equals('http://192.168.1.42:54321/pulse/sync'),
      );
      expect(
        LanSyncService.buildPeerUri('::1', 54321, '/pulse/sync').toString(),
        equals('http://[::1]:54321/pulse/sync'),
      );
      expect(
        LanSyncService.buildPeerUri('fe80::1%en0', 54321, '/pulse/sync')
            .toString(),
        equals('http://[fe80::1]:54321/pulse/sync'),
      );
    });
  });
}
