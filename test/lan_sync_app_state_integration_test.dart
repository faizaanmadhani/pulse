import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_training_hub/models/activity.dart';
import 'package:pulse_training_hub/models/performance_metrics.dart';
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

  test('LAN sync immediately signs in peer with Garmin/Strava OAuth and preserves full profile', () async {
    final tempDir = await Directory.systemTemp.createTemp('pulse_appstate_oauth_sync_');
    addTearDown(() => tempDir.delete(recursive: true));

    final garminStoreA = GarminAuthStore(customFilePath: '${tempDir.path}/garmin_a.json');
    final stravaStoreA = StravaAuthStore(customFilePath: '${tempDir.path}/strava_a.json');
    await garminStoreA.save(
      GarminSession(
        oauth1Token: 'o1-tok',
        oauth1TokenSecret: 'o1-sec',
        accessToken: 'garmin-access-123',
        refreshToken: 'garmin-refresh-123',
        expiresAt: DateTime.utc(2027, 1, 1),
        consumerKey: 'ck',
        consumerSecret: 'cs',
      ),
      profile: const GarminUserProfile(
        displayName: 'jrunner',
        fullName: 'Jane Runner',
      ),
    );
    await stravaStoreA.save(
      StravaSession(
        accessToken: 'strava-access-456',
        refreshToken: 'strava-refresh-456',
        expiresAt: DateTime.utc(2027, 1, 1),
        clientId: 'cid',
        clientSecret: 'csec',
        athleteName: 'Jane Runner',
        athleteId: '42',
      ),
    );

    final adapterA = InMemoryLanDiscoveryAdapter(deviceNameOverride: 'MacBook Pro');
    final adapterB = InMemoryLanDiscoveryAdapter(deviceNameOverride: 'iPhone 16 Pro');

    final serviceA = LanSyncService(
      peerStore: PairedPeerStore(customFilePath: '${tempDir.path}/peers_a.json'),
      discoveryAdapter: adapterA,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    final serviceB = LanSyncService(
      peerStore: PairedPeerStore(customFilePath: '${tempDir.path}/peers_b.json'),
      discoveryAdapter: adapterB,
      bindAddress: InternetAddress.loopbackIPv4,
    );

    final stateA = AppState(
      autoRestoreSession: false,
      enableLanSync: true,
      lanSyncService: serviceA,
      authStore: garminStoreA,
      stravaStore: stravaStoreA,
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

    stateA.activities = [
      Activity(
        id: '9001',
        title: 'Threshold Run',
        description: 'Synced run',
        discipline: SportDiscipline.run,
        timestamp: DateTime.utc(2026, 6, 1, 8, 0),
        formattedDate: 'Jun 1, 2026',
        location: 'SF',
        deviceHardware: 'Garmin Forerunner 965',
        sensorChain: 'Internal',
        distanceKm: 10.0,
        durationSeconds: 2600,
        movingTime: '43:20',
        elapsedTime: '43:30',
        avgSpeedOrPace: '4:20/km',
        maxSpeedOrPace: '3:55/km',
        avgHr: 162,
        maxHr: 180,
        elevationGainM: 80,
        elevationLossM: 80,
        calories: 650,
      ),
    ];
    stateA.profile = const AthletePhysiologicalProfile(
      restingHr: 48,
      hrvMs: 74,
      ftpWatts: 275,
      weightKg: 64.5,
      vo2MaxEst: 58.0,
      enduranceScore: 8200,
      hillScore: 78,
      dailySteps: 11200,
      activeCalories: 890,
    );

    await Future<void>.delayed(const Duration(milliseconds: 100));
    final peerB = SyncPeer(
      deviceId: serviceB.deviceId,
      deviceName: 'iPhone 16 Pro',
      platform: 'iOS',
      host: '127.0.0.1',
      port: serviceB.listeningPort,
    );
    adapterA.simulatePeerFound(peerB);
    await stateA.pairWithPeer(peerB);
    await stateB.confirmPendingPairing();
    await stateA.confirmPendingPairing();

    expect(stateB.isSignedIn, isFalse);
    expect(stateB.isStravaConnected, isFalse);

    await stateA.syncWithPeer(stateA.connectedOnlinePeers.first);

    expect(stateB.isSignedIn, isTrue);
    expect(stateB.userProfile?.fullName, equals('Jane Runner'));
    expect(stateB.isStravaConnected, isTrue);
    expect(stateB.stravaSession?.athleteName, equals('Jane Runner'));
    expect(stateB.profile.ftpWatts, equals(275));
    expect(stateB.profile.weightKg, equals(64.5));
    expect(stateB.profile.enduranceScore, equals(8200));
    expect(stateB.profile.hillScore, equals(78));

    stateA.dispose();
    stateB.dispose();
  });
}
