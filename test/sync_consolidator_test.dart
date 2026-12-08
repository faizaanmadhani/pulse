import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_training_hub/models/activity.dart';
import 'package:pulse_training_hub/models/device_status.dart';
import 'package:pulse_training_hub/models/performance_metrics.dart';
import 'package:pulse_training_hub/models/strava_enrichment.dart';
import 'package:pulse_training_hub/models/sync_peer.dart';
import 'package:pulse_training_hub/models/training_plan.dart';
import 'package:pulse_training_hub/services/local_data_cache.dart';
import 'package:pulse_training_hub/services/sync_consolidator.dart';

Activity _makeActivity({
  required String id,
  required String title,
  String deviceHardware = 'Pulse App',
  List<GpsPoint> routePoints = const [],
  List<ActivitySplit> splits = const [],
  DateTime? timestamp,
}) {
  return Activity(
    id: id,
    title: title,
    description: 'Test activity',
    discipline: SportDiscipline.run,
    timestamp: timestamp ?? DateTime.utc(2026, 5, 10, 8, 0),
    formattedDate: 'May 10, 2026',
    location: 'Boston',
    deviceHardware: deviceHardware,
    sensorChain: 'Internal',
    distanceKm: 10.0,
    durationSeconds: 2700,
    movingTime: '45:00',
    elapsedTime: '45:30',
    avgSpeedOrPace: '4:30/km',
    maxSpeedOrPace: '3:55/km',
    avgHr: 152,
    maxHr: 174,
    elevationGainM: 80,
    elevationLossM: 75,
    calories: 650,
    routePoints: routePoints,
    splits: splits,
  );
}

TrainingPlan _makePlan({
  required String id,
  required String name,
  required DateTime updatedAt,
  WorkoutStatus workoutStatus = WorkoutStatus.scheduled,
  DateTime? garminSyncedAt,
}) {
  return TrainingPlan(
    id: id,
    name: name,
    createdAt: DateTime.utc(2026, 5, 1),
    updatedAt: updatedAt,
    config: const TrainingPlanConfig(
      raceName: 'Boston 70.3',
      raceDistance: '70.3',
      raceDate: '2026-09-12',
      weeklyHoursBudget: 10,
      longRunDay: 'Sunday',
      longRideDay: 'Saturday',
      restDay: 'Friday',
      limiterSport: 'Swim',
    ),
    coachOverview: 'Build aerobic base',
    weeks: [
      TrainingWeek(
        weekNumber: 1,
        startDate: '2026-05-04',
        phaseName: 'Base',
        focusSummary: 'Aerobic',
        targetHours: 8,
        targetTss: 400,
        workouts: [
          PlannedWorkout(
            id: 'w1_d1',
            date: '2026-05-05',
            title: 'Easy Run',
            discipline: SportDiscipline.run,
            archetype: WorkoutArchetype.easy,
            estimatedDurationMinutes: 45,
            status: workoutStatus,
            garminSyncedAt: garminSyncedAt,
          ),
        ],
      ),
    ],
  );
}

void main() {
  group('SyncConsolidator', () {
    test('Garmin/Strava-sourced activity always beats Pulse-only activity and disjoint activities are preserved', () {
      final t1 = DateTime.utc(2026, 5, 10, 10, 0);
      final t2 = DateTime.utc(2026, 5, 10, 12, 0);

      final localPulse = _makeActivity(
        id: 'pulse_123',
        title: 'Pulse Morning Run',
        deviceHardware: 'Pulse iOS',
      );
      final remoteGarmin = _makeActivity(
        id: 'pulse_123',
        title: 'Garmin Forerunner Morning Run',
        deviceHardware: 'Garmin Forerunner 965',
        routePoints: const [GpsPoint(42.36, -71.05)],
      );
      final remoteOnly = _makeActivity(
        id: '1987654321',
        title: 'Afternoon Bike',
        deviceHardware: 'Garmin Edge 840',
        timestamp: t2,
      );
      final localOnly = _makeActivity(
        id: 'pulse_999',
        title: 'Evening Swim',
        deviceHardware: 'Pulse Mac',
        timestamp: t1,
      );

      final local = SyncBundle(
        deviceId: 'mac-1',
        deviceName: 'MacBook Pro',
        platform: 'macOS',
        generatedAt: t2,
        telemetrySnapshot: CachedTelemetrySnapshot(
          activities: [localPulse, localOnly],
          lastSyncedAt: t2, // local snapshot is newer, yet Garmin/Strava still wins
        ),
      );

      final remote = SyncBundle(
        deviceId: 'ios-1',
        deviceName: 'iPhone',
        platform: 'iOS',
        generatedAt: t1,
        telemetrySnapshot: CachedTelemetrySnapshot(
          activities: [remoteGarmin, remoteOnly],
          stravaEnrichments: {
            'pulse_123': StravaActivityEnrichment(
              stravaId: '999',
              title: 'Morning Run',
              kudosCount: 5,
              commentCount: 0,
              sportType: 'Run',
              startDate: t1,
              distanceM: 10000,
              movingTimeSec: 2700,
            ),
          },
          lastSyncedAt: t1,
        ),
      );

      final result = SyncConsolidator.consolidate(local: local, remote: remote);
      expect(result.localChanged, isTrue);
      expect(result.activitiesAdded, equals(1));

      final merged = result.mergedBundle.telemetrySnapshot.activities;
      expect(merged.length, equals(3));

      final merged123 = merged.firstWhere((a) => a.id == 'pulse_123');
      expect(merged123.title, equals('Garmin Forerunner Morning Run'));
      expect(merged123.routePoints.length, equals(1));
    });

    test('training plans resolve by newer updatedAt and deletion tombstones win when newer', () {
      final t1 = DateTime.utc(2026, 5, 10, 9, 0);
      final t2 = DateTime.utc(2026, 5, 10, 10, 0);
      final t3 = DateTime.utc(2026, 5, 10, 11, 0);

      final local = SyncBundle(
        deviceId: 'mac-1',
        deviceName: 'Mac',
        platform: 'macOS',
        generatedAt: t2,
        trainingPlans: [
          _makePlan(id: 'plan-1', name: 'Old Plan Name', updatedAt: t1),
          _makePlan(id: 'plan-deleted', name: 'To Delete', updatedAt: t2),
        ],
        planUpdatedAt: {'plan-1': t1, 'plan-deleted': t2},
      );

      final remote = SyncBundle(
        deviceId: 'ios-1',
        deviceName: 'iPhone',
        platform: 'iOS',
        generatedAt: t3,
        trainingPlans: [
          _makePlan(
            id: 'plan-1',
            name: 'Updated Plan Name',
            updatedAt: t2,
            workoutStatus: WorkoutStatus.completed,
          ),
        ],
        planUpdatedAt: {'plan-1': t2},
        deletedPlanTombstones: {'plan-deleted': t3},
      );

      final result = SyncConsolidator.consolidate(local: local, remote: remote);
      expect(result.localChanged, isTrue);
      expect(result.plansUpdated, equals(2));
      expect(result.mergedBundle.trainingPlans.length, equals(1));
      expect(
        result.mergedBundle.trainingPlans.first.name,
        equals('Updated Plan Name'),
      );
      expect(
        result.mergedBundle.trainingPlans.first.allWorkouts.first.status,
        equals(WorkoutStatus.completed),
      );
      expect(
        result.mergedBundle.deletedPlanTombstones['plan-deleted'],
        equals(t3),
      );
    });

    test('physiology profile, connected devices, OAuth sessions, and preferences merge deterministically', () {
      final t1 = DateTime.utc(2026, 5, 10, 9, 0);
      final t2 = DateTime.utc(2026, 5, 10, 10, 0);

      final local = SyncBundle(
        deviceId: 'mac-1',
        deviceName: 'Mac',
        platform: 'macOS',
        generatedAt: t1,
        telemetrySnapshot: CachedTelemetrySnapshot(
          lastSyncedAt: t1,
          profile: const AthletePhysiologicalProfile(
            restingHr: 48,
            ftpWatts: 280,
          ),
          connectedDevices: const [
            ConnectedDevice(
              id: 'dev-1',
              name: 'FR 965',
              category: 'Watch',
              protocol: 'BLE',
              state: DeviceConnectionState.connected,
              batteryPercent: 80,
              lastSyncTime: '10m ago',
              firmwareVersion: '19.18',
              telemetryChannels: 'HR, GPS',
            ),
          ],
        ),
        garminSession: SyncSessionEnvelope(
          sessionJson: const {'accessToken': 'valid-garmin'},
          updatedAt: t2,
        ),
        stravaSession: SyncSessionEnvelope(
          sessionJson: const {'accessToken': 'old-strava'},
          updatedAt: t1,
        ),
        preferences: SyncPreferences(
          isDarkMode: false,
          useMetricUnits: true,
          updatedAt: t1,
        ),
      );

      final remote = SyncBundle(
        deviceId: 'ios-1',
        deviceName: 'iPhone',
        platform: 'iOS',
        generatedAt: t2,
        telemetrySnapshot: CachedTelemetrySnapshot(
          lastSyncedAt: t2,
          profile: const AthletePhysiologicalProfile(
            restingHr: 46,
            hrvMs: 72,
          ),
          connectedDevices: const [
            ConnectedDevice(
              id: 'dev-2',
              name: 'Edge 840',
              category: 'Bike Computer',
              protocol: 'ANT+',
              state: DeviceConnectionState.standby,
              batteryPercent: 65,
              lastSyncTime: '1h ago',
              firmwareVersion: '21.16',
              telemetryChannels: 'Power',
            ),
          ],
        ),
        // Null remote garminSession without newer signedOutAt must NOT wipe local valid session
        garminSession: SyncSessionEnvelope(
          sessionJson: null,
          updatedAt: t1,
        ),
        stravaSession: SyncSessionEnvelope(
          sessionJson: const {'accessToken': 'new-strava'},
          updatedAt: t2,
        ),
        preferences: SyncPreferences(
          isDarkMode: true,
          useMetricUnits: null,
          updatedAt: t2,
        ),
      );

      final result = SyncConsolidator.consolidate(local: local, remote: remote);
      final merged = result.mergedBundle;

      expect(merged.telemetrySnapshot.profile.restingHr, equals(46));
      expect(merged.telemetrySnapshot.profile.hrvMs, equals(72));
      expect(merged.telemetrySnapshot.profile.ftpWatts, equals(280));
      expect(merged.telemetrySnapshot.connectedDevices.length, equals(2));
      expect(merged.garminSession?.sessionJson?['accessToken'], equals('valid-garmin'));
      expect(merged.stravaSession?.sessionJson?['accessToken'], equals('new-strava'));
      expect(merged.preferences?.isDarkMode, isTrue);
      expect(merged.preferences?.useMetricUnits, isTrue);
    });
  });
}
