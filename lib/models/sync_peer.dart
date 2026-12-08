import 'package:flutter/material.dart';

import '../models/activity.dart';
import '../models/device_status.dart';
import '../models/performance_metrics.dart';
import '../models/strava_enrichment.dart';
import '../models/training_plan.dart';
import '../services/local_data_cache.dart';
import '../utils/physiological_metrics.dart';

/// Represents a peer device discovered on the local Wi-Fi network or paired
/// previously.
class SyncPeer {
  final String deviceId;
  final String deviceName;
  final String platform; // 'macOS' or 'iOS'
  final String host;
  final int port;
  final String appVersion;
  final bool isPaired;
  final bool isOnline;
  final DateTime? lastSyncedAt;
  final DateTime? lastSeenAt;

  const SyncPeer({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.host,
    required this.port,
    this.appVersion = '',
    this.isPaired = false,
    this.isOnline = false,
    this.lastSyncedAt,
    this.lastSeenAt,
  });

  SyncPeer copyWith({
    String? deviceId,
    String? deviceName,
    String? platform,
    String? host,
    int? port,
    String? appVersion,
    bool? isPaired,
    bool? isOnline,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    DateTime? lastSeenAt,
    bool clearLastSeenAt = false,
  }) {
    return SyncPeer(
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      platform: platform ?? this.platform,
      host: host ?? this.host,
      port: port ?? this.port,
      appVersion: appVersion ?? this.appVersion,
      isPaired: isPaired ?? this.isPaired,
      isOnline: isOnline ?? this.isOnline,
      lastSyncedAt:
          clearLastSyncedAt ? null : (lastSyncedAt ?? this.lastSyncedAt),
      lastSeenAt: clearLastSeenAt ? null : (lastSeenAt ?? this.lastSeenAt),
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'host': host,
        'port': port,
        'appVersion': appVersion,
        'isPaired': isPaired,
        'isOnline': isOnline,
        'lastSyncedAt': lastSyncedAt?.toUtc().toIso8601String(),
        'lastSeenAt': lastSeenAt?.toUtc().toIso8601String(),
      };

  factory SyncPeer.fromJson(Map<String, dynamic> json) {
    return SyncPeer(
      deviceId: (json['deviceId'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Pulse Device',
      platform: (json['platform'] as String?) ?? 'macOS',
      host: (json['host'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 0,
      appVersion: (json['appVersion'] as String?) ?? '',
      isPaired: (json['isPaired'] as bool?) ?? false,
      isOnline: (json['isOnline'] as bool?) ?? false,
      lastSyncedAt: _parseNullableDateTime(json['lastSyncedAt']),
      lastSeenAt: _parseNullableDateTime(json['lastSeenAt']),
    );
  }
}

/// Persisted pairing record containing the shared symmetric secret for a
/// trusted peer device.
class PairedPeerRecord {
  final String deviceId;
  final String deviceName;
  final String platform;
  final String sharedSecretBase64;
  final DateTime pairedAt;
  final DateTime? lastSyncedAt;

  const PairedPeerRecord({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.sharedSecretBase64,
    required this.pairedAt,
    this.lastSyncedAt,
  });

  PairedPeerRecord copyWith({
    String? deviceId,
    String? deviceName,
    String? platform,
    String? sharedSecretBase64,
    DateTime? pairedAt,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
  }) {
    return PairedPeerRecord(
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      platform: platform ?? this.platform,
      sharedSecretBase64: sharedSecretBase64 ?? this.sharedSecretBase64,
      pairedAt: pairedAt ?? this.pairedAt,
      lastSyncedAt:
          clearLastSyncedAt ? null : (lastSyncedAt ?? this.lastSyncedAt),
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'sharedSecretBase64': sharedSecretBase64,
        'pairedAt': pairedAt.toUtc().toIso8601String(),
        'lastSyncedAt': lastSyncedAt?.toUtc().toIso8601String(),
      };

  factory PairedPeerRecord.fromJson(Map<String, dynamic> json) {
    return PairedPeerRecord(
      deviceId: (json['deviceId'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Pulse Device',
      platform: (json['platform'] as String?) ?? 'macOS',
      sharedSecretBase64: (json['sharedSecretBase64'] as String?) ?? '',
      pairedAt: _parseNullableDateTime(json['pairedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lastSyncedAt: _parseNullableDateTime(json['lastSyncedAt']),
    );
  }
}

/// Transient state for an in-flight pairing handshake awaiting user
/// confirmation of the 6-digit verification code.
class PendingPairingRequest {
  final String peerId;
  final String peerName;
  final String peerPlatform;
  final String peerHost;
  final int peerPort;
  final String verificationCode;
  final String localNonce;
  final String remoteNonce;
  final bool isIncoming;
  final DateTime expiresAt;

  const PendingPairingRequest({
    required this.peerId,
    required this.peerName,
    required this.peerPlatform,
    required this.peerHost,
    required this.peerPort,
    required this.verificationCode,
    required this.localNonce,
    required this.remoteNonce,
    required this.isIncoming,
    required this.expiresAt,
  });

  bool get isExpired => DateTime.now().toUtc().isAfter(expiresAt.toUtc());

  Map<String, dynamic> toJson() => {
        'peerId': peerId,
        'peerName': peerName,
        'peerPlatform': peerPlatform,
        'peerHost': peerHost,
        'peerPort': peerPort,
        'verificationCode': verificationCode,
        'localNonce': localNonce,
        'remoteNonce': remoteNonce,
        'isIncoming': isIncoming,
        'expiresAt': expiresAt.toUtc().toIso8601String(),
      };

  factory PendingPairingRequest.fromJson(Map<String, dynamic> json) {
    return PendingPairingRequest(
      peerId: (json['peerId'] as String?) ?? '',
      peerName: (json['peerName'] as String?) ?? 'Pulse Device',
      peerPlatform: (json['peerPlatform'] as String?) ?? 'macOS',
      peerHost: (json['peerHost'] as String?) ?? '',
      peerPort: (json['peerPort'] as num?)?.toInt() ?? 0,
      verificationCode: (json['verificationCode'] as String?) ?? '',
      localNonce: (json['localNonce'] as String?) ?? '',
      remoteNonce: (json['remoteNonce'] as String?) ?? '',
      isIncoming: (json['isIncoming'] as bool?) ?? false,
      expiresAt: _parseNullableDateTime(json['expiresAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// OAuth session envelope carried in a [SyncBundle] with update and explicit
/// sign-out timestamps for deterministic conflict resolution.
class SyncSessionEnvelope {
  final Map<String, dynamic>? sessionJson;
  final DateTime? updatedAt;
  final DateTime? signedOutAt;

  const SyncSessionEnvelope({
    this.sessionJson,
    this.updatedAt,
    this.signedOutAt,
  });

  bool get hasSession => sessionJson != null && sessionJson!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'sessionJson': sessionJson,
        'updatedAt': updatedAt?.toUtc().toIso8601String(),
        'signedOutAt': signedOutAt?.toUtc().toIso8601String(),
      };

  factory SyncSessionEnvelope.fromJson(Map<String, dynamic> json) {
    final rawSession = json['sessionJson'];
    return SyncSessionEnvelope(
      sessionJson: rawSession is Map
          ? Map<String, dynamic>.from(rawSession)
          : null,
      updatedAt: _parseNullableDateTime(json['updatedAt']),
      signedOutAt: _parseNullableDateTime(json['signedOutAt']),
    );
  }
}

/// User interface preferences carried in a [SyncBundle].
class SyncPreferences {
  final bool? isDarkMode;
  final bool? useMetricUnits;
  final DateTime? updatedAt;

  const SyncPreferences({
    this.isDarkMode,
    this.useMetricUnits,
    this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        'isDarkMode': isDarkMode,
        'useMetricUnits': useMetricUnits,
        'updatedAt': updatedAt?.toUtc().toIso8601String(),
      };

  factory SyncPreferences.fromJson(Map<String, dynamic> json) {
    return SyncPreferences(
      isDarkMode: json['isDarkMode'] as bool?,
      useMetricUnits: json['useMetricUnits'] as bool?,
      updatedAt: _parseNullableDateTime(json['updatedAt']),
    );
  }
}

/// Versioned JSON payload exchanged between paired Pulse Training devices over
/// the local Wi-Fi network.
class SyncBundle {
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String deviceId;
  final String deviceName;
  final String platform;
  final DateTime generatedAt;
  final CachedTelemetrySnapshot telemetrySnapshot;
  final List<TrainingPlan> trainingPlans;
  final Map<String, DateTime> planUpdatedAt;
  final Map<String, DateTime> deletedPlanTombstones;
  final SyncSessionEnvelope? garminSession;
  final SyncSessionEnvelope? stravaSession;
  final SyncPreferences? preferences;
  final List<Map<String, dynamic>> raceGoals;
  final DateTime? raceGoalsUpdatedAt;

  SyncBundle({
    this.schemaVersion = currentSchemaVersion,
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.generatedAt,
    this.telemetrySnapshot = const CachedTelemetrySnapshot(),
    this.trainingPlans = const [],
    Map<String, DateTime>? planUpdatedAt,
    this.deletedPlanTombstones = const {},
    this.garminSession,
    this.stravaSession,
    this.preferences,
    this.raceGoals = const [],
    this.raceGoalsUpdatedAt,
  }) : planUpdatedAt = planUpdatedAt ??
            {
              for (final plan in trainingPlans) plan.id: plan.updatedAt,
            };

  SyncBundle copyWith({
    int? schemaVersion,
    String? deviceId,
    String? deviceName,
    String? platform,
    DateTime? generatedAt,
    CachedTelemetrySnapshot? telemetrySnapshot,
    List<TrainingPlan>? trainingPlans,
    Map<String, DateTime>? planUpdatedAt,
    Map<String, DateTime>? deletedPlanTombstones,
    SyncSessionEnvelope? garminSession,
    bool clearGarminSession = false,
    SyncSessionEnvelope? stravaSession,
    bool clearStravaSession = false,
    SyncPreferences? preferences,
    bool clearPreferences = false,
    List<Map<String, dynamic>>? raceGoals,
    DateTime? raceGoalsUpdatedAt,
  }) {
    return SyncBundle(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      platform: platform ?? this.platform,
      generatedAt: generatedAt ?? this.generatedAt,
      telemetrySnapshot: telemetrySnapshot ?? this.telemetrySnapshot,
      trainingPlans: trainingPlans ?? this.trainingPlans,
      planUpdatedAt: planUpdatedAt ?? this.planUpdatedAt,
      deletedPlanTombstones:
          deletedPlanTombstones ?? this.deletedPlanTombstones,
      garminSession:
          clearGarminSession ? null : (garminSession ?? this.garminSession),
      stravaSession:
          clearStravaSession ? null : (stravaSession ?? this.stravaSession),
      preferences: clearPreferences ? null : (preferences ?? this.preferences),
      raceGoals: raceGoals ?? this.raceGoals,
      raceGoalsUpdatedAt: raceGoalsUpdatedAt ?? this.raceGoalsUpdatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'generatedAt': generatedAt.toUtc().toIso8601String(),
        'telemetrySnapshot':
            TelemetrySnapshotCodec.encodeSnapshot(telemetrySnapshot),
        'trainingPlans': trainingPlans.map((p) => p.toJson()).toList(),
        'planUpdatedAt': planUpdatedAt.map(
          (key, value) => MapEntry(key, value.toUtc().toIso8601String()),
        ),
        'deletedPlanTombstones': deletedPlanTombstones.map(
          (key, value) => MapEntry(key, value.toUtc().toIso8601String()),
        ),
        'garminSession': garminSession?.toJson(),
        'stravaSession': stravaSession?.toJson(),
        'preferences': preferences?.toJson(),
        'raceGoals': raceGoals,
        'raceGoalsUpdatedAt': raceGoalsUpdatedAt?.toUtc().toIso8601String(),
      };

  factory SyncBundle.fromJson(Map<String, dynamic> json) {
    final rawSnapshot = json['telemetrySnapshot'];
    final telemetrySnapshot = rawSnapshot is Map
        ? TelemetrySnapshotCodec.decodeSnapshot(
            Map<String, dynamic>.from(rawSnapshot),
          )
        : const CachedTelemetrySnapshot();

    final rawPlans = json['trainingPlans'];
    final trainingPlans = <TrainingPlan>[];
    if (rawPlans is List) {
      for (final item in rawPlans) {
        if (item is Map) {
          trainingPlans.add(
            TrainingPlan.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final rawPlanUpdatedAt = json['planUpdatedAt'];
    final planUpdatedAt = <String, DateTime>{};
    if (rawPlanUpdatedAt is Map) {
      for (final entry in rawPlanUpdatedAt.entries) {
        final parsed = _parseNullableDateTime(entry.value);
        if (parsed != null) {
          planUpdatedAt[entry.key.toString()] = parsed;
        }
      }
    }
    for (final plan in trainingPlans) {
      planUpdatedAt.putIfAbsent(plan.id, () => plan.updatedAt);
    }

    final rawTombstones = json['deletedPlanTombstones'];
    final deletedPlanTombstones = <String, DateTime>{};
    if (rawTombstones is Map) {
      for (final entry in rawTombstones.entries) {
        final parsed = _parseNullableDateTime(entry.value);
        if (parsed != null) {
          deletedPlanTombstones[entry.key.toString()] = parsed;
        }
      }
    }

    final rawGarmin = json['garminSession'];
    final garminSession = rawGarmin is Map
        ? SyncSessionEnvelope.fromJson(Map<String, dynamic>.from(rawGarmin))
        : null;

    final rawStrava = json['stravaSession'];
    final stravaSession = rawStrava is Map
        ? SyncSessionEnvelope.fromJson(Map<String, dynamic>.from(rawStrava))
        : null;

    final rawPrefs = json['preferences'];
    final preferences = rawPrefs is Map
        ? SyncPreferences.fromJson(Map<String, dynamic>.from(rawPrefs))
        : null;

    final rawRaceGoals = json['raceGoals'];
    final raceGoals = <Map<String, dynamic>>[];
    if (rawRaceGoals is List) {
      for (final item in rawRaceGoals) {
        if (item is Map) {
          raceGoals.add(Map<String, dynamic>.from(item));
        }
      }
    }
    final raceGoalsUpdatedAt =
        _parseNullableDateTime(json['raceGoalsUpdatedAt']);

    return SyncBundle(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ??
          currentSchemaVersion,
      deviceId: (json['deviceId'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Pulse Device',
      platform: (json['platform'] as String?) ?? 'macOS',
      generatedAt: _parseNullableDateTime(json['generatedAt']) ??
          DateTime.now().toUtc(),
      telemetrySnapshot: telemetrySnapshot,
      trainingPlans: trainingPlans,
      planUpdatedAt: planUpdatedAt,
      deletedPlanTombstones: deletedPlanTombstones,
      garminSession: garminSession,
      stravaSession: stravaSession,
      preferences: preferences,
      raceGoals: raceGoals,
      raceGoalsUpdatedAt: raceGoalsUpdatedAt,
    );
  }
}

/// JSON codec for [CachedTelemetrySnapshot] matching [LocalDataCache]
/// serialization 100%.
class TelemetrySnapshotCodec {
  const TelemetrySnapshotCodec._();

  static Map<String, dynamic> encodeSnapshot(CachedTelemetrySnapshot s) {
    return {
      'schemaVersion': LocalDataCache.schemaVersion,
      'lastSyncedAt': s.lastSyncedAt?.toUtc().toIso8601String(),
      'activities': s.activities.map(encodeActivity).toList(),
      'connectedDevices': s.connectedDevices.map(encodeDevice).toList(),
      'profile': encodeProfile(s.profile),
      'stravaActivities': s.stravaActivities.map((e) => e.toJson()).toList(),
      'stravaEnrichments': s.stravaEnrichments.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
    };
  }

  static CachedTelemetrySnapshot decodeSnapshot(Map<String, dynamic> json) {
    final rawActivities = json['activities'];
    final activities = (rawActivities as List? ?? const [])
        .whereType<Map>()
        .map((item) => decodeActivity(Map<String, dynamic>.from(item)))
        .toList();

    final rawDevices = json['connectedDevices'];
    final connectedDevices = (rawDevices as List? ?? const [])
        .whereType<Map>()
        .map((item) => decodeDevice(Map<String, dynamic>.from(item)))
        .toList();

    final rawProfile = json['profile'];
    final profile = rawProfile is Map
        ? decodeProfile(Map<String, dynamic>.from(rawProfile))
        : const AthletePhysiologicalProfile();

    final rawStravaActivities = json['stravaActivities'];
    final stravaActivities = (rawStravaActivities as List? ?? const [])
        .whereType<Map>()
        .map(
          (item) => StravaActivityEnrichment.fromJson(
            Map<String, dynamic>.from(item),
          ),
        )
        .toList();

    final rawStravaEnrichments = json['stravaEnrichments'];
    final stravaEnrichments = <String, StravaActivityEnrichment>{};
    if (rawStravaEnrichments is Map) {
      for (final entry in rawStravaEnrichments.entries) {
        if (entry.value is Map) {
          stravaEnrichments[entry.key.toString()] =
              StravaActivityEnrichment.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }

    return CachedTelemetrySnapshot(
      activities: activities,
      connectedDevices: connectedDevices,
      profile: profile,
      stravaActivities: stravaActivities,
      stravaEnrichments: stravaEnrichments,
      lastSyncedAt: _parseNullableDateTime(json['lastSyncedAt']),
    );
  }

  static Map<String, dynamic> encodeActivity(Activity a) {
    return {
      'id': a.id,
      'title': a.title,
      'description': a.description,
      'discipline': a.discipline.name,
      'timestamp': a.timestamp.toUtc().toIso8601String(),
      'formattedDate': a.formattedDate,
      'location': a.location,
      'deviceHardware': a.deviceHardware,
      'sensorChain': a.sensorChain,
      'distanceKm': a.distanceKm,
      'durationSeconds': a.durationSeconds,
      'movingTime': a.movingTime,
      'elapsedTime': a.elapsedTime,
      'avgSpeedOrPace': a.avgSpeedOrPace,
      'maxSpeedOrPace': a.maxSpeedOrPace,
      'avgHr': a.avgHr,
      'maxHr': a.maxHr,
      'elevationGainM': a.elevationGainM,
      'elevationLossM': a.elevationLossM,
      'avgPowerW': a.avgPowerW,
      'normPowerW': a.normPowerW,
      'maxPowerW': a.maxPowerW,
      'variabilityIndex': a.variabilityIndex,
      'intensityFactor': a.intensityFactor,
      'tss': a.tss,
      'calories': a.calories,
      'avgCadence': a.avgCadence,
      'maxCadence': a.maxCadence,
      'startLatitude': a.startLatitude,
      'startLongitude': a.startLongitude,
      'routePoints': a.routePoints.map(_encodeGpsPoint).toList(),
      'runningDynamics': a.runningDynamics == null
          ? null
          : _encodeRunningDynamics(a.runningDynamics!),
      'splits': a.splits.map(_encodeSplit).toList(),
      'segments': a.segments.map(_encodeStarredSegment).toList(),
      'ergSteps': a.ergSteps.map(_encodeErgStep).toList(),
      'swimSets': a.swimSets.map(_encodeSwimIntervalSet).toList(),
      'ergAdherence': a.ergAdherence,
      'swolf': a.swolf,
      'gearName': a.gearName,
      'gearUsageKm': a.gearUsageKm,
      if (a.garminHrZones != null)
        'garminHrZones': a.garminHrZones!.map(_encodeZoneBucket).toList(),
      if (a.garminPowerZones != null)
        'garminPowerZones': a.garminPowerZones!.map(_encodeZoneBucket).toList(),
    };
  }

  static Activity decodeActivity(Map<String, dynamic> json) {
    final rawDynamics = json['runningDynamics'];
    final runningDynamics = rawDynamics is Map
        ? _decodeRunningDynamics(Map<String, dynamic>.from(rawDynamics))
        : null;

    final routePoints = (json['routePoints'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => _decodeGpsPoint(Map<String, dynamic>.from(m)))
        .toList();

    final splits = (json['splits'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => _decodeSplit(Map<String, dynamic>.from(m)))
        .toList();

    final segments = (json['segments'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => _decodeStarredSegment(Map<String, dynamic>.from(m)))
        .toList();

    final ergSteps = (json['ergSteps'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => _decodeErgStep(Map<String, dynamic>.from(m)))
        .toList();

    final swimSets = (json['swimSets'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => _decodeSwimIntervalSet(Map<String, dynamic>.from(m)))
        .toList();

    final rawHrZones = json['garminHrZones'];
    final garminHrZones = rawHrZones is List
        ? rawHrZones
            .whereType<Map>()
            .map((m) => _decodeZoneBucket(Map<String, dynamic>.from(m)))
            .toList()
        : null;

    final rawPowerZones = json['garminPowerZones'];
    final garminPowerZones = rawPowerZones is List
        ? rawPowerZones
            .whereType<Map>()
            .map((m) => _decodeZoneBucket(Map<String, dynamic>.from(m)))
            .toList()
        : null;

    return Activity(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      discipline: _decodeDiscipline(json['discipline']),
      timestamp:
          (_parseNullableDateTime(json['timestamp']) ?? DateTime.now().toUtc())
              .toLocal(),
      formattedDate: (json['formattedDate'] as String?) ?? '',
      location: (json['location'] as String?) ?? '',
      deviceHardware: (json['deviceHardware'] as String?) ?? '',
      sensorChain: (json['sensorChain'] as String?) ?? '',
      distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0.0,
      durationSeconds: (json['durationSeconds'] as num?)?.toDouble() ?? 0.0,
      movingTime: (json['movingTime'] as String?) ?? '',
      elapsedTime: (json['elapsedTime'] as String?) ?? '',
      avgSpeedOrPace: (json['avgSpeedOrPace'] as String?) ?? '',
      maxSpeedOrPace: (json['maxSpeedOrPace'] as String?) ?? '',
      avgHr: (json['avgHr'] as num?)?.toInt() ?? 0,
      maxHr: (json['maxHr'] as num?)?.toInt() ?? 0,
      elevationGainM: (json['elevationGainM'] as num?)?.toDouble() ?? 0.0,
      elevationLossM: (json['elevationLossM'] as num?)?.toDouble() ?? 0.0,
      avgPowerW: (json['avgPowerW'] as num?)?.toInt(),
      normPowerW: (json['normPowerW'] as num?)?.toInt(),
      maxPowerW: (json['maxPowerW'] as num?)?.toInt(),
      variabilityIndex: (json['variabilityIndex'] as num?)?.toDouble(),
      intensityFactor: (json['intensityFactor'] as num?)?.toDouble(),
      tss: (json['tss'] as num?)?.toDouble(),
      calories: (json['calories'] as num?)?.toInt() ?? 0,
      avgCadence: (json['avgCadence'] as num?)?.toInt(),
      maxCadence: (json['maxCadence'] as num?)?.toInt(),
      startLatitude: (json['startLatitude'] as num?)?.toDouble(),
      startLongitude: (json['startLongitude'] as num?)?.toDouble(),
      routePoints: routePoints,
      runningDynamics: runningDynamics,
      splits: splits,
      segments: segments,
      ergSteps: ergSteps,
      swimSets: swimSets,
      ergAdherence: (json['ergAdherence'] as num?)?.toDouble(),
      swolf: (json['swolf'] as num?)?.toInt(),
      gearName: json['gearName'] as String?,
      gearUsageKm: (json['gearUsageKm'] as num?)?.toDouble(),
      garminHrZones: garminHrZones,
      garminPowerZones: garminPowerZones,
    );
  }

  static Map<String, dynamic> encodeDevice(ConnectedDevice d) {
    return {
      'id': d.id,
      'name': d.name,
      'category': d.category,
      'protocol': d.protocol,
      'state': d.state.name,
      'batteryPercent': d.batteryPercent,
      'lastSyncTime': d.lastSyncTime,
      'firmwareVersion': d.firmwareVersion,
      'telemetryChannels': d.telemetryChannels,
    };
  }

  static ConnectedDevice decodeDevice(Map<String, dynamic> json) {
    return ConnectedDevice(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] as String?) ?? '',
      category: (json['category'] as String?) ?? '',
      protocol: (json['protocol'] as String?) ?? '',
      state: _decodeDeviceState(json['state']),
      batteryPercent: (json['batteryPercent'] as num?)?.toInt() ?? 0,
      lastSyncTime: (json['lastSyncTime'] as String?) ?? '',
      firmwareVersion: (json['firmwareVersion'] as String?) ?? '',
      telemetryChannels: (json['telemetryChannels'] as String?) ?? '',
    );
  }

  static Map<String, dynamic> encodeProfile(AthletePhysiologicalProfile p) {
    return {
      'acwrRatio': p.acwrRatio,
      'acwrStatus': p.acwrStatus,
      'ctlFitness': p.ctlFitness,
      'atlFatigue': p.atlFatigue,
      'tsbForm': p.tsbForm,
      'restingHr': p.restingHr,
      'hrvMs': p.hrvMs,
      'ftpWatts': p.ftpWatts,
      'weightKg': p.weightKg,
      'vo2MaxEst': p.vo2MaxEst,
      'enduranceScore': p.enduranceScore,
      'hillScore': p.hillScore,
      'dailySteps': p.dailySteps,
      'activeCalories': p.activeCalories,
    };
  }

  static AthletePhysiologicalProfile decodeProfile(Map<String, dynamic> json) {
    return AthletePhysiologicalProfile(
      acwrRatio: (json['acwrRatio'] as num?)?.toDouble(),
      acwrStatus: json['acwrStatus'] as String?,
      ctlFitness: (json['ctlFitness'] as num?)?.toDouble(),
      atlFatigue: (json['atlFatigue'] as num?)?.toDouble(),
      tsbForm: (json['tsbForm'] as num?)?.toDouble(),
      restingHr: (json['restingHr'] as num?)?.toInt(),
      hrvMs: (json['hrvMs'] as num?)?.toInt(),
      ftpWatts: (json['ftpWatts'] as num?)?.toInt(),
      weightKg: (json['weightKg'] as num?)?.toDouble(),
      vo2MaxEst: (json['vo2MaxEst'] as num?)?.toDouble(),
      enduranceScore: (json['enduranceScore'] as num?)?.toInt(),
      hillScore: (json['hillScore'] as num?)?.toInt(),
      dailySteps: (json['dailySteps'] as num?)?.toInt(),
      activeCalories: (json['activeCalories'] as num?)?.toInt(),
    );
  }

  static Map<String, dynamic> _encodeZoneBucket(ZoneBucket z) {
    return {
      'zone': z.zone,
      'label': z.label,
      'rangeText': z.rangeText,
      'seconds': z.seconds,
      'percentage': z.percentage,
      'color': z.color.value,
    };
  }

  static ZoneBucket _decodeZoneBucket(Map<String, dynamic> json) {
    return ZoneBucket(
      zone: (json['zone'] as num?)?.toInt() ?? 1,
      label: (json['label'] as String?) ?? '',
      rangeText: (json['rangeText'] as String?) ?? '',
      seconds: (json['seconds'] as num?)?.toDouble() ?? 0.0,
      percentage: (json['percentage'] as num?)?.toDouble() ?? 0.0,
      color: Color((json['color'] as num?)?.toInt() ?? 0xFF94A3B8),
    );
  }

  static Map<String, dynamic> _encodeGpsPoint(GpsPoint p) {
    return <String, dynamic>{
      'lat': p.lat,
      'lon': p.lon,
      if (p.speedMps != null) 'speedMps': p.speedMps,
      if (p.timeSec != null) 'timeSec': p.timeSec,
      if (p.distanceM != null) 'distanceM': p.distanceM,
      if (p.elevationM != null) 'elevationM': p.elevationM,
      if (p.heartRate != null) 'heartRate': p.heartRate,
      if (p.cadence != null) 'cadence': p.cadence,
      if (p.powerW != null) 'powerW': p.powerW,
      if (p.verticalOscillationCm != null)
        'verticalOscillationCm': p.verticalOscillationCm,
      if (p.groundContactTimeMs != null)
        'groundContactTimeMs': p.groundContactTimeMs,
    };
  }

  static GpsPoint _decodeGpsPoint(Map<String, dynamic> json) {
    return GpsPoint(
      (json['lat'] as num).toDouble(),
      (json['lon'] as num).toDouble(),
      speedMps: (json['speedMps'] as num?)?.toDouble(),
      timeSec: (json['timeSec'] as num?)?.toDouble(),
      distanceM: (json['distanceM'] as num?)?.toDouble(),
      elevationM: (json['elevationM'] as num?)?.toDouble(),
      heartRate: (json['heartRate'] as num?)?.toInt(),
      cadence: (json['cadence'] as num?)?.toInt(),
      powerW: (json['powerW'] as num?)?.toInt(),
      verticalOscillationCm:
          (json['verticalOscillationCm'] as num?)?.toDouble(),
      groundContactTimeMs: (json['groundContactTimeMs'] as num?)?.toInt(),
    );
  }

  static Map<String, dynamic> _encodeSplit(ActivitySplit s) {
    return {
      'splitNumber': s.splitNumber,
      'label': s.label,
      'time': s.time,
      'distanceKm': s.distanceKm,
      'paceOrSpeed': s.paceOrSpeed,
      'avgHr': s.avgHr,
      'avgPower': s.avgPower,
      'elevationDeltaM': s.elevationDeltaM,
      'cadence': s.cadence,
      'gap': s.gap,
      'isFastest': s.isFastest,
    };
  }

  static ActivitySplit _decodeSplit(Map<String, dynamic> json) {
    return ActivitySplit(
      splitNumber: (json['splitNumber'] as num?)?.toInt() ?? 0,
      label: (json['label'] as String?) ?? '',
      time: (json['time'] as String?) ?? '',
      distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0.0,
      paceOrSpeed: (json['paceOrSpeed'] as String?) ?? '',
      avgHr: (json['avgHr'] as num?)?.toInt() ?? 0,
      avgPower: (json['avgPower'] as num?)?.toInt(),
      elevationDeltaM: (json['elevationDeltaM'] as num?)?.toDouble(),
      cadence: (json['cadence'] as num?)?.toInt(),
      gap: json['gap'] as String?,
      isFastest: (json['isFastest'] as bool?) ?? false,
    );
  }

  static Map<String, dynamic> _encodeRunningDynamics(RunningDynamics d) {
    return {
      'groundContactTimeMs': d.groundContactTimeMs,
      'leftBalancePercent': d.leftBalancePercent,
      'rightBalancePercent': d.rightBalancePercent,
      'verticalOscillationCm': d.verticalOscillationCm,
      'strideLengthM': d.strideLengthM,
      'runningPowerWatts': d.runningPowerWatts,
      'verticalRatioPercent': d.verticalRatioPercent,
    };
  }

  static RunningDynamics _decodeRunningDynamics(Map<String, dynamic> json) {
    return RunningDynamics(
      groundContactTimeMs: (json['groundContactTimeMs'] as num?)?.toInt() ?? 0,
      leftBalancePercent:
          (json['leftBalancePercent'] as num?)?.toDouble() ?? 0.0,
      rightBalancePercent:
          (json['rightBalancePercent'] as num?)?.toDouble() ?? 0.0,
      verticalOscillationCm:
          (json['verticalOscillationCm'] as num?)?.toDouble() ?? 0.0,
      strideLengthM: (json['strideLengthM'] as num?)?.toDouble() ?? 0.0,
      runningPowerWatts: (json['runningPowerWatts'] as num?)?.toInt() ?? 0,
      verticalRatioPercent:
          (json['verticalRatioPercent'] as num?)?.toDouble() ?? 0.0,
    );
  }

  static Map<String, dynamic> _encodeStarredSegment(StarredSegment s) {
    return {
      'name': s.name,
      'distanceKm': s.distanceKm,
      'avgGradePercent': s.avgGradePercent,
      'time': s.time,
      'prDelta': s.prDelta,
      'avgWatts': s.avgWatts,
      'vam': s.vam,
      'isPr': s.isPr,
    };
  }

  static StarredSegment _decodeStarredSegment(Map<String, dynamic> json) {
    return StarredSegment(
      name: (json['name'] as String?) ?? '',
      distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0.0,
      avgGradePercent: (json['avgGradePercent'] as num?)?.toDouble() ?? 0.0,
      time: (json['time'] as String?) ?? '',
      prDelta: (json['prDelta'] as String?) ?? '',
      avgWatts: (json['avgWatts'] as num?)?.toInt() ?? 0,
      vam: (json['vam'] as num?)?.toInt() ?? 0,
      isPr: (json['isPr'] as bool?) ?? false,
    );
  }

  static Map<String, dynamic> _encodeErgStep(ErgStep e) {
    return {
      'step': e.step,
      'name': e.name,
      'duration': e.duration,
      'targetWatts': e.targetWatts,
      'actualWatts': e.actualWatts,
      'deltaWatts': e.deltaWatts,
      'avgCadence': e.avgCadence,
      'avgHr': e.avgHr,
      'adherencePercent': e.adherencePercent,
    };
  }

  static ErgStep _decodeErgStep(Map<String, dynamic> json) {
    return ErgStep(
      step: (json['step'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      duration: (json['duration'] as String?) ?? '',
      targetWatts: (json['targetWatts'] as num?)?.toInt() ?? 0,
      actualWatts: (json['actualWatts'] as num?)?.toInt() ?? 0,
      deltaWatts: (json['deltaWatts'] as num?)?.toInt() ?? 0,
      avgCadence: (json['avgCadence'] as num?)?.toInt() ?? 0,
      avgHr: (json['avgHr'] as num?)?.toInt() ?? 0,
      adherencePercent: (json['adherencePercent'] as num?)?.toDouble() ?? 0.0,
    );
  }

  static Map<String, dynamic> _encodeSwimIntervalSet(SwimIntervalSet s) {
    return {
      'phase': s.phase,
      'distanceM': s.distanceM,
      'repsDescription': s.repsDescription,
      'avgPacePer100m': s.avgPacePer100m,
      'swolf': s.swolf,
      'cadenceSpm': s.cadenceSpm,
      'restInterval': s.restInterval,
    };
  }

  static SwimIntervalSet _decodeSwimIntervalSet(Map<String, dynamic> json) {
    return SwimIntervalSet(
      phase: (json['phase'] as String?) ?? '',
      distanceM: (json['distanceM'] as num?)?.toInt() ?? 0,
      repsDescription: (json['repsDescription'] as String?) ?? '',
      avgPacePer100m: (json['avgPacePer100m'] as String?) ?? '',
      swolf: (json['swolf'] as num?)?.toInt() ?? 0,
      cadenceSpm: (json['cadenceSpm'] as num?)?.toInt() ?? 0,
      restInterval: (json['restInterval'] as String?) ?? '',
    );
  }

  static SportDiscipline _decodeDiscipline(Object? value) {
    final name = value as String?;
    if (name == null) return SportDiscipline.run;
    for (final d in SportDiscipline.values) {
      if (d.name == name) return d;
    }
    return SportDiscipline.run;
  }

  static DeviceConnectionState _decodeDeviceState(Object? value) {
    final name = value as String?;
    if (name == null) return DeviceConnectionState.offline;
    for (final s in DeviceConnectionState.values) {
      if (s.name == name) return s;
    }
    return DeviceConnectionState.offline;
  }
}

DateTime? _parseNullableDateTime(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  if (v is String && v.trim().isNotEmpty) {
    return DateTime.tryParse(v.trim());
  }
  return null;
}
