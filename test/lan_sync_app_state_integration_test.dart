import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_training_hub/models/sync_peer.dart';
import 'package:pulse_training_hub/models/training_plan.dart';
import 'package:pulse_training_hub/services/garmin_auth_store.dart';
import 'package:pulse_training_hub/services/lan_sync_service.dart';
import 'package:pulse_training_hub/services/local_data_cache.dart';
import 'package:pulse_training_hub/services/paired_peer_store.dart';
import 'package:pulse_training_hub/services/strava_auth_store.dart';
import 'package:pulse_training_hub/services/training_plan_store.dart';
import 'package:pulse_training_hub/state/app_state.dart';
import 'package:pulse_training_hub/utils/unit_formatter.dart';

void main() {
  test('two AppState instances pair and sync training plans & preferences over LAN', () async {
    final tempDir = await Directory.systemTemp.createTemp('pulse_appstate_sync_');
    addTearDown(() => tempDir.delete(recursive: true));

    final adapterA = InMemoryLanDiscoveryAdapter(deviceNameOverride: 'MacBook Pro');
    final adapterB = InMemoryLanDiscoveryAdapter(deviceNameOverride: 'iPhone 16 Pro');

    final serviceA = LanSyncService(
      peerStore: PairedPeerStore(customFilePath: '${tempDir.path}/peers_a.json'),
      discoveryAdapter: adapterA,
      bindAddress: InternetAddress.loopbackIPv4,
      debounceDuration: const Duration(milliseconds: 50),
    );
    final serviceB = LanSyncService(
      peerStore: PairedPeerStore(customFilePath: '${tempDir.path}/peers_b.json'),
      discoveryAdapter: adapterB,
      bindAddress: InternetAddress.loopbackIPv4,
      debounceDuration: const Duration(milliseconds: 50),
    );

    final stateA = AppState(
      autoRestoreSession: false,
      enableLanSync: true,
      lanSyncService: serviceA,
      authStore: GarminAuthStore(customFilePath: '${tempDir.path}/garmin_a.json'),
      stravaStore: StravaAuthStore(customFilePath: '${tempDir.path}/strava_a.json'),
      dataCache: LocalDataCache(customFilePath: '${tempDir.path}/cache_a.json'),
      trainingPlanStore: TrainingPlanStore(customFilePath: '${tempDir.path}/plan_a.json'),
    );
    final stateB = AppState(
      autoRestoreSession: false,
      enableLanSync: true,
      lanSyncService: serviceB,
      authStore: GarminAuthStore(customFilePath: '${tempDir.path}/garmin_b.json'),
      stravaStore: StravaAuthStore(customFilePath: '${tempDir.path}/strava_b.json'),
      dataCache: LocalDataCache(customFilePath: '${tempDir.path}/cache_b.json'),
      trainingPlanStore: TrainingPlanStore(customFilePath: '${tempDir.path}/plan_b.json'),
    );

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(stateA.isLanSyncRunning, isTrue);
    expect(stateB.isLanSyncRunning, isTrue);

    final peerB = SyncPeer(
      deviceId: serviceB.deviceId,
      deviceName: 'iPhone 16 Pro',
      platform: 'iOS',
      host: '127.0.0.1',
      port: serviceB.listeningPort,
    );
    adapterA.simulatePeerFound(peerB);
    expect(stateA.nearbyUnpairedPeers, hasLength(1));

    await stateA.pairWithPeer(peerB);
    expect(stateA.pendingPairingRequest, isNotNull);
    expect(stateB.pendingPairingRequest, isNotNull);
    expect(
      stateA.pendingPairingRequest!.verificationCode,
      equals(stateB.pendingPairingRequest!.verificationCode),
    );

    await stateB.confirmPendingPairing();
    await stateA.confirmPendingPairing();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(stateA.connectedOnlinePeers, hasLength(1));

    // Mutate stateA: add a training plan and toggle unit system
    final now = DateTime.now().toUtc();
    final plan = TrainingPlan(
      id: 'plan-lan-1',
      name: 'LAN Sync Marathon',
      createdAt: now,
      updatedAt: now,
      config: const TrainingPlanConfig(
        raceName: 'Berlin Marathon',
        raceDistance: '42.2 km',
        raceDate: '2026-09-27',
        weeklyHoursBudget: 10.0,
        longRunDay: 'Sunday',
        longRideDay: 'Saturday',
        restDay: 'Monday',
        limiterSport: 'Run',
      ),
      coachOverview: 'Test plan for LAN sync.',
      weeks: const [],
    );
    await stateA.applyGeneratedPlan(plan);
    stateA.setUnitSystem(UnitSystem.imperial);

    await stateA.syncWithPeer(stateA.connectedOnlinePeers.first);

    expect(stateB.activeTrainingPlans.map((p) => p.id), contains('plan-lan-1'));
    expect(stateB.unitSystem, equals(UnitSystem.imperial));

    stateA.dispose();
    stateB.dispose();
  });
}
