import '../models/activity.dart';
import '../models/device_status.dart';
import '../models/performance_metrics.dart';
import '../models/strava_enrichment.dart';
import '../models/sync_peer.dart';
import '../models/training_plan.dart';
import 'local_data_cache.dart';

/// Result of consolidating a local [SyncBundle] with a remote [SyncBundle].
class ConsolidationResult {
  final SyncBundle mergedBundle;
  final bool localChanged;
  final int activitiesAdded;
  final int plansUpdated;
  final int tokensUpdated;

  const ConsolidationResult({
    required this.mergedBundle,
    required this.localChanged,
    required this.activitiesAdded,
    required this.plansUpdated,
    required this.tokensUpdated,
  });
}

/// Pure deterministic merge engine for combining two [SyncBundle] snapshots
/// from paired devices.
class SyncConsolidator {
  const SyncConsolidator._();

  static final RegExp _numericIdPattern = RegExp(r'^\d+$');

  /// Deterministically merges [local] and [remote] bundles according to Pulse
  /// Training's source-of-truth and timestamp conflict resolution rules.
  static ConsolidationResult consolidate({
    required SyncBundle local,
    required SyncBundle remote,
  }) {
    final localSnap = local.telemetrySnapshot;
    final remoteSnap = remote.telemetrySnapshot;

    // 1. Merge Strava enrichments & Strava activities first so activity
    //    precedence checks can consult the combined enrichment map.
    final mergedEnrichments = _mergeEnrichments(
      localSnap.stravaEnrichments,
      remoteSnap.stravaEnrichments,
    );
    final mergedStravaActivities = _mergeStravaActivities(
      localSnap.stravaActivities,
      remoteSnap.stravaActivities,
    );

    // 2. Merge recorded activities.
    final activityMerge = _mergeActivities(
      localActivities: localSnap.activities,
      remoteActivities: remoteSnap.activities,
      localSyncedAt: localSnap.lastSyncedAt,
      remoteSyncedAt: remoteSnap.lastSyncedAt,
      localEnrichments: localSnap.stravaEnrichments,
      remoteEnrichments: remoteSnap.stravaEnrichments,
    );

    // 3. Merge connected devices & athlete physiology profile.
    final remoteIsNewer = _isStrictlyNewer(
      remoteSnap.lastSyncedAt,
      localSnap.lastSyncedAt,
    );

    final deviceMerge = _mergeDevices(
      localDevices: localSnap.connectedDevices,
      remoteDevices: remoteSnap.connectedDevices,
      remoteIsNewer: remoteIsNewer,
    );

    final profileMerge = _mergeProfiles(
      local: localSnap.profile,
      remote: remoteSnap.profile,
      remoteIsNewer: remoteIsNewer,
    );

    final mergedLastSyncedAt = _maxDateTime(
      localSnap.lastSyncedAt,
      remoteSnap.lastSyncedAt,
    );

    final mergedSnapshot = CachedTelemetrySnapshot(
      activities: activityMerge.activities,
      connectedDevices: deviceMerge.devices,
      profile: profileMerge.profile,
      stravaActivities: mergedStravaActivities.items,
      stravaEnrichments: mergedEnrichments,
      lastSyncedAt: mergedLastSyncedAt,
    );

    // 4. Merge training plans & deletion tombstones.
    final planMerge = _mergeTrainingPlans(
      localPlans: local.trainingPlans,
      localUpdatedAt: local.planUpdatedAt,
      localTombstones: local.deletedPlanTombstones,
      remotePlans: remote.trainingPlans,
      remoteUpdatedAt: remote.planUpdatedAt,
      remoteTombstones: remote.deletedPlanTombstones,
    );

    // 5. Merge Garmin & Strava OAuth sessions.
    final garminMerge = _mergeSessionEnvelope(
      local: local.garminSession,
      remote: remote.garminSession,
    );
    final stravaMerge = _mergeSessionEnvelope(
      local: local.stravaSession,
      remote: remote.stravaSession,
    );
    final tokensUpdated =
        (garminMerge.changedLocal ? 1 : 0) + (stravaMerge.changedLocal ? 1 : 0);

    // 6. Merge UI preferences.
    final prefsMerge = _mergePreferences(
      local: local.preferences,
      remote: remote.preferences,
    );

    // 7. Merge race goals (newer timestamp wins; non-empty wins over empty if no newer delete).
    final raceGoalsMerge = _mergeRaceGoals(
      localGoals: local.raceGoals,
      localUpdatedAt: local.raceGoalsUpdatedAt,
      remoteGoals: remote.raceGoals,
      remoteUpdatedAt: remote.raceGoalsUpdatedAt,
    );

    final localChanged = activityMerge.localChanged ||
        deviceMerge.localChanged ||
        profileMerge.localChanged ||
        mergedStravaActivities.localChanged ||
        mergedEnrichments.length != localSnap.stravaEnrichments.length ||
        planMerge.localChanged ||
        tokensUpdated > 0 ||
        prefsMerge.localChanged ||
        raceGoalsMerge.localChanged;

    final mergedBundle = SyncBundle(
      schemaVersion: SyncBundle.currentSchemaVersion,
      deviceId: local.deviceId,
      deviceName: local.deviceName,
      platform: local.platform,
      generatedAt: DateTime.now().toUtc(),
      telemetrySnapshot: mergedSnapshot,
      trainingPlans: planMerge.plans,
      planUpdatedAt: planMerge.planUpdatedAt,
      deletedPlanTombstones: planMerge.tombstones,
      garminSession: garminMerge.envelope,
      stravaSession: stravaMerge.envelope,
      preferences: prefsMerge.preferences,
      raceGoals: raceGoalsMerge.goals,
      raceGoalsUpdatedAt: raceGoalsMerge.updatedAt,
    );

    return ConsolidationResult(
      mergedBundle: mergedBundle,
      localChanged: localChanged,
      activitiesAdded: activityMerge.activitiesAdded,
      plansUpdated: planMerge.plansUpdated,
      tokensUpdated: tokensUpdated,
    );
  }

  static ({
    List<Map<String, dynamic>> goals,
    DateTime? updatedAt,
    bool localChanged,
  }) _mergeRaceGoals({
    required List<Map<String, dynamic>> localGoals,
    required DateTime? localUpdatedAt,
    required List<Map<String, dynamic>> remoteGoals,
    required DateTime? remoteUpdatedAt,
  }) {
    if (localGoals.isEmpty && remoteGoals.isEmpty) {
      return (
        goals: const [],
        updatedAt: _maxDateTime(localUpdatedAt, remoteUpdatedAt),
        localChanged: false,
      );
    }

    final remoteNewer = _isStrictlyNewer(remoteUpdatedAt, localUpdatedAt);
    final localNewer = _isStrictlyNewer(localUpdatedAt, remoteUpdatedAt);

    if (remoteNewer) {
      return (
        goals: List<Map<String, dynamic>>.from(remoteGoals),
        updatedAt: remoteUpdatedAt,
        localChanged: !_raceGoalsEqual(localGoals, remoteGoals),
      );
    }
    if (localNewer) {
      return (
        goals: List<Map<String, dynamic>>.from(localGoals),
        updatedAt: localUpdatedAt,
        localChanged: false,
      );
    }
    // Equal or missing timestamps: prefer non-empty remote if local is empty.
    if (localGoals.isEmpty && remoteGoals.isNotEmpty) {
      return (
        goals: List<Map<String, dynamic>>.from(remoteGoals),
        updatedAt: remoteUpdatedAt ?? localUpdatedAt ?? DateTime.now().toUtc(),
        localChanged: true,
      );
    }
    return (
      goals: List<Map<String, dynamic>>.from(localGoals),
      updatedAt: localUpdatedAt ?? remoteUpdatedAt,
      localChanged: false,
    );
  }

  static bool _raceGoalsEqual(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i]['id'] != b[i]['id'] ||
          a[i]['name'] != b[i]['name'] ||
          a[i]['tier'] != b[i]['tier'] ||
          a[i]['raceDate'] != b[i]['raceDate'] ||
          a[i]['focusDescription'] != b[i]['focusDescription']) {
        return false;
      }
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // Activities & Strava Enrichments
  // ---------------------------------------------------------------------------

  static Map<String, StravaActivityEnrichment> _mergeEnrichments(
    Map<String, StravaActivityEnrichment> local,
    Map<String, StravaActivityEnrichment> remote,
  ) {
    final merged = Map<String, StravaActivityEnrichment>.from(local);
    for (final entry in remote.entries) {
      final existing = merged[entry.key];
      if (existing == null ||
          _enrichmentScore(entry.value) > _enrichmentScore(existing)) {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  }

  static ({List<StravaActivityEnrichment> items, bool localChanged})
      _mergeStravaActivities(
    List<StravaActivityEnrichment> local,
    List<StravaActivityEnrichment> remote,
  ) {
    final byId = <String, StravaActivityEnrichment>{
      for (final item in local) item.stravaId: item,
    };
    var localChanged = false;
    for (final item in remote) {
      final existing = byId[item.stravaId];
      if (existing == null ||
          _enrichmentScore(item) > _enrichmentScore(existing)) {
        byId[item.stravaId] = item;
        localChanged = true;
      }
    }
    return (items: byId.values.toList(), localChanged: localChanged);
  }

  static int _enrichmentScore(StravaActivityEnrichment e) {
    var score = 0;
    score += e.segmentEfforts.length * 4;
    score += e.bestEfforts.length * 3;
    score += e.comments.length * 2;
    score += e.kudosCount;
    if (e.sufferScore != null) score += 2;
    if (e.gearName != null && e.gearName!.isNotEmpty) score += 1;
    return score;
  }

  static ({
    List<Activity> activities,
    bool localChanged,
    int activitiesAdded,
  }) _mergeActivities({
    required List<Activity> localActivities,
    required List<Activity> remoteActivities,
    required DateTime? localSyncedAt,
    required DateTime? remoteSyncedAt,
    required Map<String, StravaActivityEnrichment> localEnrichments,
    required Map<String, StravaActivityEnrichment> remoteEnrichments,
  }) {
    final byId = <String, Activity>{
      for (final a in localActivities) a.id: a,
    };
    var localChanged = false;
    var activitiesAdded = 0;

    for (final remoteAct in remoteActivities) {
      final localAct = byId[remoteAct.id];
      if (localAct == null) {
        byId[remoteAct.id] = remoteAct;
        localChanged = true;
        activitiesAdded++;
        continue;
      }

      final winner = _pickWinningActivity(
        localAct: localAct,
        remoteAct: remoteAct,
        localSyncedAt: localSyncedAt,
        remoteSyncedAt: remoteSyncedAt,
        localEnrichments: localEnrichments,
        remoteEnrichments: remoteEnrichments,
      );
      if (!identical(winner, localAct)) {
        byId[remoteAct.id] = winner;
        localChanged = true;
      }
    }

    final sorted = byId.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    return (
      activities: sorted,
      localChanged: localChanged,
      activitiesAdded: activitiesAdded,
    );
  }

  static Activity _pickWinningActivity({
    required Activity localAct,
    required Activity remoteAct,
    required DateTime? localSyncedAt,
    required DateTime? remoteSyncedAt,
    required Map<String, StravaActivityEnrichment> localEnrichments,
    required Map<String, StravaActivityEnrichment> remoteEnrichments,
  }) {
    final localAuthoritative =
        _isGarminOrStravaSourced(localAct, localEnrichments);
    final remoteAuthoritative =
        _isGarminOrStravaSourced(remoteAct, remoteEnrichments);

    // Garmin Connect / Strava-enriched ALWAYS wins over a Pulse-only entry.
    if (remoteAuthoritative && !localAuthoritative) {
      return remoteAct;
    }
    if (localAuthoritative && !remoteAuthoritative) {
      return localAct;
    }

    // Both are Garmin/Strava or both are Pulse-only:
    // Prefer richer telemetry; if tied, newer lastSyncedAt wins.
    final localRichness = _telemetryRichnessScore(localAct);
    final remoteRichness = _telemetryRichnessScore(remoteAct);
    if (remoteRichness > localRichness) {
      return remoteAct;
    }
    if (localRichness > remoteRichness) {
      return localAct;
    }

    if (_isStrictlyNewer(remoteSyncedAt, localSyncedAt)) {
      return remoteAct;
    }
    return localAct;
  }

  static bool _isGarminOrStravaSourced(
    Activity a,
    Map<String, StravaActivityEnrichment> enrichments,
  ) {
    if (enrichments.containsKey(a.id)) return true;
    final trimmedId = a.id.trim();
    if (_numericIdPattern.hasMatch(trimmedId) ||
        trimmedId.startsWith('garmin_')) {
      return true;
    }
    if (a.routePoints.isNotEmpty ||
        a.splits.isNotEmpty ||
        a.garminHrZones != null ||
        a.garminPowerZones != null) {
      return true;
    }
    final hw = a.deviceHardware.trim().toLowerCase();
    final isPulseOnly = trimmedId.toLowerCase().startsWith('pulse') ||
        hw.contains('pulse');
    return !isPulseOnly && hw.isNotEmpty;
  }

  static int _telemetryRichnessScore(Activity a) {
    var score = 0;
    if (a.routePoints.isNotEmpty) score += 100 + a.routePoints.length.clamp(0, 50);
    if (a.splits.isNotEmpty) score += 50 + a.splits.length.clamp(0, 30);
    if (a.garminHrZones != null && a.garminHrZones!.isNotEmpty) score += 20;
    if (a.garminPowerZones != null && a.garminPowerZones!.isNotEmpty) score += 20;
    if (a.runningDynamics != null) score += 15;
    if (a.ergSteps.isNotEmpty) score += 10;
    if (a.swimSets.isNotEmpty) score += 10;
    if (a.segments.isNotEmpty) score += 10;
    if (a.avgPowerW != null && a.avgPowerW! > 0) score += 5;
    if (a.avgHr > 0) score += 3;
    if (a.calories > 0) score += 2;
    if (a.distanceKm > 0) score += 2;
    if (a.description.trim().isNotEmpty) score += 1;
    return score;
  }

  // ---------------------------------------------------------------------------
  // Connected Devices & Physiology Profile
  // ---------------------------------------------------------------------------

  static ({List<ConnectedDevice> devices, bool localChanged}) _mergeDevices({
    required List<ConnectedDevice> localDevices,
    required List<ConnectedDevice> remoteDevices,
    required bool remoteIsNewer,
  }) {
    final byId = <String, ConnectedDevice>{
      for (final d in localDevices) d.id: d,
    };
    var localChanged = false;

    for (final remoteDevice in remoteDevices) {
      final existing = byId[remoteDevice.id];
      if (existing == null) {
        byId[remoteDevice.id] = remoteDevice;
        localChanged = true;
      } else if (remoteIsNewer) {
        byId[remoteDevice.id] = remoteDevice;
        localChanged = true;
      }
    }

    return (devices: byId.values.toList(), localChanged: localChanged);
  }

  static ({AthletePhysiologicalProfile profile, bool localChanged})
      _mergeProfiles({
    required AthletePhysiologicalProfile local,
    required AthletePhysiologicalProfile remote,
    required bool remoteIsNewer,
  }) {
    final primary = remoteIsNewer ? remote : local;
    final fallback = remoteIsNewer ? local : remote;

    final merged = AthletePhysiologicalProfile(
      acwrRatio: primary.acwrRatio ?? fallback.acwrRatio,
      acwrStatus: primary.acwrStatus ?? fallback.acwrStatus,
      ctlFitness: primary.ctlFitness ?? fallback.ctlFitness,
      atlFatigue: primary.atlFatigue ?? fallback.atlFatigue,
      tsbForm: primary.tsbForm ?? fallback.tsbForm,
      restingHr: primary.restingHr ?? fallback.restingHr,
      hrvMs: primary.hrvMs ?? fallback.hrvMs,
      ftpWatts: primary.ftpWatts ?? fallback.ftpWatts,
      weightKg: primary.weightKg ?? fallback.weightKg,
      vo2MaxEst: primary.vo2MaxEst ?? fallback.vo2MaxEst,
      enduranceScore: primary.enduranceScore ?? fallback.enduranceScore,
      hillScore: primary.hillScore ?? fallback.hillScore,
      dailySteps: primary.dailySteps ?? fallback.dailySteps,
      activeCalories: primary.activeCalories ?? fallback.activeCalories,
    );

    final localChanged = !_profilesEqual(local, merged);
    return (profile: merged, localChanged: localChanged);
  }

  static bool _profilesEqual(
    AthletePhysiologicalProfile a,
    AthletePhysiologicalProfile b,
  ) {
    return a.acwrRatio == b.acwrRatio &&
        a.acwrStatus == b.acwrStatus &&
        a.ctlFitness == b.ctlFitness &&
        a.atlFatigue == b.atlFatigue &&
        a.tsbForm == b.tsbForm &&
        a.restingHr == b.restingHr &&
        a.hrvMs == b.hrvMs &&
        a.ftpWatts == b.ftpWatts &&
        a.weightKg == b.weightKg &&
        a.vo2MaxEst == b.vo2MaxEst &&
        a.enduranceScore == b.enduranceScore &&
        a.hillScore == b.hillScore &&
        a.dailySteps == b.dailySteps &&
        a.activeCalories == b.activeCalories;
  }

  // ---------------------------------------------------------------------------
  // Training Plans & Scheduled Workouts
  // ---------------------------------------------------------------------------

  static ({
    List<TrainingPlan> plans,
    Map<String, DateTime> planUpdatedAt,
    Map<String, DateTime> tombstones,
    bool localChanged,
    int plansUpdated,
  }) _mergeTrainingPlans({
    required List<TrainingPlan> localPlans,
    required Map<String, DateTime> localUpdatedAt,
    required Map<String, DateTime> localTombstones,
    required List<TrainingPlan> remotePlans,
    required Map<String, DateTime> remoteUpdatedAt,
    required Map<String, DateTime> remoteTombstones,
  }) {
    final localById = {for (final p in localPlans) p.id: p};
    final remoteById = {for (final p in remotePlans) p.id: p};

    final allPlanIds = <String>{
      ...localById.keys,
      ...remoteById.keys,
      ...localTombstones.keys,
      ...remoteTombstones.keys,
    };

    final mergedPlans = <TrainingPlan>[];
    final mergedUpdatedAt = <String, DateTime>{};
    final mergedTombstones = <String, DateTime>{};
    var localChanged = false;
    var plansUpdated = 0;

    for (final id in allPlanIds) {
      final localPlan = localById[id];
      final remotePlan = remoteById[id];

      final localTs = localUpdatedAt[id] ?? localPlan?.updatedAt;
      final remoteTs = remoteUpdatedAt[id] ?? remotePlan?.updatedAt;
      final bestPlanTs = _maxDateTime(localTs, remoteTs);

      final localTombstone = localTombstones[id];
      final remoteTombstone = remoteTombstones[id];
      final bestTombstone = _maxDateTime(localTombstone, remoteTombstone);

      // If a deletion tombstone is strictly newer than the latest plan update
      // (or no plan exists), the plan stays deleted.
      if (bestTombstone != null &&
          (bestPlanTs == null ||
              bestTombstone.toUtc().isAfter(bestPlanTs.toUtc()))) {
        mergedTombstones[id] = bestTombstone;
        if (localPlan != null ||
            (localTombstone == null ||
                bestTombstone.toUtc().isAfter(localTombstone.toUtc()))) {
          localChanged = true;
          if (localPlan != null) plansUpdated++;
        }
        continue;
      }

      if (localPlan == null && remotePlan != null) {
        mergedPlans.add(remotePlan);
        mergedUpdatedAt[id] = remoteTs ?? remotePlan.updatedAt;
        localChanged = true;
        plansUpdated++;
        continue;
      }

      if (localPlan != null && remotePlan == null) {
        mergedPlans.add(localPlan);
        mergedUpdatedAt[id] = localTs ?? localPlan.updatedAt;
        continue;
      }

      if (localPlan != null && remotePlan != null) {
        final remoteWinsPlan = _isStrictlyNewer(remoteTs, localTs);
        final winningPlan = remoteWinsPlan ? remotePlan : localPlan;
        final losingPlan = remoteWinsPlan ? localPlan : remotePlan;
        final winningTs = (remoteWinsPlan ? remoteTs : localTs) ??
            winningPlan.updatedAt;

        final consolidatedPlan = _mergeWorkoutsIntoWinningPlan(
          winner: winningPlan,
          loser: losingPlan,
          winnerUpdatedAt: winningTs,
        );

        mergedPlans.add(consolidatedPlan);
        mergedUpdatedAt[id] = winningTs;

        if (remoteWinsPlan || !identical(consolidatedPlan, localPlan)) {
          localChanged = true;
          plansUpdated++;
        }
      }
    }

    mergedPlans.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return (
      plans: mergedPlans,
      planUpdatedAt: mergedUpdatedAt,
      tombstones: mergedTombstones,
      localChanged: localChanged,
      plansUpdated: plansUpdated,
    );
  }

  static TrainingPlan _mergeWorkoutsIntoWinningPlan({
    required TrainingPlan winner,
    required TrainingPlan loser,
    required DateTime winnerUpdatedAt,
  }) {
    final loserWorkoutsById = <String, PlannedWorkout>{
      for (final w in loser.allWorkouts) w.id: w,
    };

    var anyWorkoutChanged = false;
    final updatedWeeks = <TrainingWeek>[];

    for (final week in winner.weeks) {
      final updatedWorkouts = <PlannedWorkout>[];
      for (final workout in week.workouts) {
        final other = loserWorkoutsById[workout.id];
        if (other == null) {
          updatedWorkouts.add(workout);
          continue;
        }

        final winnerSyncTs = workout.garminSyncedAt;
        final loserSyncTs = other.garminSyncedAt;
        final loserHasNewerGarminSync = loserSyncTs != null &&
            (winnerSyncTs == null
                ? loserSyncTs.toUtc().isAfter(winnerUpdatedAt.toUtc())
                : loserSyncTs.toUtc().isAfter(winnerSyncTs.toUtc()));

        if (loserHasNewerGarminSync) {
          updatedWorkouts.add(
            workout.copyWith(
              status: other.status,
              matchedActivityId: other.matchedActivityId,
              adherencePercent: other.adherencePercent,
              garminWorkoutId: other.garminWorkoutId,
              garminScheduleId: other.garminScheduleId,
              garminSyncedAt: other.garminSyncedAt,
            ),
          );
          anyWorkoutChanged = true;
        } else {
          updatedWorkouts.add(workout);
        }
      }
      updatedWeeks.add(week.copyWith(workouts: updatedWorkouts));
    }

    if (!anyWorkoutChanged) return winner;
    return winner.copyWith(weeks: updatedWeeks);
  }

  // ---------------------------------------------------------------------------
  // OAuth Sessions & Preferences
  // ---------------------------------------------------------------------------

  static ({SyncSessionEnvelope? envelope, bool changedLocal})
      _mergeSessionEnvelope({
    required SyncSessionEnvelope? local,
    required SyncSessionEnvelope? remote,
  }) {
    if (local == null && remote == null) {
      return (envelope: null, changedLocal: false);
    }
    if (local == null) {
      return (envelope: remote, changedLocal: remote?.hasSession ?? false);
    }
    if (remote == null) {
      return (envelope: local, changedLocal: false);
    }

    final localEffective = _effectiveSessionTimestamp(local);
    final remoteEffective = _effectiveSessionTimestamp(remote);

    // Never overwrite a valid non-null session with null unless an explicit
    // sign-out tombstone is strictly newer than the valid session's updatedAt.
    if (local.hasSession && !remote.hasSession) {
      final remoteSignedOut = remote.signedOutAt;
      final localUpdated = local.updatedAt;
      if (remoteSignedOut != null &&
          (localUpdated == null ||
              remoteSignedOut.toUtc().isAfter(localUpdated.toUtc()))) {
        return (envelope: remote, changedLocal: true);
      }
      return (envelope: local, changedLocal: false);
    }

    if (!local.hasSession && remote.hasSession) {
      final localSignedOut = local.signedOutAt;
      final remoteUpdated = remote.updatedAt;
      if (localSignedOut != null &&
          (remoteUpdated == null ||
              localSignedOut.toUtc().isAfter(remoteUpdated.toUtc()))) {
        return (envelope: local, changedLocal: false);
      }
      return (envelope: remote, changedLocal: true);
    }

    if (_isStrictlyNewer(remoteEffective, localEffective)) {
      return (envelope: remote, changedLocal: true);
    }
    return (envelope: local, changedLocal: false);
  }

  static DateTime? _effectiveSessionTimestamp(SyncSessionEnvelope env) {
    if (env.hasSession) return env.updatedAt;
    return _maxDateTime(env.signedOutAt, env.updatedAt);
  }

  static ({SyncPreferences? preferences, bool localChanged}) _mergePreferences({
    required SyncPreferences? local,
    required SyncPreferences? remote,
  }) {
    if (local == null && remote == null) {
      return (preferences: null, localChanged: false);
    }
    if (local == null) {
      return (preferences: remote, localChanged: true);
    }
    if (remote == null) {
      return (preferences: local, localChanged: false);
    }

    final remoteIsNewer = _isStrictlyNewer(remote.updatedAt, local.updatedAt);
    final primary = remoteIsNewer ? remote : local;
    final fallback = remoteIsNewer ? local : remote;

    final merged = SyncPreferences(
      isDarkMode: primary.isDarkMode ?? fallback.isDarkMode,
      useMetricUnits: primary.useMetricUnits ?? fallback.useMetricUnits,
      updatedAt: _maxDateTime(local.updatedAt, remote.updatedAt),
    );

    final changed = local.isDarkMode != merged.isDarkMode ||
        local.useMetricUnits != merged.useMetricUnits;

    return (preferences: merged, localChanged: changed);
  }

  // ---------------------------------------------------------------------------
  // Timestamp helpers
  // ---------------------------------------------------------------------------

  static bool _isStrictlyNewer(DateTime? candidate, DateTime? baseline) {
    if (candidate == null) return false;
    if (baseline == null) return true;
    return candidate.toUtc().isAfter(baseline.toUtc());
  }

  static DateTime? _maxDateTime(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.toUtc().isAfter(b.toUtc()) ? a : b;
  }
}
