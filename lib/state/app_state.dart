import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/activity.dart';
import '../models/gear_item.dart';
import '../models/strava_enrichment.dart';
import '../models/training_block.dart';
import '../models/training_plan.dart';
import '../models/performance_metrics.dart';
import '../models/device_status.dart';
import '../models/sync_peer.dart';
import '../services/chatgpt_auth_store.dart';
import '../services/chatgpt_service.dart';
import '../services/garmin_auth_store.dart';
import '../services/garmin_service.dart';
import '../services/garmin_web_auth.dart';
import '../services/garmin_workout_serializer.dart';
import '../services/gear_tracker_service.dart';
import '../services/lan_sync_service.dart';
import '../services/local_data_cache.dart';
import '../services/paired_peer_store.dart';
import '../services/strava_auth_store.dart';
import '../services/strava_service.dart';
import '../services/sync_consolidator.dart';
import '../services/training_plan_store.dart';
import '../services/update_service.dart';
import '../services/url_opener.dart';
import '../theme/app_colors.dart';
import '../utils/athlete_context_builder.dart';
import '../utils/unit_formatter.dart';
import '../utils/workout_compliance_matcher.dart';

class _PendingChatGptAuth {
  final String clientId;
  final String codeVerifier;
  final String state;
  final String redirectUri;

  const _PendingChatGptAuth({
    required this.clientId,
    required this.codeVerifier,
    required this.state,
    required this.redirectUri,
  });
}

class AppState extends ChangeNotifier {
  final GarminService _garminService;
  final GarminAuthStore _authStore;
  final GarminWebAuth _webAuth;
  final StravaService _stravaService;
  final StravaAuthStore _stravaStore;
  final LocalDataCache _dataCache;
  final ChatGptService _chatGptService;
  final ChatGptAuthStore _chatGptAuthStore;
  final TrainingPlanStore _trainingPlanStore;
  final UpdateService _updateService;
  final PairedPeerStore _pairedPeerStore;
  LanSyncService? _lanSyncService;
  final bool _enableLanSync;
  bool _isDisposed = false;

  DateTime? _preferencesUpdatedAt;
  DateTime? _raceGoalsUpdatedAt;
  DateTime? _garminSessionUpdatedAt;
  DateTime? _garminSignedOutAt;
  DateTime? _stravaSessionUpdatedAt;
  DateTime? _stravaSignedOutAt;
  final Map<String, DateTime> _planUpdatedAt = {};
  final Map<String, DateTime> _deletedPlanTombstones = {};

  int _currentNavIndex = 0;
  String _searchQuery = '';
  String? _selectedActivityId;
  String _selectedTimeWindow = '6W';
  String _mapLayerFilter = 'all';
  bool _isDarkMode = false;
  UnitSystem _unitSystem = UnitSystem.metric;

  // Garmin authentication & sync state
  GarminSession? _session;
  GarminUserProfile? _userProfile;
  GarminMfaChallenge? _pendingMfa;
  bool _isAuthenticating = false;
  bool _isSyncing = false;
  String? _authError;
  String? _syncError;
  DateTime? _lastSyncedAt;

  // Strava authentication & enrichment state
  StravaSession? _stravaSession;
  bool _isSyncingStrava = false;
  String? _stravaError;
  List<StravaActivityEnrichment> _stravaActivities = [];
  Map<String, StravaActivityEnrichment> _stravaEnrichments = {};
  final Set<String> _loadedStravaDetailIds = {};
  bool _isLoadingStravaDetail = false;

  // ChatGPT OAuth & Training Plan state
  ChatGptSession? _chatGptSession;
  bool _isAuthenticatingChatGpt = false;
  String? _chatGptError;
  int _chatGptAuthGeneration = 0;
  _PendingChatGptAuth? _pendingChatGptAuth;
  String? _activeLoopbackRedirectUri;

  List<TrainingPlan> _trainingPlans = [];
  String? _selectedPlanId;
  List<CoachMessage> _coachMessages = [];
  bool _isGeneratingPlan = false;
  bool _isSendingCoachMessage = false;
  bool _isSyncingGarminWorkouts = false;
  String? _planError;
  String? _garminSyncStatus;
  PlannedWorkout? _selectedPlannedWorkout;

  // GitHub Auto-Update state
  AppUpdateInfo? _availableUpdate;
  bool _isCheckingForUpdates = false;
  bool _isInstallingUpdate = false;
  double _updateDownloadProgress = 0.0;
  String? _updateStatusMessage;
  String? _updateError;
  bool _hasCheckedUpdates = false;
  final bool _autoCheckUpdates;

  // Real synced Garmin data (empty until user signs in and syncs)
  List<Activity> activities = [];
  List<ConnectedDevice> connectedDevices = [];
  List<PmcDataPoint> pmcSeries = [];
  AthletePhysiologicalProfile profile = const AthletePhysiologicalProfile();
  List<RaceTarget> raceTargets = [];
  List<ScheduledWorkout> scheduledWorkouts = [];
  final Set<String> _loadedSplitIds = {};
  final Set<String> _loadedPolylineIds = {};
  bool _isLoadingSplits = false;
  bool _isLoadingPolylines = false;
  bool _isBackfilling = false;
  bool _backfillComplete = false;
  int _backfillGeneration = 0;

  AppState({
    GarminService? garminService,
    GarminAuthStore? authStore,
    GarminWebAuth? webAuth,
    StravaService? stravaService,
    StravaAuthStore? stravaStore,
    LocalDataCache? dataCache,
    ChatGptService? chatGptService,
    ChatGptAuthStore? chatGptAuthStore,
    TrainingPlanStore? trainingPlanStore,
    UpdateService? updateService,
    PairedPeerStore? pairedPeerStore,
    LanSyncService? lanSyncService,
    bool? enableLanSync,
    bool autoRestoreSession = true,
  })  : _garminService = garminService ?? GarminService(),
        _authStore = authStore ?? const GarminAuthStore(),
        _webAuth = webAuth ?? const GarminWebAuth(),
        _stravaService = stravaService ?? StravaService(),
        _stravaStore = stravaStore ?? const StravaAuthStore(),
        _dataCache = dataCache ?? const LocalDataCache(),
        _chatGptService = chatGptService ?? ChatGptService(),
        _chatGptAuthStore = chatGptAuthStore ?? const ChatGptAuthStore(),
        _trainingPlanStore = trainingPlanStore ?? const TrainingPlanStore(),
        _updateService = updateService ?? UpdateService(),
        _pairedPeerStore = pairedPeerStore ?? const PairedPeerStore(),
        _enableLanSync = enableLanSync ?? autoRestoreSession,
        _autoCheckUpdates = autoRestoreSession {
    AppColors.isDark = _isDarkMode;
    if (lanSyncService != null || _enableLanSync) {
      final service = lanSyncService ??
          LanSyncService(
            peerStore: _pairedPeerStore,
            appVersion: UpdateService.resolveCurrentVersion(),
          );
      service.buildLocalBundle = _buildLocalSyncBundle;
      service.onMergeRemoteBundle = _handleRemoteSyncBundle;
      service.addListener(_onLanSyncChanged);
      _lanSyncService = service;
    }
    if (autoRestoreSession) {
      restoreSession();
    } else if (_enableLanSync) {
      unawaited(_startLanSync());
    }
  }

  // Getters
  int get currentNavIndex => _currentNavIndex;
  String get searchQuery => _searchQuery;
  String? get selectedActivityId => _selectedActivityId;
  String get selectedTimeWindow => _selectedTimeWindow;
  String get mapLayerFilter => _mapLayerFilter;
  bool get isDarkMode => _isDarkMode;
  UnitSystem get unitSystem => _unitSystem;
  bool get isImperial => _unitSystem == UnitSystem.imperial;

  // ChatGPT & Training Plan getters
  ChatGptSession? get chatGptSession => _chatGptSession;
  bool get isChatGptConnected => _chatGptSession != null;
  bool get isAuthenticatingChatGpt => _isAuthenticatingChatGpt;
  String? get chatGptError => _chatGptError;
  List<TrainingPlan> get activeTrainingPlans => List.unmodifiable(_trainingPlans);

  TrainingPlan? get activeTrainingPlan {
    if (_trainingPlans.isEmpty) return null;
    if (_selectedPlanId != null) {
      for (final plan in _trainingPlans) {
        if (plan.id == _selectedPlanId) return plan;
      }
    }
    return _trainingPlans.first;
  }

  List<PlannedWorkout> get allScheduledWorkouts {
    final all = <PlannedWorkout>[
      for (final plan in _trainingPlans) ...plan.allWorkouts,
    ];
    all.sort((a, b) => a.date.compareTo(b.date));
    return List.unmodifiable(all);
  }
  List<CoachMessage> get coachMessages => List.unmodifiable(_coachMessages);
  bool get isGeneratingPlan => _isGeneratingPlan;
  bool get isSendingCoachMessage => _isSendingCoachMessage;
  bool get isSyncingGarminWorkouts => _isSyncingGarminWorkouts;
  String? get planError => _planError;
  String? get garminSyncStatus => _garminSyncStatus;
  PlannedWorkout? get selectedPlannedWorkout => _selectedPlannedWorkout;

  // Auto-update getters
  String get appVersion => UpdateService.resolveCurrentVersion();

  // LAN Sync getters
  String get localDeviceName {
    final name = _lanSyncService?.deviceName.trim() ?? '';
    if (name.isNotEmpty) return name;
    return Platform.isIOS ? 'iPhone' : 'Mac';
  }

  bool get isLanSyncRunning => _lanSyncService?.isRunning ?? false;
  bool get isLanSyncing => _lanSyncService?.isSyncing ?? false;
  DateTime? get lastLanSyncAt => _lanSyncService?.lastSyncAt;
  String? get lanSyncError => _lanSyncService?.lastError;
  List<SyncPeer> get discoveredPeers => _lanSyncService?.peers ?? const [];
  List<SyncPeer> get pairedPeers => _lanSyncService?.pairedPeers ?? const [];
  List<SyncPeer> get nearbyUnpairedPeers =>
      List.unmodifiable(discoveredPeers.where((p) => p.isOnline && !p.isPaired));
  List<SyncPeer> get connectedOnlinePeers =>
      List.unmodifiable(pairedPeers.where((p) => p.isOnline));
  PendingPairingRequest? get pendingPairingRequest =>
      _lanSyncService?.pendingPairingRequest;
  AppUpdateInfo? get availableUpdate => _availableUpdate;
  bool get isCheckingForUpdates => _isCheckingForUpdates;
  bool get isInstallingUpdate => _isInstallingUpdate;
  double get updateDownloadProgress => _updateDownloadProgress;
  String? get updateStatusMessage => _updateStatusMessage;
  String? get updateError => _updateError;
  bool get hasCheckedUpdates => _hasCheckedUpdates;

  // Strava getters
  bool get isStravaConnected => _stravaSession != null;
  bool get isSyncingStrava => _isSyncingStrava;
  bool get isLoadingStravaDetail => _isLoadingStravaDetail;
  String? get stravaError => _stravaError;
  StravaSession? get stravaSession => _stravaSession;
  int get stravaMatchedCount => _stravaEnrichments.length;

  List<GearItem> get gearInventory =>
      GearTrackerService.computeGearInventory(activities, _stravaEnrichments);

  StravaActivityEnrichment? stravaEnrichmentFor(String garminActivityId) =>
      _stravaEnrichments[garminActivityId];

  String displayTitleFor(Activity activity) {
    final strava = _stravaEnrichments[activity.id];
    if (strava != null && strava.title.trim().isNotEmpty) {
      return strava.title.trim();
    }
    return activity.title;
  }

  String formatActivityDistance(Activity activity, {int decimals = 1}) {
    if (activity.distanceKm <= 0) return '—';
    return UnitFormatter.formatDistance(
      activity.distanceKm,
      _unitSystem,
      discipline: activity.discipline,
      decimals: decimals,
    );
  }

  String formatActivityElevation(double meters) {
    return UnitFormatter.formatElevation(meters, _unitSystem);
  }

  String formatActivityPaceOrSpeed(Activity activity) {
    if (activity.distanceKm > 0 && activity.durationSeconds > 0) {
      return UnitFormatter.formatPaceFromDistanceAndDuration(
        activity.discipline,
        activity.distanceKm,
        activity.durationSeconds,
        _unitSystem,
      );
    }
    return activity.avgSpeedOrPace;
  }

  /// Collects all Strava segment PRs (rank 1-3 or KOM) across joined activities.
  List<({String activityId, String activityTitle, StravaSegmentEffort effort})>
      get stravaSegmentPrs {
    final prs = <({String activityId, String activityTitle, StravaSegmentEffort effort})>[];
    for (final entry in _stravaEnrichments.entries) {
      for (final seg in entry.value.segmentEfforts) {
        if (seg.isKom || (seg.prRank != null && seg.prRank! <= 3)) {
          prs.add((
            activityId: entry.key,
            activityTitle: entry.value.title,
            effort: seg,
          ));
        }
      }
    }
    prs.sort((a, b) {
      final aRank = a.effort.isKom ? 0 : (a.effort.prRank ?? 99);
      final bRank = b.effort.isKom ? 0 : (b.effort.prRank ?? 99);
      return aRank.compareTo(bRank);
    });
    return prs;
  }

  bool get isSignedIn => _session != null;
  bool get isAuthenticating => _isAuthenticating;
  bool get isSyncing => _isSyncing;
  bool get isLoadingSplits => _isLoadingSplits;
  bool get isLoadingPolylines => _isLoadingPolylines;
  bool get isBackfilling => _isBackfilling;
  bool get backfillComplete => _backfillComplete;

  /// Computes up to 14 daily ACWR values from the real PMC series for sparklines.
  List<double> get acwrTrend14d {
    if (pmcSeries.isEmpty) return const [];
    final tail = pmcSeries.length > 14 ? pmcSeries.sublist(pmcSeries.length - 14) : pmcSeries;
    return tail.map((pt) => pt.ctl > 0.5 ? (pt.atl / pt.ctl).clamp(0.4, 2.2) : 0.0).toList();
  }
  String? get authError => _authError;
  String? get syncError => _syncError;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  GarminUserProfile? get userProfile => _userProfile;
  GarminMfaChallenge? get pendingMfa => _pendingMfa;

  String get lastSyncedLabel {
    if (_isSyncing) return 'Syncing...';
    if (_isBackfilling) return 'Backfilling (${activities.length})...';
    if (_lastSyncedAt == null) return isSignedIn ? 'Connected' : 'Not signed in';
    final diff = DateTime.now().difference(_lastSyncedAt!);
    if (diff.inMinutes < 1) return 'Synced just now';
    if (diff.inMinutes < 60) return 'Synced ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Synced ${diff.inHours}h ago';
    return 'Synced ${DateFormat('MMM d').format(_lastSyncedAt!)}';
  }

  // Real 7-day discipline volumes computed from synced Garmin activities
  List<Activity> get _last7DaysActivities {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    return activities.where((a) => a.timestamp.isAfter(cutoff)).toList();
  }

  String get swimVolume7d {
    if (!isSignedIn) return '—';
    final km = _last7DaysActivities
        .where((a) => a.discipline == SportDiscipline.swim)
        .fold<double>(0, (sum, a) => sum + a.distanceKm);
    return UnitFormatter.formatDistance(km, _unitSystem, discipline: SportDiscipline.swim);
  }

  String get bikeVolume7d {
    if (!isSignedIn) return '—';
    final km = _last7DaysActivities
        .where((a) => a.discipline == SportDiscipline.bike || a.discipline == SportDiscipline.indoorBike)
        .fold<double>(0, (sum, a) => sum + a.distanceKm);
    return UnitFormatter.formatDistance(km, _unitSystem);
  }

  String get runVolume7d {
    if (!isSignedIn) return '—';
    final km = _last7DaysActivities
        .where((a) => a.discipline == SportDiscipline.run)
        .fold<double>(0, (sum, a) => sum + a.distanceKm);
    return UnitFormatter.formatDistance(km, _unitSystem);
  }

  String get strengthVolume7d {
    if (!isSignedIn) return '—';
    final sec = _last7DaysActivities
        .where((a) => a.discipline == SportDiscipline.strength)
        .fold<double>(0, (sum, a) => sum + a.durationSeconds);
    return UnitFormatter.formatStrengthDuration(sec);
  }

  // Navigation & UI state
  void setNavIndex(int index) {
    _currentNavIndex = index;
    _selectedPlannedWorkout = null;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    if (query.trim().isNotEmpty && isSignedIn) {
      _currentNavIndex = 4;
      _selectedActivityId = null;
      _selectedPlannedWorkout = null;
    }
    notifyListeners();
  }

  void setSelectedActivityId(String? id) {
    _selectedActivityId = id;
    if (id != null) {
      _selectedPlannedWorkout = null;
      if (_currentNavIndex != 4) {
        _currentNavIndex = 4;
      }
      loadActivitySplits(id);
      loadStravaEnrichmentDetail(id);
    }
    notifyListeners();
  }

  void selectActivePlan(String planId) {
    if (!_trainingPlans.any((p) => p.id == planId)) return;
    if (_selectedPlanId == planId) return;
    _selectedPlanId = planId;
    notifyListeners();
  }

  void selectPlannedWorkout(PlannedWorkout? workout) {
    _selectedPlannedWorkout = workout;
    if (workout != null) {
      _selectedActivityId = null;
    }
    notifyListeners();
  }

  void clearChatGptError() {
    _chatGptError = null;
    notifyListeners();
  }

  void clearPlanError() {
    _planError = null;
    _garminSyncStatus = null;
    notifyListeners();
  }

  void setUnitSystem(UnitSystem system) {
    if (_unitSystem == system) return;
    _unitSystem = system;
    _preferencesUpdatedAt = DateTime.now().toUtc();
    _rebuildWeeklyScheduleFromActivities();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  void toggleUnitSystem() {
    _unitSystem = _unitSystem == UnitSystem.metric ? UnitSystem.imperial : UnitSystem.metric;
    _preferencesUpdatedAt = DateTime.now().toUtc();
    _rebuildWeeklyScheduleFromActivities();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  void setTimeWindow(String window) {
    _selectedTimeWindow = window;
    notifyListeners();
  }

  void setMapLayerFilter(String filter) {
    _mapLayerFilter = filter;
    notifyListeners();
  }

  void toggleDarkMode() {
    _isDarkMode = !_isDarkMode;
    AppColors.isDark = _isDarkMode;
    _preferencesUpdatedAt = DateTime.now().toUtc();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  void clearAuthError() {
    _authError = null;
    notifyListeners();
  }

  void cancelMfa() {
    _pendingMfa = null;
    _authError = null;
    notifyListeners();
  }

  /// Attempts to restore previously saved Garmin, Strava, ChatGPT sessions,
  /// active training plan, local disk cache, and race goals for instant startup.
  Future<void> restoreSession() async {
    if (_enableLanSync) {
      unawaited(_startLanSync());
    }
    if (_autoCheckUpdates) {
      await UpdateService.migrateSandboxDataIfNeeded();
      unawaited(checkForUpdates(silent: true));
    }
    await _loadSavedRaceGoals();
    final storedStrava = await _stravaStore.load();
    if (storedStrava != null) {
      _stravaSession = storedStrava;
      _stravaSessionUpdatedAt ??= DateTime.now().toUtc();
      _stravaSignedOutAt = null;
    }
    final storedChatGpt = await _chatGptAuthStore.load();
    if (storedChatGpt != null) {
      _chatGptSession = storedChatGpt;
    }
    final storedPlanSnapshot = await _trainingPlanStore.load();
    if (storedPlanSnapshot != null) {
      _trainingPlans = List<TrainingPlan>.from(storedPlanSnapshot.plans);
      _selectedPlanId =
          _trainingPlans.isNotEmpty ? _trainingPlans.first.id : null;
      _coachMessages = List<CoachMessage>.from(storedPlanSnapshot.messages);
    }
    final stored = await _authStore.load();
    if (stored == null) {
      if (storedStrava != null ||
          storedChatGpt != null ||
          storedPlanSnapshot != null) {
        notifyListeners();
      }
      return;
    }
    _session = stored.session;
    _userProfile = stored.profile;
    _garminSessionUpdatedAt ??= DateTime.now().toUtc();
    _garminSignedOutAt = null;

    // Hydrate instantly from local disk cache if available
    final cached = await _dataCache.load();
    if (cached != null && cached.activities.isNotEmpty) {
      activities = cached.activities;
      connectedDevices = cached.connectedDevices;
      _stravaActivities = cached.stravaActivities;
      _stravaEnrichments = Map<String, StravaActivityEnrichment>.from(cached.stravaEnrichments);
      _lastSyncedAt = cached.lastSyncedAt;
      final loadStats = TrainingLoadCalculator.computeFromActivities(activities);
      pmcSeries = loadStats.pmcSeries;
      profile = AthletePhysiologicalProfile(
        acwrRatio: loadStats.acwr ?? cached.profile.acwrRatio,
        acwrStatus: loadStats.acwrStatus ?? cached.profile.acwrStatus,
        ctlFitness: loadStats.ctl ?? cached.profile.ctlFitness,
        atlFatigue: loadStats.atl ?? cached.profile.atlFatigue,
        tsbForm: loadStats.tsb ?? cached.profile.tsbForm,
        restingHr: cached.profile.restingHr,
        hrvMs: cached.profile.hrvMs,
        ftpWatts: cached.profile.ftpWatts,
        weightKg: cached.profile.weightKg,
        vo2MaxEst: cached.profile.vo2MaxEst,
        enduranceScore: cached.profile.enduranceScore,
        hillScore: cached.profile.hillScore,
        dailySteps: cached.profile.dailySteps,
        activeCalories: cached.profile.activeCalories,
      );
      _rebuildWeeklyScheduleFromActivities();
      await _reconcilePlanCompliance(persistIfChanged: true);
    }

    notifyListeners();
    await syncFromGarmin();
    if (_stravaSession != null) {
      await syncFromStrava();
    }
  }

  Future<void> _persistLocalCache() async {
    if (_session == null) return;
    try {
      await _dataCache.save(
        CachedTelemetrySnapshot(
          activities: activities,
          connectedDevices: connectedDevices,
          profile: profile,
          stravaActivities: _stravaActivities,
          stravaEnrichments: _stravaEnrichments,
          lastSyncedAt: _lastSyncedAt,
        ),
      );
    } catch (_) {
      // Non-fatal cache write failure
    }
  }

  /// Signs in to Garmin Connect using the native macOS WebKit browser window.
  /// Avoids Cloudflare blocks on sso.garmin.com and handles 2FA/MFA natively.
  Future<bool> signInWithGarminBrowser({String domain = 'garmin.com'}) async {
    if (_isAuthenticating) return false;
    _isAuthenticating = true;
    _authError = null;
    _pendingMfa = null;
    notifyListeners();

    try {
      final ticket = await _webAuth.signInWithWebView(domain: domain);
      if (ticket == null) {
        _isAuthenticating = false;
        notifyListeners();
        return false;
      }

      final session = await _garminService.loginWithTicket(
        ticket: ticket,
        domain: domain,
      );
      _session = session;
      _garminSessionUpdatedAt = DateTime.now().toUtc();
      _garminSignedOutAt = null;
      await _authStore.save(_session!);
      await syncFromGarmin();
      _isAuthenticating = false;
      notifyListeners();
      return true;
    } catch (e) {
      _authError = e.toString();
      _isAuthenticating = false;
      notifyListeners();
      return false;
    }
  }

  /// Signs in to Garmin Connect with email & password.
  /// Returns true if fully authenticated, false if MFA is required or an error occurred.
  Future<bool> signInWithGarmin({
    required String email,
    required String password,
    String domain = 'garmin.com',
  }) async {
    if (_isAuthenticating) return false;
    _isAuthenticating = true;
    _authError = null;
    _pendingMfa = null;
    notifyListeners();

    try {
      final result = await _garminService.login(
        email: email,
        password: password,
        domain: domain,
      );

      if (result.requiresMfa) {
        _pendingMfa = result.mfaChallenge;
        _isAuthenticating = false;
        notifyListeners();
        return false;
      }

      _session = result.session;
      _garminSessionUpdatedAt = DateTime.now().toUtc();
      _garminSignedOutAt = null;
      await _authStore.save(_session!);
      await syncFromGarmin();
      _isAuthenticating = false;
      notifyListeners();
      return true;
    } catch (e) {
      _authError = e.toString();
      _isAuthenticating = false;
      notifyListeners();
      return false;
    }
  }

  /// Completes Garmin 2FA/MFA verification with a 6-digit code.
  Future<bool> submitGarminMfa(String code) async {
    final challenge = _pendingMfa;
    if (challenge == null || _isAuthenticating) return false;

    _isAuthenticating = true;
    _authError = null;
    notifyListeners();

    try {
      final session = await _garminService.submitMfaCode(
        challenge: challenge,
        mfaCode: code,
      );
      _session = session;
      _garminSessionUpdatedAt = DateTime.now().toUtc();
      _garminSignedOutAt = null;
      _pendingMfa = null;
      await _authStore.save(_session!);
      await syncFromGarmin();
      _isAuthenticating = false;
      notifyListeners();
      return true;
    } catch (e) {
      _authError = e.toString();
      _isAuthenticating = false;
      notifyListeners();
      return false;
    }
  }

  /// Pulls live profile, activities, devices, and health stats from Garmin Connect.
  Future<void> syncFromGarmin() async {
    if (_session == null || _isSyncing) return;

    _isSyncing = true;
    _syncError = null;
    notifyListeners();

    try {
      await _performGarminSync(allowUnauthorizedRetry: true);
    } catch (e) {
      _syncError = e.toString();
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _performGarminSync({required bool allowUnauthorizedRetry}) async {
    try {
      // Refresh OAuth2 access token if near expiry
      if (_session!.isExpired) {
        _session = await _garminService.refreshOAuth2Token(_session!);
      }

      final activeSession = _session!;
      final fetchedProfile = await _garminService.fetchUserProfile(activeSession);
      _userProfile = fetchedProfile;
      await _authStore.save(activeSession, profile: fetchedProfile);

      final results = await Future.wait([
        _garminService.fetchActivities(activeSession, limit: 100),
        _garminService.fetchDevices(activeSession),
        _garminService.fetchDailyStats(activeSession, fetchedProfile.displayName, DateTime.now()),
      ]);

      final freshBatch = results[0] as List<Activity>;
      final existingById = {for (final a in activities) a.id: a};
      final mergedFresh = freshBatch.map((a) {
        final prev = existingById[a.id];
        if (prev == null) return a;
        return a.copyWith(
          splits: a.splits.isEmpty ? prev.splits : a.splits,
          routePoints: a.routePoints.isEmpty ? prev.routePoints : a.routePoints,
          deviceHardware: a.deviceHardware.isEmpty ? prev.deviceHardware : a.deviceHardware,
          garminHrZones: a.garminHrZones ?? prev.garminHrZones,
          garminPowerZones: a.garminPowerZones ?? prev.garminPowerZones,
        );
      }).toList();

      if (freshBatch.length >= 100 && activities.isNotEmpty) {
        final freshIds = freshBatch.map((a) => a.id).toSet();
        final olderCached = activities.where((a) => !freshIds.contains(a.id)).toList();
        activities = [...mergedFresh, ...olderCached]
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      } else {
        activities = mergedFresh;
      }

      connectedDevices = results[1] as List<ConnectedDevice>;
      final dailyStats = results[2] as GarminDailyStats;

      final loadStats = TrainingLoadCalculator.computeFromActivities(activities);
      pmcSeries = loadStats.pmcSeries;

      profile = AthletePhysiologicalProfile(
        acwrRatio: loadStats.acwr,
        acwrStatus: loadStats.acwrStatus,
        ctlFitness: loadStats.ctl,
        atlFatigue: loadStats.atl,
        tsbForm: loadStats.tsb,
        restingHr: dailyStats.restingHr,
        hrvMs: dailyStats.hrvMs,
        vo2MaxEst: dailyStats.vo2Max,
        dailySteps: dailyStats.dailySteps,
        activeCalories: dailyStats.activeCalories,
      );

      _rebuildWeeklyScheduleFromActivities();
      _rematchStravaActivities();
      await _reconcilePlanCompliance(persistIfChanged: true);
      _loadedSplitIds.clear();
      _loadedPolylineIds.clear();
      _lastSyncedAt = DateTime.now();
      _backfillGeneration++;
      _backfillComplete = freshBatch.length < 100;
      _persistLocalCache();
      _lanSyncService?.scheduleDebouncedSync();

      // Kick off non-blocking background fetch of GPS route polylines for the heatmap
      _prefetchRecentPolylines(activeSession);

      // If the initial batch returned a full page (100 activities), backfill the rest in the background
      if (!_backfillComplete) {
        _runBackgroundActivityBackfill(
          generation: _backfillGeneration,
          initialOffset: freshBatch.length,
        );
      }
    } on GarminUnauthorizedException {
      if (allowUnauthorizedRetry && _session != null) {
        _session = await _garminService.refreshOAuth2Token(_session!);
        await _performGarminSync(allowUnauthorizedRetry: false);
        return;
      }
      rethrow;
    }
  }

  /// Background batch runner that paginates through the user's entire Garmin Connect
  /// activity history in polite batches of 100 without blocking the UI.
  Future<void> _runBackgroundActivityBackfill({
    required int generation,
    required int initialOffset,
  }) async {
    const int pageSize = 100;
    int offset = initialOffset;
    _isBackfilling = true;
    notifyListeners();

    try {
      final seenIds = activities.map((a) => a.id).toSet();

      while (_session != null && generation == _backfillGeneration) {
        await Future.delayed(const Duration(milliseconds: 350));
        if (_session == null || generation != _backfillGeneration) break;

        if (_session!.isExpired) {
          _session = await _garminService.refreshOAuth2Token(_session!);
        }

        List<Activity> batch;
        try {
          batch = await _garminService.fetchActivities(
            _session!,
            start: offset,
            limit: pageSize,
          );
        } on GarminUnauthorizedException {
          if (_session == null || generation != _backfillGeneration) break;
          _session = await _garminService.refreshOAuth2Token(_session!);
          batch = await _garminService.fetchActivities(
            _session!,
            start: offset,
            limit: pageSize,
          );
        }

        if (_session == null || generation != _backfillGeneration) break;
        if (batch.isEmpty) {
          _backfillComplete = true;
          break;
        }

        final fresh = batch.where((a) => seenIds.add(a.id)).toList();
        if (fresh.isNotEmpty) {
          activities = [...activities, ...fresh]
            ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
          final loadStats = TrainingLoadCalculator.computeFromActivities(activities);
          pmcSeries = loadStats.pmcSeries;
          profile = AthletePhysiologicalProfile(
            acwrRatio: loadStats.acwr,
            acwrStatus: loadStats.acwrStatus,
            ctlFitness: loadStats.ctl,
            atlFatigue: loadStats.atl,
            tsbForm: loadStats.tsb,
            restingHr: profile.restingHr,
            hrvMs: profile.hrvMs,
            vo2MaxEst: profile.vo2MaxEst,
            dailySteps: profile.dailySteps,
            activeCalories: profile.activeCalories,
          );
          _rebuildWeeklyScheduleFromActivities();
          _rematchStravaActivities();
          await _reconcilePlanCompliance(persistIfChanged: true);
          _lastSyncedAt = DateTime.now();
          _persistLocalCache();
          notifyListeners();
        }

        offset += batch.length;
        if (batch.length < pageSize) {
          _backfillComplete = true;
          break;
        }
      }
    } catch (_) {
      // Non-fatal: keep all activities fetched so far
    } finally {
      if (generation == _backfillGeneration) {
        _isBackfilling = false;
        notifyListeners();
      }
    }
  }

  /// Fetches real GPS polylines in small parallel batches for recent GPS activities
  /// so the Dashboard Activity Heatmap renders actual Garmin routes.
  Future<void> _prefetchRecentPolylines(GarminSession session) async {
    if (_isLoadingPolylines) return;
    final candidates = activities
        .where((a) =>
            a.startLatitude != null &&
            a.startLongitude != null &&
            a.routePoints.isEmpty &&
            !_loadedPolylineIds.contains(a.id))
        .take(80)
        .toList();
    if (candidates.isEmpty) return;

    _isLoadingPolylines = true;
    notifyListeners();

    try {
      const batchSize = 4;
      for (int i = 0; i < candidates.length; i += batchSize) {
        if (_session == null) break;
        final batch = candidates.skip(i).take(batchSize).toList();
        final fetched = await Future.wait(
          batch.map((act) async {
            try {
              final pts = await _garminService.fetchActivityPolyline(session, act.id);
              return (act.id, pts);
            } catch (_) {
              return (act.id, const <GpsPoint>[]);
            }
          }),
        );

        bool changed = false;
        for (final (id, pts) in fetched) {
          _loadedPolylineIds.add(id);
          if (pts.isEmpty) continue;
          final idx = activities.indexWhere((a) => a.id == id);
          if (idx >= 0) {
            activities[idx] = activities[idx].copyWith(routePoints: pts);
            changed = true;
          }
        }
        if (changed) {
          _persistLocalCache();
          notifyListeners();
        }
      }
    } finally {
      _isLoadingPolylines = false;
      notifyListeners();
    }
  }

  /// Lazily loads missing GPS polylines for a page of visible feed activities.
  Future<void> ensurePolylinesLoaded(List<String> activityIds) async {
    final session = _session;
    if (session == null || activityIds.isEmpty) return;
    final missing = activityIds.where((id) {
      if (_loadedPolylineIds.contains(id)) return false;
      final idx = activities.indexWhere((a) => a.id == id);
      if (idx < 0) return false;
      final act = activities[idx];
      return act.routePoints.isEmpty && act.startLatitude != null && act.startLongitude != null;
    }).take(6).toList();
    if (missing.isEmpty) return;

    for (final id in missing) {
      _loadedPolylineIds.add(id);
    }

    final fetched = await Future.wait(
      missing.map((id) async {
        try {
          final pts = await _garminService.fetchActivityPolyline(
            session,
            id,
            maxPolylineSize: 120,
          );
          return (id, pts);
        } catch (_) {
          return (id, const <GpsPoint>[]);
        }
      }),
    );

    bool changed = false;
    for (final (id, pts) in fetched) {
      if (pts.isEmpty) continue;
      final idx = activities.indexWhere((a) => a.id == id);
      if (idx >= 0) {
        activities[idx] = activities[idx].copyWith(routePoints: pts);
        changed = true;
      }
    }
    if (changed) {
      _persistLocalCache();
      notifyListeners();
    }
  }

  /// Lazily fetches real lap splits from Garmin Connect when inspecting an activity.
  Future<void> loadActivitySplits(String activityId) async {
    if (_session == null || _loadedSplitIds.contains(activityId)) return;
    final idx = activities.indexWhere((a) => a.id == activityId);
    if (idx < 0) return;

    final discipline = activities[idx].discipline;
    _isLoadingSplits = true;
    notifyListeners();

    try {
      if (_session!.isExpired) {
        _session = await _garminService.refreshOAuth2Token(_session!);
      }
      List<ActivitySplit> splits;
      try {
        splits = await _garminService.fetchActivitySplits(
          _session!,
          activityId,
          discipline: discipline,
        );
      } on GarminUnauthorizedException {
        _session = await _garminService.refreshOAuth2Token(_session!);
        splits = await _garminService.fetchActivitySplits(
          _session!,
          activityId,
          discipline: discipline,
        );
      }
      _loadedSplitIds.add(activityId);
      bool updated = false;
      final currentIdx = activities.indexWhere((a) => a.id == activityId);
      if (currentIdx >= 0) {
        activities[currentIdx] = activities[currentIdx].copyWith(splits: splits);
        if (splits.isNotEmpty) updated = true;
      }

      // Also load high-resolution GPS route polyline for pace-heat map if missing
      if (currentIdx >= 0 &&
          activities[currentIdx].routePoints.isEmpty &&
          activities[currentIdx].startLatitude != null &&
          !_loadedPolylineIds.contains(activityId)) {
        try {
          final pts = await _garminService.fetchActivityPolyline(
            _session!,
            activityId,
            maxPolylineSize: 240,
          );
          _loadedPolylineIds.add(activityId);
          final refreshedIdx = activities.indexWhere((a) => a.id == activityId);
          if (refreshedIdx >= 0 && pts.isNotEmpty) {
            activities[refreshedIdx] = activities[refreshedIdx].copyWith(routePoints: pts);
            updated = true;
          }
        } catch (_) {
          // Non-fatal
        }
      }

      // Also load Garmin's real HR & Power time-in-zone telemetry if missing
      final zoneIdx = activities.indexWhere((a) => a.id == activityId);
      if (zoneIdx >= 0 &&
          activities[zoneIdx].garminHrZones == null &&
          activities[zoneIdx].garminPowerZones == null) {
        try {
          final zones = await _garminService.fetchActivityTimeInZones(
            _session!,
            activityId,
          );
          final refreshedIdx = activities.indexWhere((a) => a.id == activityId);
          if (refreshedIdx >= 0 &&
              (zones.hrZones.isNotEmpty || zones.powerZones.isNotEmpty)) {
            activities[refreshedIdx] = activities[refreshedIdx].copyWith(
              garminHrZones: zones.hrZones.isNotEmpty ? zones.hrZones : null,
              garminPowerZones:
                  zones.powerZones.isNotEmpty ? zones.powerZones : null,
            );
            updated = true;
          }
        } catch (_) {
          // Non-fatal
        }
      }
      if (updated) {
        await _persistLocalCache();
      }
    } catch (_) {
      // Non-fatal: activity still renders without lap splits
    } finally {
      _isLoadingSplits = false;
      notifyListeners();
    }
  }

  // ── Strava OAuth2 & Activity Enrichment ──────────────────────────────────

  void _rematchStravaActivities() {
    if (_stravaActivities.isEmpty || activities.isEmpty) return;
    final matched = StravaService.matchStravaToGarmin(activities, _stravaActivities);
    // Preserve already-fetched detail/comments on matched entries
    final merged = <String, StravaActivityEnrichment>{};
    for (final entry in matched.entries) {
      final existing = _stravaEnrichments[entry.key];
      if (existing != null &&
          existing.stravaId == entry.value.stravaId &&
          _loadedStravaDetailIds.contains(entry.key)) {
        merged[entry.key] = existing;
      } else {
        merged[entry.key] = entry.value;
      }
    }
    _stravaEnrichments = merged;
  }

  /// Connects Strava via OAuth 2.0 using a localhost callback server (`127.0.0.1:8765`).
  Future<bool> connectStravaOAuth({
    required String clientId,
    required String clientSecret,
  }) async {
    _stravaError = null;
    notifyListeners();

    try {
      const redirectUri = 'http://127.0.0.1:8765/callback';
      final authUrl = _stravaService.buildAuthorizeUrl(clientId, redirectUri);

      final code = await _stravaService.waitForOAuthCode(
        port: 8765,
        timeout: const Duration(minutes: 3),
        onServerReady: (_) async {
          await UrlOpener.openUrl(authUrl);
        },
      );

      final session = await _stravaService.exchangeAuthorizationCode(
        clientId,
        clientSecret,
        code,
      );
      _stravaSession = session;
      _stravaSessionUpdatedAt = DateTime.now().toUtc();
      _stravaSignedOutAt = null;
      await _stravaStore.save(session);
      notifyListeners();
      await syncFromStrava();
      return true;
    } catch (e) {
      _stravaError = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Connects Strava directly with a personal Access Token.
  Future<bool> connectStravaAccessToken(String accessToken) async {
    final trimmed = accessToken.trim();
    if (trimmed.isEmpty) {
      _stravaError = 'Please enter a valid Strava access token.';
      notifyListeners();
      return false;
    }
    _stravaError = null;
    notifyListeners();

    try {
      final tempSession = StravaSession(
        accessToken: trimmed,
        refreshToken: '',
        expiresAt: DateTime.now().add(const Duration(hours: 6)),
        clientId: '',
        clientSecret: '',
      );
      final athlete = await _stravaService.fetchAthleteProfile(tempSession);
      final session = tempSession.copyWith(
        athleteName: athlete.name,
        athleteId: athlete.id,
      );
      _stravaSession = session;
      _stravaSessionUpdatedAt = DateTime.now().toUtc();
      _stravaSignedOutAt = null;
      await _stravaStore.save(session);
      notifyListeners();
      await syncFromStrava();
      return true;
    } catch (e) {
      _stravaError = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Pulls Strava activities (up to 200 recent) and joins them to Garmin activities.
  Future<void> syncFromStrava() async {
    if (_stravaSession == null || _isSyncingStrava) return;
    _isSyncingStrava = true;
    _stravaError = null;
    notifyListeners();

    try {
      if (_stravaSession!.isExpired && _stravaSession!.canRefresh) {
        _stravaSession = await _stravaService.refreshToken(_stravaSession!);
        await _stravaStore.save(_stravaSession!);
      }

      final page1 = await _stravaService.fetchActivities(_stravaSession!, page: 1, perPage: 100);
      final all = <StravaActivityEnrichment>[...page1];
      if (page1.length == 100) {
        final page2 = await _stravaService.fetchActivities(_stravaSession!, page: 2, perPage: 100);
        all.addAll(page2);
      }

      _stravaActivities = all;
      _rematchStravaActivities();
      _persistLocalCache();
      _lanSyncService?.scheduleDebouncedSync();
    } catch (e) {
      _stravaError = e.toString();
    } finally {
      _isSyncingStrava = false;
      notifyListeners();
    }
  }

  /// Lazily loads Strava description, gear, segment efforts, best efforts, and comments
  /// for a Garmin activity that has been matched to a Strava activity.
  Future<void> loadStravaEnrichmentDetail(String garminActivityId) async {
    final session = _stravaSession;
    final matched = _stravaEnrichments[garminActivityId];
    if (session == null || matched == null || _loadedStravaDetailIds.contains(garminActivityId)) {
      return;
    }

    _isLoadingStravaDetail = true;
    notifyListeners();

    try {
      var activeSession = session;
      if (activeSession.isExpired && activeSession.canRefresh) {
        activeSession = await _stravaService.refreshToken(activeSession);
        _stravaSession = activeSession;
        await _stravaStore.save(activeSession);
      }

      final detailFuture = _stravaService.fetchActivityDetail(activeSession, matched.stravaId);
      final commentsFuture = _stravaService.fetchActivityComments(activeSession, matched.stravaId);
      final results = await Future.wait([detailFuture, commentsFuture]);
      final detail = results[0] as StravaActivityEnrichment;
      final comments = results[1] as List<StravaComment>;

      _stravaEnrichments[garminActivityId] = detail.copyWith(
        comments: comments,
        commentCount: comments.isNotEmpty ? comments.length : detail.commentCount,
      );
      _loadedStravaDetailIds.add(garminActivityId);
    } catch (_) {
      // Non-fatal: keep summary Strava enrichment
    } finally {
      _isLoadingStravaDetail = false;
      notifyListeners();
    }
  }

  /// Disconnects Strava and clears locally saved Strava tokens and enrichments.
  Future<void> disconnectStrava() async {
    await _stravaStore.clear();
    _stravaSession = null;
    _stravaSessionUpdatedAt = null;
    _stravaSignedOutAt = DateTime.now().toUtc();
    _stravaError = null;
    _stravaActivities = [];
    _stravaEnrichments = {};
    _loadedStravaDetailIds.clear();
    await _persistLocalCache();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  // ── ChatGPT OAuth 2.0 + PKCE, AI Coach & Training Plan ──────────────────

  AthleteZonesSnapshot deriveAthleteZones() {
    return AthleteContextBuilder.deriveZones(
      activities: activities,
      profile: profile,
    );
  }

  AthleteContext deriveAthleteContext() {
    return AthleteContextBuilder.build(
      activities: activities,
      profile: profile,
      pmcSeries: pmcSeries,
      activePlan: activeTrainingPlan,
    );
  }

  Future<void> _abortLoopbackServer(String? redirectUri) async {
    if (redirectUri == null || redirectUri.trim().isEmpty) return;
    final parsed = Uri.tryParse(redirectUri.trim());
    if (parsed == null || parsed.port <= 0) return;

    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        parsed.port,
      ).timeout(const Duration(milliseconds: 400));
      final path = parsed.path.isEmpty ? '/callback' : parsed.path;
      socket.write(
        'GET $path?error=cancelled HTTP/1.1\r\n'
        'Host: 127.0.0.1:${parsed.port}\r\n'
        'Connection: close\r\n\r\n',
      );
      await socket.flush().timeout(const Duration(milliseconds: 300));
      await socket.drain<void>().timeout(const Duration(milliseconds: 400));
    } catch (_) {
      // Best-effort abort: ignore socket/timeout errors if already closed.
    } finally {
      socket?.destroy();
    }
  }

  String _formatChatGptError(Object error) {
    final text = error.toString();
    if (text.startsWith('ChatGptAuthException: ')) {
      return text.substring('ChatGptAuthException: '.length);
    }
    return text;
  }

  /// Connects ChatGPT using OAuth 2.0 + PKCE only (no API key path).
  Future<bool> connectChatGpt(
    String clientId, {
    int callbackPort = ChatGptService.defaultCallbackPort,
    Future<void> Function(String url)? onAuthorizeUrl,
    String? manualCode,
  }) async {
    if (manualCode != null && manualCode.trim().isNotEmpty) {
      return completeChatGptOAuthWithCode(
        manualCode,
        clientId: clientId,
        callbackPort: callbackPort,
      );
    }

    final trimmedClientId = clientId.trim();
    if (trimmedClientId.isEmpty) {
      _chatGptError = 'Please enter your OpenAI OAuth Client ID (oaiapp_...).';
      notifyListeners();
      return false;
    }

    final previousLoopback = _activeLoopbackRedirectUri;
    final gen = ++_chatGptAuthGeneration;
    _activeLoopbackRedirectUri = null;
    await _abortLoopbackServer(previousLoopback);

    final codeVerifier = ChatGptService.generateCodeVerifier();
    final codeChallenge = ChatGptService.computeCodeChallengeS256(codeVerifier);
    final state = ChatGptService.generateState();
    final initialRedirectUri = 'http://127.0.0.1:$callbackPort/callback';

    _pendingChatGptAuth = _PendingChatGptAuth(
      clientId: trimmedClientId,
      codeVerifier: codeVerifier,
      state: state,
      redirectUri: initialRedirectUri,
    );
    _isAuthenticatingChatGpt = true;
    _chatGptError = null;
    notifyListeners();

    try {
      String resolvedRedirectUri = initialRedirectUri;
      final code = await _chatGptService.waitForOAuthCode(
        port: callbackPort,
        expectedState: state,
        onServerReady: (actualRedirectUri) async {
          if (gen != _chatGptAuthGeneration) {
            throw const ChatGptAuthException('ChatGPT sign-in was cancelled.');
          }
          resolvedRedirectUri = actualRedirectUri;
          _activeLoopbackRedirectUri = actualRedirectUri;
          _pendingChatGptAuth = _PendingChatGptAuth(
            clientId: trimmedClientId,
            codeVerifier: codeVerifier,
            state: state,
            redirectUri: actualRedirectUri,
          );
          final authUrl = _chatGptService.buildAuthorizeUrl(
            clientId: trimmedClientId,
            redirectUri: actualRedirectUri,
            codeChallenge: codeChallenge,
            state: state,
          );
          notifyListeners();

          if (onAuthorizeUrl != null) {
            await onAuthorizeUrl(authUrl.toString());
          } else {
            final opened = await UrlOpener.openUrl(authUrl.toString());
            if (!opened) {
              throw const ChatGptAuthException(
                'Could not open browser for ChatGPT sign-in. You can paste the callback code manually.',
              );
            }
          }
        },
      );

      if (gen != _chatGptAuthGeneration) {
        return false;
      }
      _activeLoopbackRedirectUri = null;

      final session = await _chatGptService.exchangeAuthorizationCode(
        clientId: trimmedClientId,
        code: code,
        codeVerifier: codeVerifier,
        redirectUri: resolvedRedirectUri,
      );

      if (gen != _chatGptAuthGeneration) {
        return false;
      }

      _chatGptSession = session;
      await _chatGptAuthStore.save(session);
      _pendingChatGptAuth = null;
      _isAuthenticatingChatGpt = false;
      _chatGptError = null;
      notifyListeners();
      return true;
    } catch (e) {
      if (gen != _chatGptAuthGeneration) {
        return false;
      }
      _activeLoopbackRedirectUri = null;
      _isAuthenticatingChatGpt = false;
      _chatGptError = _formatChatGptError(e);
      notifyListeners();
      return false;
    }
  }

  /// Completes ChatGPT OAuth using a manually pasted authorization code or
  /// callback URL (supporting mid-flight, post-timeout, and standalone completion).
  Future<bool> completeChatGptOAuthWithCode(
    String codeOrCallbackUrl, {
    String? clientId,
    int callbackPort = ChatGptService.defaultCallbackPort,
  }) async {
    final pending = _pendingChatGptAuth;
    final trimmedOverrideClientId = clientId?.trim() ?? '';
    final usePending = pending != null &&
        (trimmedOverrideClientId.isEmpty ||
            trimmedOverrideClientId == pending.clientId);

    final effectiveClientId =
        usePending ? pending.clientId : trimmedOverrideClientId;
    if (effectiveClientId.isEmpty) {
      _chatGptError = 'Please enter your OpenAI OAuth Client ID (oaiapp_...).';
      notifyListeners();
      return false;
    }

    final expectedState = usePending ? pending.state : null;
    final String parsedCode;
    try {
      parsedCode = ChatGptService.parseOAuthCallbackInput(
        codeOrCallbackUrl,
        expectedState: expectedState,
      );
    } catch (e) {
      _chatGptError = _formatChatGptError(e);
      notifyListeners();
      return false;
    }

    final gen = ++_chatGptAuthGeneration;
    final activeLoopback = _activeLoopbackRedirectUri;
    _activeLoopbackRedirectUri = null;

    final effectiveVerifier =
        usePending ? pending.codeVerifier : ChatGptService.generateCodeVerifier();
    final effectiveRedirectUri = usePending
        ? pending.redirectUri
        : 'http://127.0.0.1:$callbackPort/callback';

    _isAuthenticatingChatGpt = true;
    _chatGptError = null;
    notifyListeners();

    await _abortLoopbackServer(activeLoopback);

    try {
      final session = await _chatGptService.exchangeAuthorizationCode(
        clientId: effectiveClientId,
        code: parsedCode,
        codeVerifier: effectiveVerifier,
        redirectUri: effectiveRedirectUri,
      );

      if (gen != _chatGptAuthGeneration) {
        return false;
      }

      _chatGptSession = session;
      await _chatGptAuthStore.save(session);
      _pendingChatGptAuth = null;
      _isAuthenticatingChatGpt = false;
      _chatGptError = null;
      notifyListeners();
      return true;
    } catch (e) {
      if (gen != _chatGptAuthGeneration) {
        return false;
      }
      _isAuthenticatingChatGpt = false;
      _chatGptError = _formatChatGptError(e);
      notifyListeners();
      return false;
    }
  }

  /// Cancels any active ChatGPT OAuth loopback listener and clears pending PKCE state.
  Future<void> cancelChatGptAuth() async {
    ++_chatGptAuthGeneration;
    final activeLoopback = _activeLoopbackRedirectUri;
    _activeLoopbackRedirectUri = null;
    _pendingChatGptAuth = null;
    _isAuthenticatingChatGpt = false;
    _chatGptError = null;
    notifyListeners();
    await _abortLoopbackServer(activeLoopback);
  }

  /// Disconnects ChatGPT session while keeping the user's saved training plan intact.
  Future<void> disconnectChatGpt() async {
    await cancelChatGptAuth();
    await _chatGptAuthStore.clear();
    _chatGptSession = null;
    _chatGptError = null;
    notifyListeners();
  }

  Future<T> _withChatGptSessionRetry<T>(
    Future<T> Function(ChatGptSession session) operation,
  ) async {
    if (_chatGptSession == null) {
      throw const ChatGptAuthException('Please sign in with ChatGPT first.');
    }
    if (_chatGptSession!.isExpired && _chatGptSession!.canRefresh) {
      _chatGptSession = await _chatGptService.refreshToken(_chatGptSession!);
      await _chatGptAuthStore.save(_chatGptSession!);
    }
    try {
      return await operation(_chatGptSession!);
    } on ChatGptUnauthorizedException {
      if (_chatGptSession != null && _chatGptSession!.canRefresh) {
        _chatGptSession = await _chatGptService.refreshToken(_chatGptSession!);
        await _chatGptAuthStore.save(_chatGptSession!);
        return await operation(_chatGptSession!);
      }
      rethrow;
    }
  }

  Future<T> _withGarminSessionRetry<T>(
    Future<T> Function(GarminSession session) operation,
  ) async {
    if (_session == null) {
      throw const GarminAuthException('Please sign in to Garmin Connect first.');
    }
    if (_session!.isExpired) {
      _session = await _garminService.refreshOAuth2Token(_session!);
      await _authStore.save(_session!, profile: _userProfile);
    }
    try {
      return await operation(_session!);
    } on GarminUnauthorizedException {
      if (_session == null) rethrow;
      _session = await _garminService.refreshOAuth2Token(_session!);
      await _authStore.save(_session!, profile: _userProfile);
      return await operation(_session!);
    }
  }

  Future<bool> sendCoachChatMessage(
    String text, {
    TrainingPlanConfig? config,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _isSendingCoachMessage) return false;
    if (_chatGptSession == null) {
      _planError = 'Please connect your ChatGPT account first.';
      notifyListeners();
      return false;
    }

    final historyBeforeUser = List<CoachMessage>.from(_coachMessages);
    _coachMessages = [
      ..._coachMessages,
      CoachMessage(
        id: 'msg_${DateTime.now().microsecondsSinceEpoch}_u',
        role: CoachMessageRole.user,
        content: trimmed,
        createdAt: DateTime.now().toUtc(),
      ),
    ];
    _isSendingCoachMessage = true;
    _planError = null;
    notifyListeners();

    try {
      final currentPlan = activeTrainingPlan;
      final reply = await _withChatGptSessionRetry(
        (s) => _chatGptService.sendCoachMessage(
          session: s,
          history: historyBeforeUser,
          userMessage: trimmed,
          athleteContext: deriveAthleteContext(),
          config: config ?? currentPlan?.config,
          activePlan: currentPlan,
          unitSystem: _unitSystem,
        ),
      );

      _coachMessages = [
        ..._coachMessages,
        CoachMessage(
          id: 'msg_${DateTime.now().microsecondsSinceEpoch}_a',
          role: CoachMessageRole.assistant,
          content: reply,
          createdAt: DateTime.now().toUtc(),
        ),
      ];
      await _persistTrainingPlans();
      return true;
    } catch (e) {
      _planError = e.toString();
      if (e is ChatGptAuthException) {
        _chatGptError = e.message;
      }
      return false;
    } finally {
      _isSendingCoachMessage = false;
      notifyListeners();
    }
  }

  Future<TrainingPlan?> generateTrainingPlan(
    TrainingPlanConfig config, {
    bool applyImmediately = true,
  }) async {
    if (_isGeneratingPlan) return null;
    if (_chatGptSession == null) {
      _planError = 'Please connect your ChatGPT account first.';
      notifyListeners();
      return null;
    }

    _isGeneratingPlan = true;
    _planError = null;
    notifyListeners();

    try {
      final generated = await _withChatGptSessionRetry(
        (s) => _chatGptService.generateTrainingPlan(
          session: s,
          config: config,
          athleteContext: deriveAthleteContext(),
          coachHistory: _coachMessages,
          unitSystem: _unitSystem,
        ),
      );
      final matched = WorkoutComplianceMatcher.matchPlan(generated, activities);
      if (applyImmediately) {
        _replaceOrSetActivePlan(matched);
        _selectedPlannedWorkout = null;
        await _persistTrainingPlans();
      }
      return matched;
    } catch (e) {
      _planError = e.toString();
      if (e is ChatGptAuthException) {
        _chatGptError = e.message;
      }
      return null;
    } finally {
      _isGeneratingPlan = false;
      notifyListeners();
    }
  }

  Future<void> _persistTrainingPlans() {
    return _trainingPlanStore.savePlans(_trainingPlans, _coachMessages);
  }

  void _replaceOrSetActivePlan(TrainingPlan plan) {
    final current = activeTrainingPlan;
    if (current == null) {
      _trainingPlans = [plan];
    } else {
      final idx = _trainingPlans.indexWhere((p) => p.id == current.id);
      if (idx >= 0) {
        final updated = List<TrainingPlan>.from(_trainingPlans);
        updated[idx] = plan;
        _trainingPlans = updated;
      } else {
        _trainingPlans = [plan, ..._trainingPlans];
      }
    }
    _selectedPlanId = plan.id;
  }

  Future<void> applyGeneratedPlan(
    TrainingPlan plan, {
    bool stack = false,
  }) async {
    final matched = WorkoutComplianceMatcher.matchPlan(plan, activities);
    if (stack) {
      final existingIdx = _trainingPlans.indexWhere((p) => p.id == matched.id);
      if (existingIdx >= 0) {
        final updated = List<TrainingPlan>.from(_trainingPlans);
        updated[existingIdx] = matched;
        _trainingPlans = updated;
      } else {
        _trainingPlans = [..._trainingPlans, matched];
      }
      _selectedPlanId = matched.id;
    } else {
      _replaceOrSetActivePlan(matched);
    }
    _selectedPlannedWorkout = null;
    _planError = null;
    _planUpdatedAt[matched.id] = DateTime.now().toUtc();
    _deletedPlanTombstones.remove(matched.id);
    await _persistTrainingPlans();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  Future<void> addStackedPlan(TrainingPlan plan) {
    return applyGeneratedPlan(plan, stack: true);
  }

  Future<void> cancelTrainingPlan(String planId) async {
    final idx = _trainingPlans.indexWhere((p) => p.id == planId);
    if (idx < 0) return;

    final removed = _trainingPlans[idx];
    final updated = List<TrainingPlan>.from(_trainingPlans)..removeAt(idx);
    _trainingPlans = updated;

    final selected = _selectedPlannedWorkout;
    if (selected != null && _planContainsWorkout(removed, selected.id)) {
      _selectedPlannedWorkout = null;
    }

    if (_selectedPlanId == planId) {
      _selectedPlanId =
          _trainingPlans.isNotEmpty ? _trainingPlans.first.id : null;
    }

    _deletedPlanTombstones[planId] = DateTime.now().toUtc();
    _planUpdatedAt.remove(planId);
    await _persistTrainingPlans();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();

    if (_session != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      for (final w in removed.allWorkouts) {
        if (w.status != WorkoutStatus.scheduled) continue;
        final d = w.scheduledDate;
        if (d == null || d.isBefore(today)) continue;

        final scheduleId = (w.garminScheduleId?.trim().isNotEmpty == true)
            ? w.garminScheduleId!.trim()
            : w.brickRunLeg?.garminScheduleId?.trim();
        final workoutId = (w.garminWorkoutId?.trim().isNotEmpty == true)
            ? w.garminWorkoutId!.trim()
            : w.brickRunLeg?.garminWorkoutId?.trim();

        if ((scheduleId == null || scheduleId.isEmpty) &&
            (workoutId == null || workoutId.isEmpty)) {
          continue;
        }

        try {
          await _withGarminSessionRetry(
            (s) => _garminService.deleteScheduledWorkout(
              s,
              scheduleId: scheduleId,
              workoutId: workoutId,
            ),
          );
        } catch (_) {
          // Best-effort cleanup so canceled workouts don't linger on Garmin.
        }
      }
    }
  }

  Future<bool> adaptRemainingPlan({String? userFeedback}) async {
    final currentPlan = activeTrainingPlan;
    if (currentPlan == null || _isGeneratingPlan) return false;
    if (_chatGptSession == null) {
      _planError = 'Please connect your ChatGPT account first.';
      notifyListeners();
      return false;
    }

    _isGeneratingPlan = true;
    _planError = null;
    notifyListeners();

    try {
      final adapted = await _withChatGptSessionRetry(
        (s) => _chatGptService.adaptTrainingPlan(
          session: s,
          existingPlan: currentPlan,
          athleteContext: deriveAthleteContext(),
          userFeedback: userFeedback,
          unitSystem: _unitSystem,
        ),
      );
      final matched = WorkoutComplianceMatcher.matchPlan(adapted, activities);
      _replaceOrSetActivePlan(matched);
      _syncSelectedPlannedWorkout();
      _planUpdatedAt[matched.id] = DateTime.now().toUtc();
      _deletedPlanTombstones.remove(matched.id);
      await _persistTrainingPlans();
      _lanSyncService?.scheduleDebouncedSync();
      return true;
    } catch (e) {
      _planError = e.toString();
      if (e is ChatGptAuthException) {
        _chatGptError = e.message;
      }
      return false;
    } finally {
      _isGeneratingPlan = false;
      notifyListeners();
    }
  }

  /// Builds a copy-ready prompt for ChatGPT web/app using the athlete's live
  /// Garmin telemetry, derived zones, and setup [config].
  String buildCopyablePlanPrompt(
    TrainingPlanConfig config, {
    int? totalWeeks,
    String? extraNotes,
  }) {
    return _chatGptService.buildCopyablePlanPrompt(
      athleteContext: deriveAthleteContext(),
      config: config,
      totalWeeks: totalWeeks,
      unitSystem: _unitSystem,
      extraNotes: extraNotes,
    );
  }

  /// Builds a copy-ready adaptation prompt for ChatGPT web/app based on the
  /// active plan, adherence, and optional [userFeedback].
  String buildCopyableAdaptPrompt({String? userFeedback}) {
    final currentPlan = activeTrainingPlan;
    if (currentPlan == null) return '';
    return _chatGptService.buildCopyableAdaptPrompt(
      athleteContext: deriveAthleteContext(),
      existingPlan: currentPlan,
      userFeedback: userFeedback,
      unitSystem: _unitSystem,
    );
  }

  /// Parses & validates a training plan JSON string pasted from ChatGPT web/app.
  /// Returns the finalized [TrainingPlan] on success (or `null` and sets [planError]).
  TrainingPlan? importTrainingPlanFromText(
    String rawText, {
    required TrainingPlanConfig config,
    bool asAdaptation = false,
  }) {
    _planError = null;
    try {
      final parsed = _chatGptService.parseImportedPlan(
        rawText,
        config: config,
        existingPlan: asAdaptation ? activeTrainingPlan : null,
      );
      final matched = WorkoutComplianceMatcher.matchPlan(parsed, activities);
      notifyListeners();
      return matched;
    } catch (e) {
      _planError = e is ChatGptApiException ? e.message : e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> updatePlannedWorkoutStatus(
    String workoutId,
    WorkoutStatus status,
  ) async {
    if (_trainingPlans.isEmpty) return;

    final updatedPlans = List<TrainingPlan>.from(_trainingPlans);
    bool changed = false;
    for (var i = 0; i < updatedPlans.length; i++) {
      final updated = _updateWorkoutInPlan(
        updatedPlans[i],
        workoutId,
        (w) {
          if (status == WorkoutStatus.completed) {
            final updatedLeg = w.brickRunLeg?.copyWith(
              status: WorkoutStatus.completed,
              adherencePercent: w.brickRunLeg?.adherencePercent ??
                  (w.brickRunLeg?.matchedActivityId == null ? 100.0 : null),
            );
            return w.copyWith(
              status: WorkoutStatus.completed,
              adherencePercent: w.adherencePercent ??
                  (w.matchedActivityId == null ? 100.0 : null),
              brickRunLeg: updatedLeg,
            );
          }
          final updatedLeg = w.brickRunLeg?.copyWith(
            status: status,
            clearMatchedActivityId: true,
            clearAdherencePercent: true,
          );
          return w.copyWith(
            status: status,
            clearMatchedActivityId: true,
            clearAdherencePercent: true,
            brickRunLeg: updatedLeg,
          );
        },
      );
      if (updated != null) {
        updatedPlans[i] = updated;
        changed = true;
        break;
      }
    }

    if (!changed) return;
    _trainingPlans = updatedPlans;
    _syncSelectedPlannedWorkout();
    for (final p in _trainingPlans) {
      if (p.allWorkouts.any((w) => w.id == workoutId)) {
        _planUpdatedAt[p.id] = DateTime.now().toUtc();
      }
    }
    await _persistTrainingPlans();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  Future<void> reschedulePlannedWorkout(
    String workoutId,
    DateTime newDate,
  ) async {
    if (_trainingPlans.isEmpty) return;
    final found = _findWorkoutAcrossPlans(workoutId);
    if (found == null) return;

    final target = found.workout;
    final dateKey = PlannedWorkout.formatLocalDate(newDate);
    final dateChanged = dateKey != target.date;
    if (!dateChanged &&
        (target.brickRunLeg == null || target.brickRunLeg!.date == dateKey)) {
      return;
    }

    final existingWorkoutId =
        (target.garminWorkoutId?.trim().isNotEmpty == true)
            ? target.garminWorkoutId!.trim()
            : target.brickRunLeg?.garminWorkoutId?.trim();
    final existingScheduleId =
        (target.garminScheduleId?.trim().isNotEmpty == true)
            ? target.garminScheduleId!.trim()
            : target.brickRunLeg?.garminScheduleId?.trim();
    final hasGarminWorkout =
        existingWorkoutId != null && existingWorkoutId.isNotEmpty;
    final hasGarminSchedule =
        existingScheduleId != null && existingScheduleId.isNotEmpty;

    String? newScheduleId;
    DateTime? newSyncedAt;
    bool preserveGarminSync = false;

    if (dateChanged && hasGarminWorkout && hasGarminSchedule) {
      if (_session == null) {
        _planError =
            'Workout moved to $dateKey, but Garmin Connect is not signed in so the Garmin schedule could not be updated.';
        _garminSyncStatus = null;
      } else {
        _planError = null;
        try {
          await _withGarminSessionRetry(
            (s) => _garminService.deleteScheduledWorkout(
              s,
              scheduleId: existingScheduleId,
            ),
          );
          newScheduleId = await _withGarminSessionRetry(
            (s) => _garminService.scheduleWorkout(
              s,
              existingWorkoutId,
              newDate,
            ),
          );
          newSyncedAt = DateTime.now().toUtc();
          preserveGarminSync = true;
          _garminSyncStatus =
              'Rescheduled "${target.title}" on Garmin Connect to $dateKey.';
        } catch (e) {
          _planError =
              'Workout moved to $dateKey, but Garmin Connect reschedule failed: $e';
          _garminSyncStatus = null;
        }
      }
    } else if (dateChanged && (hasGarminWorkout || hasGarminSchedule)) {
      if (_session == null) {
        _planError =
            'Workout moved to $dateKey, but Garmin Connect is not signed in so stale Garmin sync state was cleared.';
        _garminSyncStatus = null;
      }
    }

    final updatedPlans = List<TrainingPlan>.from(_trainingPlans);
    bool changed = false;
    for (var i = 0; i < updatedPlans.length; i++) {
      final updated = _updateWorkoutInPlan(
        updatedPlans[i],
        workoutId,
        (w) {
          if (preserveGarminSync) {
            final updatedLeg = w.brickRunLeg?.copyWith(
              date: dateKey,
              garminWorkoutId: existingWorkoutId,
              garminScheduleId: newScheduleId,
              garminSyncedAt: newSyncedAt,
            );
            return w.copyWith(
              date: dateKey,
              garminWorkoutId: existingWorkoutId,
              garminScheduleId: newScheduleId,
              garminSyncedAt: newSyncedAt,
              brickRunLeg: updatedLeg,
            );
          }
          final updatedLeg = w.brickRunLeg?.copyWith(
            date: dateKey,
            clearGarminWorkoutId: dateChanged,
            clearGarminScheduleId: dateChanged,
            clearGarminSyncedAt: dateChanged,
          );
          return w.copyWith(
            date: dateKey,
            clearGarminWorkoutId: dateChanged,
            clearGarminScheduleId: dateChanged,
            clearGarminSyncedAt: dateChanged,
            brickRunLeg: updatedLeg,
          );
        },
      );
      if (updated != null) {
        updatedPlans[i] =
            WorkoutComplianceMatcher.matchPlan(updated, activities);
        changed = true;
        break;
      }
    }

    if (!changed) return;
    _trainingPlans = updatedPlans;
    _syncSelectedPlannedWorkout();
    _planUpdatedAt[found.plan.id] = DateTime.now().toUtc();
    await _persistTrainingPlans();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  ({int planIndex, TrainingPlan plan, PlannedWorkout workout})?
      _findWorkoutAcrossPlans(String workoutId) {
    for (var i = 0; i < _trainingPlans.length; i++) {
      final plan = _trainingPlans[i];
      final target = _findWorkoutInPlan(plan, workoutId);
      if (target != null) {
        return (planIndex: i, plan: plan, workout: target);
      }
    }
    return null;
  }

  Future<bool> syncWorkoutToGarmin(String workoutId) async {
    if (_trainingPlans.isEmpty || _isSyncingGarminWorkouts) return false;

    final found = _findWorkoutAcrossPlans(workoutId);
    if (found == null) {
      _planError = 'Workout not found in active training plans.';
      notifyListeners();
      return false;
    }

    final target = found.workout;
    if (!GarminWorkoutSerializer.isGarminPushable(target) ||
        target.scheduledDate == null) {
      _planError =
          'Workout "${target.title}" cannot be pushed to Garmin (Run, Swim, and Brick run legs only).';
      notifyListeners();
      return false;
    }

    if (target.isSyncedToGarmin) {
      return true;
    }

    if (_session == null) {
      _planError = 'Please sign in to Garmin Connect first.';
      notifyListeners();
      return false;
    }

    _isSyncingGarminWorkouts = true;
    _planError = null;
    notifyListeners();

    try {
      final zones = found.plan.config.zones;
      final updatedWorkout = await _pushSingleWorkoutToGarmin(target, zones);
      final currentPlanIdx =
          _trainingPlans.indexWhere((p) => p.id == found.plan.id);
      if (currentPlanIdx >= 0) {
        final updatedPlan = _updateWorkoutInPlan(
          _trainingPlans[currentPlanIdx],
          target.id,
          (_) => updatedWorkout,
        );
        if (updatedPlan != null) {
          final updatedPlans = List<TrainingPlan>.from(_trainingPlans);
          updatedPlans[currentPlanIdx] = updatedPlan;
          _trainingPlans = updatedPlans;
          _syncSelectedPlannedWorkout();
          await _persistTrainingPlans();
        }
      }
      return true;
    } catch (e) {
      _planError = e.toString();
      return false;
    } finally {
      _isSyncingGarminWorkouts = false;
      notifyListeners();
    }
  }

  Future<bool> removeWorkoutFromGarmin(String workoutId) async {
    if (_trainingPlans.isEmpty || _isSyncingGarminWorkouts) return false;

    final found = _findWorkoutAcrossPlans(workoutId);
    if (found == null) return false;

    final target = found.workout;
    final scheduleId =
        target.garminScheduleId ?? target.brickRunLeg?.garminScheduleId;
    final garminWorkoutId =
        target.garminWorkoutId ?? target.brickRunLeg?.garminWorkoutId;

    if ((scheduleId == null || scheduleId.trim().isEmpty) &&
        (garminWorkoutId == null || garminWorkoutId.trim().isEmpty)) {
      return true;
    }

    if (_session == null) {
      _planError = 'Please sign in to Garmin Connect first.';
      notifyListeners();
      return false;
    }

    _isSyncingGarminWorkouts = true;
    _planError = null;
    notifyListeners();

    try {
      await _withGarminSessionRetry(
        (s) => _garminService.deleteScheduledWorkout(
          s,
          scheduleId: scheduleId,
          workoutId: garminWorkoutId,
        ),
      );
      final currentPlanIdx =
          _trainingPlans.indexWhere((p) => p.id == found.plan.id);
      if (currentPlanIdx >= 0) {
        final updatedPlan = _updateWorkoutInPlan(
          _trainingPlans[currentPlanIdx],
          target.id,
          (w) => w.copyWith(
            clearGarminWorkoutId: true,
            clearGarminScheduleId: true,
            clearGarminSyncedAt: true,
            brickRunLeg: w.brickRunLeg?.copyWith(
              clearGarminWorkoutId: true,
              clearGarminScheduleId: true,
              clearGarminSyncedAt: true,
            ),
          ),
        );
        if (updatedPlan != null) {
          final updatedPlans = List<TrainingPlan>.from(_trainingPlans);
          updatedPlans[currentPlanIdx] = updatedPlan;
          _trainingPlans = updatedPlans;
          _syncSelectedPlannedWorkout();
          await _persistTrainingPlans();
        }
      }
      return true;
    } catch (e) {
      _planError = e.toString();
      return false;
    } finally {
      _isSyncingGarminWorkouts = false;
      notifyListeners();
    }
  }

  Future<int> syncUpcomingWorkoutsToGarmin({int days = 14}) async {
    if (_trainingPlans.isEmpty || _isSyncingGarminWorkouts || days <= 0) {
      return 0;
    }

    if (_session == null) {
      _planError = 'Please sign in to Garmin Connect first.';
      _garminSyncStatus = null;
      notifyListeners();
      return 0;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final horizon = DateTime(now.year, now.month, now.day + days);

    final eligible =
        <({String planId, AthleteZonesSnapshot zones, PlannedWorkout workout})>[];
    for (final plan in _trainingPlans) {
      for (final w in plan.allWorkouts) {
        if (w.status != WorkoutStatus.scheduled) continue;
        if (!GarminWorkoutSerializer.isGarminPushable(w)) continue;
        final alreadySynced =
            w.isSyncedToGarmin || (w.brickRunLeg?.isSyncedToGarmin ?? false);
        if (alreadySynced) continue;
        final d = w.scheduledDate;
        if (d == null) continue;
        if (!d.isBefore(today) && d.isBefore(horizon)) {
          eligible.add((planId: plan.id, zones: plan.config.zones, workout: w));
        }
      }
    }

    if (eligible.isEmpty) {
      _planError = null;
      _garminSyncStatus =
          'All upcoming pushable workouts (next $days days) are already synced to Garmin Connect.';
      notifyListeners();
      return 0;
    }

    _isSyncingGarminWorkouts = true;
    _planError = null;
    _garminSyncStatus = null;
    notifyListeners();

    int syncedCount = 0;
    int failedCount = 0;
    String? firstError;

    try {
      for (var i = 0; i < eligible.length; i++) {
        final entry = eligible[i];
        try {
          final pushed =
              await _pushSingleWorkoutToGarmin(entry.workout, entry.zones);
          final planIdx =
              _trainingPlans.indexWhere((p) => p.id == entry.planId);
          if (planIdx >= 0) {
            final updatedPlan = _updateWorkoutInPlan(
              _trainingPlans[planIdx],
              entry.workout.id,
              (_) => pushed,
            );
            if (updatedPlan != null) {
              final updatedPlans = List<TrainingPlan>.from(_trainingPlans);
              updatedPlans[planIdx] = updatedPlan;
              _trainingPlans = updatedPlans;
              _syncSelectedPlannedWorkout();
            }
          }
          syncedCount++;
        } catch (e) {
          failedCount++;
          firstError ??= e.toString();
          if (e is GarminAuthException || e is GarminUnauthorizedException) {
            failedCount += (eligible.length - i - 1);
            break;
          }
        }
      }
      if (syncedCount > 0) {
        await _persistTrainingPlans();
      }
      if (failedCount == 0) {
        _planError = null;
        _garminSyncStatus =
            'Synced $syncedCount workout${syncedCount == 1 ? '' : 's'} to Garmin Connect.';
      } else {
        _garminSyncStatus = syncedCount > 0
            ? 'Synced $syncedCount of ${eligible.length} workouts to Garmin Connect ($failedCount failed).'
            : null;
        _planError = syncedCount > 0
            ? 'Synced $syncedCount of ${eligible.length} workouts to Garmin Connect ($failedCount failed): $firstError'
            : 'Garmin workout sync failed: $firstError';
      }
      return syncedCount;
    } finally {
      _isSyncingGarminWorkouts = false;
      notifyListeners();
    }
  }

  Future<PlannedWorkout> _pushSingleWorkoutToGarmin(
    PlannedWorkout workout,
    AthleteZonesSnapshot zones,
  ) async {
    final payload = GarminWorkoutSerializer.serialize(workout, zones: zones);
    final createdId = await _withGarminSessionRetry(
      (s) => _garminService.createWorkout(s, payload),
    );

    final String scheduleId;
    try {
      scheduleId = await _withGarminSessionRetry(
        (s) => _garminService.scheduleWorkout(
          s,
          createdId,
          workout.scheduledDate!,
        ),
      );
    } catch (_) {
      try {
        await _withGarminSessionRetry(
          (s) => _garminService.deleteScheduledWorkout(s, workoutId: createdId),
        );
      } catch (_) {
        // Best-effort cleanup of orphaned template
      }
      rethrow;
    }

    final syncedAt = DateTime.now().toUtc();
    return workout.copyWith(
      garminWorkoutId: createdId,
      garminScheduleId: scheduleId,
      garminSyncedAt: syncedAt,
      brickRunLeg: workout.brickRunLeg?.copyWith(
        garminWorkoutId: createdId,
        garminScheduleId: scheduleId,
        garminSyncedAt: syncedAt,
      ),
    );
  }

  PlannedWorkout? _findWorkoutInPlan(TrainingPlan plan, String workoutId) {
    for (final week in plan.weeks) {
      for (final w in week.workouts) {
        if (w.id == workoutId) return w;
      }
    }
    return null;
  }

  TrainingPlan? _updateWorkoutInPlan(
    TrainingPlan plan,
    String workoutId,
    PlannedWorkout Function(PlannedWorkout) transform,
  ) {
    bool found = false;
    final updatedWeeks = plan.weeks.map((week) {
      bool weekChanged = false;
      final updatedWorkouts = week.workouts.map((w) {
        if (w.id == workoutId) {
          found = true;
          weekChanged = true;
          return transform(w);
        }
        return w;
      }).toList();
      return weekChanged ? week.copyWith(workouts: updatedWorkouts) : week;
    }).toList();

    if (!found) return null;
    return plan.copyWith(
      updatedAt: DateTime.now().toUtc(),
      weeks: updatedWeeks,
    );
  }

  bool _planContainsWorkout(TrainingPlan plan, String workoutId) {
    for (final w in plan.allWorkouts) {
      if (w.id == workoutId ||
          (w.brickRunLeg != null && w.brickRunLeg!.id == workoutId)) {
        return true;
      }
    }
    return false;
  }

  void _syncSelectedPlannedWorkout() {
    final selected = _selectedPlannedWorkout;
    if (selected == null || _trainingPlans.isEmpty) {
      _selectedPlannedWorkout = null;
      return;
    }
    for (final plan in _trainingPlans) {
      for (final w in plan.allWorkouts) {
        if (w.id == selected.id) {
          _selectedPlannedWorkout = w;
          return;
        }
        if (w.brickRunLeg != null && w.brickRunLeg!.id == selected.id) {
          _selectedPlannedWorkout = w.brickRunLeg;
          return;
        }
      }
    }
    _selectedPlannedWorkout = null;
  }

  Future<void> _reconcilePlanCompliance({required bool persistIfChanged}) async {
    if (_trainingPlans.isEmpty) return;
    final updatedPlans = List<TrainingPlan>.from(_trainingPlans);
    bool anyChanged = false;
    for (var i = 0; i < updatedPlans.length; i++) {
      final original = updatedPlans[i];
      final matched = WorkoutComplianceMatcher.matchPlan(original, activities);
      if (jsonEncode(matched.toJson()) != jsonEncode(original.toJson())) {
        updatedPlans[i] = matched;
        anyChanged = true;
      }
    }
    if (!anyChanged) return;

    _trainingPlans = updatedPlans;
    _syncSelectedPlannedWorkout();
    if (persistIfChanged) {
      try {
        await _persistTrainingPlans();
      } catch (_) {
        // Non-fatal persistence error
      }
    }
  }

  /// Signs out of Garmin Connect and clears all local cached tokens and data.
  Future<void> signOutGarmin() async {
    await _authStore.clear();
    await _dataCache.clear();
    _session = null;
    _garminSessionUpdatedAt = null;
    _garminSignedOutAt = DateTime.now().toUtc();
    _userProfile = null;
    _pendingMfa = null;
    _authError = null;
    _syncError = null;
    _lastSyncedAt = null;
    _searchQuery = '';
    _backfillGeneration++;
    _isBackfilling = false;
    _backfillComplete = false;
    _loadedPolylineIds.clear();
    activities = [];
    connectedDevices = [];
    pmcSeries = [];
    scheduledWorkouts = [];
    profile = const AthletePhysiologicalProfile();
    _selectedActivityId = null;
    _loadedSplitIds.clear();
    _lanSyncService?.scheduleDebouncedSync();
    notifyListeners();
  }

  static int _computeDaysRemaining(DateTime raceDate) {
    final now = DateTime.now();
    final todayUtc = DateTime.utc(now.year, now.month, now.day);
    final raceUtc = DateTime.utc(raceDate.year, raceDate.month, raceDate.day);
    return raceUtc.difference(todayUtc).inDays.clamp(0, 9999);
  }

  void addRaceTarget({
    required String name,
    required RaceTier tier,
    required DateTime raceDate,
    String focusDescription = '',
  }) {
    final daysRemaining = _computeDaysRemaining(raceDate);
    final Color color = switch (tier) {
      RaceTier.tierA => AppColors.swimPrimary,
      RaceTier.tierB => AppColors.bikeSecondary,
      RaceTier.tierC => AppColors.runTertiary,
    };
    raceTargets.add(
      RaceTarget(
        id: 'goal-${DateTime.now().millisecondsSinceEpoch}',
        name: name.trim(),
        tier: tier,
        raceDate: raceDate,
        countdownText: '$daysRemaining ${daysRemaining == 1 ? 'day' : 'days'}',
        daysRemaining: daysRemaining,
        focusDescription: focusDescription.trim().isEmpty
            ? DateFormat('MMM d, yyyy').format(raceDate)
            : focusDescription.trim(),
        blockProgress: (1.0 - (daysRemaining / 120.0)).clamp(0.05, 1.0),
        badgeColor: color,
      ),
    );
    raceTargets.sort((a, b) => a.raceDate.compareTo(b.raceDate));
    _raceGoalsUpdatedAt = DateTime.now().toUtc();
    _persistRaceGoals();
    notifyListeners();
    _lanSyncService?.scheduleDebouncedSync();
  }

  void removeRaceTarget(String id) {
    raceTargets.removeWhere((t) => t.id == id);
    _raceGoalsUpdatedAt = DateTime.now().toUtc();
    _persistRaceGoals();
    notifyListeners();
    _lanSyncService?.scheduleDebouncedSync();
  }

  List<Map<String, dynamic>> _serializeRaceGoals() {
    return raceTargets
        .map((t) => {
              'id': t.id,
              'name': t.name,
              'tier': t.tier.name,
              'raceDate': t.raceDate.toIso8601String(),
              'focusDescription': t.focusDescription,
            })
        .toList();
  }

  Future<void> _persistRaceGoals() async {
    await _authStore.saveGoals(_serializeRaceGoals());
  }

  List<RaceTarget> _parseRaceGoals(List<Map<String, dynamic>> raw) {
    final loaded = <RaceTarget>[];
    for (final item in raw) {
      final name = item['name']?.toString() ?? '';
      final dateStr = item['raceDate']?.toString();
      final raceDate = dateStr != null ? DateTime.tryParse(dateStr) : null;
      if (name.isEmpty || raceDate == null) continue;
      final tierName = item['tier']?.toString() ?? 'tierA';
      final tier = RaceTier.values.firstWhere(
        (t) => t.name == tierName,
        orElse: () => RaceTier.tierA,
      );
      final daysRemaining = _computeDaysRemaining(raceDate);
      final color = switch (tier) {
        RaceTier.tierA => AppColors.swimPrimary,
        RaceTier.tierB => AppColors.bikeSecondary,
        RaceTier.tierC => AppColors.runTertiary,
      };
      final desc = item['focusDescription']?.toString() ?? '';
      loaded.add(
        RaceTarget(
          id: item['id']?.toString() ?? 'goal-${loaded.length}',
          name: name,
          tier: tier,
          raceDate: raceDate,
          countdownText: '$daysRemaining ${daysRemaining == 1 ? 'day' : 'days'}',
          daysRemaining: daysRemaining,
          focusDescription: desc.isEmpty ? DateFormat('MMM d, yyyy').format(raceDate) : desc,
          blockProgress: (1.0 - (daysRemaining / 120.0)).clamp(0.05, 1.0),
          badgeColor: color,
        ),
      );
    }
    loaded.sort((a, b) => a.raceDate.compareTo(b.raceDate));
    return loaded;
  }

  Future<void> _loadSavedRaceGoals() async {
    final raw = await _authStore.loadGoals();
    if (raw.isEmpty) return;
    final loaded = _parseRaceGoals(raw);
    raceTargets = loaded;
    if (loaded.isNotEmpty) {
      _raceGoalsUpdatedAt ??= DateTime.now().toUtc();
    }
    notifyListeners();
  }

  void _rebuildWeeklyScheduleFromActivities() {
    final now = DateTime.now();
    // Monday of current week (calendar arithmetic avoids DST shift)
    final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
    final sundayEnd = DateTime(monday.year, monday.month, monday.day + 7);
    const dayKeys = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

    scheduledWorkouts = activities
        .where((a) => !a.timestamp.isBefore(monday) && a.timestamp.isBefore(sundayEnd))
        .map((a) {
          final dayKey = dayKeys[(a.timestamp.weekday - 1).clamp(0, 6)];
          final tssVal = a.tss?.round() ?? ((a.durationSeconds / 3600.0) * 50.0).round();
          final distText = a.distanceKm > 0
              ? ' • ${UnitFormatter.formatDistance(a.distanceKm, _unitSystem, discipline: a.discipline)}'
              : '';
          final paceText = (a.distanceKm > 0 && a.durationSeconds > 0)
              ? UnitFormatter.formatPaceFromDistanceAndDuration(
                  a.discipline,
                  a.distanceKm,
                  a.durationSeconds,
                  _unitSystem,
                )
              : a.avgSpeedOrPace;
          final resolvedPace = paceText == '—' && a.avgSpeedOrPace.isNotEmpty
              ? a.avgSpeedOrPace
              : paceText;
          return ScheduledWorkout(
            id: a.id,
            title: a.title,
            discipline: a.discipline,
            durationText: '${a.movingTime}$distText',
            tss: tssVal,
            prescription: a.avgHr > 0 ? 'Avg HR ${a.avgHr} bpm • $resolvedPace' : resolvedPace,
            isCompleted: true,
            adherencePercent: 100.0,
            dayOfWeek: dayKey,
            dateText: DateFormat('MMM d').format(a.timestamp),
          );
        })
        .toList();
  }

  /// Checks GitHub Releases for a newer macOS version of Pulse.
  Future<bool> checkForUpdates({bool silent = false}) async {
    if (_isCheckingForUpdates || _isInstallingUpdate) return false;
    _isCheckingForUpdates = true;
    if (!silent) {
      _updateError = null;
      _updateStatusMessage = 'Checking GitHub Releases…';
    }
    notifyListeners();

    try {
      final info = await _updateService.checkForUpdate();
      _availableUpdate = info;
      _hasCheckedUpdates = true;
      _updateError = null;
      _updateStatusMessage = info != null
          ? 'Update available: ${info.tagName}'
          : (silent ? null : 'Pulse v$appVersion is up to date.');
      return info != null;
    } catch (e) {
      if (!silent) {
        _updateError = e.toString();
        _updateStatusMessage = null;
      }
      return false;
    } finally {
      _isCheckingForUpdates = false;
      notifyListeners();
    }
  }

  /// Downloads and installs [_availableUpdate] in-place, preserving all user
  /// data in Application Support, then relaunches Pulse.
  Future<void> installAvailableUpdate() async {
    final info = _availableUpdate;
    if (info == null || _isInstallingUpdate) return;

    _isInstallingUpdate = true;
    _updateError = null;
    _updateDownloadProgress = 0.02;
    _updateStatusMessage = 'Preparing update ${info.tagName}…';
    notifyListeners();

    try {
      await _updateService.downloadAndInstallUpdate(
        info,
        onProgress: (progress, status) {
          _updateDownloadProgress = progress;
          _updateStatusMessage = status;
          notifyListeners();
        },
      );
    } catch (e) {
      _updateError = e.toString();
      _updateStatusMessage = null;
      _isInstallingUpdate = false;
      notifyListeners();
    }
  }

  // ── Local Wi-Fi (LAN) Peer-to-Peer Sync ─────────────────────────────────

  void _onLanSyncChanged() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  Future<void> _startLanSync() async {
    final service = _lanSyncService;
    if (service == null || _isDisposed) return;
    try {
      await service.start();
    } catch (_) {
      // Non-fatal in environments without LAN permissions or sockets.
    }
  }

  Future<void> pairWithPeer(SyncPeer peer) async {
    final service = _lanSyncService;
    if (service == null) return;
    if (!service.isRunning) {
      await service.start();
    }
    await service.requestPairing(peer);
  }

  Future<bool> confirmPendingPairing() async {
    final service = _lanSyncService;
    if (service == null) return false;
    final paired = await service.confirmPendingPairing();
    if (paired) {
      unawaited(syncWithAllOnlinePeers());
    }
    return paired;
  }

  Future<void> declinePendingPairing() async {
    await _lanSyncService?.declinePendingPairing();
  }

  Future<void> syncWithPeer(SyncPeer peer) async {
    final service = _lanSyncService;
    if (service == null) return;
    if (!service.isRunning) {
      await service.start();
    }
    try {
      await service.syncWithPeer(peer);
    } catch (_) {
      // Error is captured by LanSyncService.lastError and surfaced via listeners.
    }
  }

  Future<void> syncWithAllOnlinePeers() async {
    final service = _lanSyncService;
    if (service == null || !service.isRunning) return;
    await service.syncWithAllOnlinePeers();
  }

  Future<void> unpairPeer(String deviceId) async {
    await _lanSyncService?.unpairPeer(deviceId);
  }

  Future<void> onAppResumed() async {
    final service = _lanSyncService;
    if (service == null || _isDisposed) return;
    if (!service.isRunning) {
      await _startLanSync();
    }
    await syncWithAllOnlinePeers();
  }

  Future<SyncBundle> _buildLocalSyncBundle() async {
    GarminSession? garminSession = _session;
    GarminUserProfile? garminProfile = _userProfile;
    if (garminSession == null && _garminSignedOutAt == null) {
      final stored = await _authStore.load();
      if (stored != null) {
        garminSession = stored.session;
        garminProfile = stored.profile;
      }
    }

    StravaSession? stravaSession = _stravaSession;
    if (stravaSession == null && _stravaSignedOutAt == null) {
      stravaSession = await _stravaStore.load();
    }

    final service = _lanSyncService;
    final planUpdatedAt = <String, DateTime>{
      for (final plan in _trainingPlans)
        plan.id: _planUpdatedAt[plan.id] ?? plan.updatedAt,
    };

    return SyncBundle(
      deviceId: service?.deviceId ?? '',
      deviceName: localDeviceName,
      platform: service?.platform ?? (Platform.isIOS ? 'iOS' : 'macOS'),
      generatedAt: DateTime.now().toUtc(),
      telemetrySnapshot: CachedTelemetrySnapshot(
        activities: activities,
        connectedDevices: connectedDevices,
        profile: profile,
        stravaActivities: _stravaActivities,
        stravaEnrichments: _stravaEnrichments,
        lastSyncedAt: _lastSyncedAt,
      ),
      trainingPlans: List<TrainingPlan>.from(_trainingPlans),
      planUpdatedAt: planUpdatedAt,
      deletedPlanTombstones: Map<String, DateTime>.from(_deletedPlanTombstones),
      garminSession: SyncSessionEnvelope(
        sessionJson: garminSession != null
            ? {
                'session': garminSession.toJson(),
                if (garminProfile != null) 'profile': garminProfile.toJson(),
              }
            : null,
        updatedAt: _garminSessionUpdatedAt,
        signedOutAt: _garminSignedOutAt,
      ),
      stravaSession: SyncSessionEnvelope(
        sessionJson: stravaSession?.toJson(),
        updatedAt: _stravaSessionUpdatedAt,
        signedOutAt: _stravaSignedOutAt,
      ),
      preferences: SyncPreferences(
        isDarkMode: _isDarkMode,
        useMetricUnits: _unitSystem == UnitSystem.metric,
        updatedAt: _preferencesUpdatedAt,
      ),
      raceGoals: _serializeRaceGoals(),
      raceGoalsUpdatedAt: _raceGoalsUpdatedAt,
    );
  }

  Future<ConsolidationResult> _handleRemoteSyncBundle(
    SyncBundle remoteBundle,
  ) async {
    final localBundle = await _buildLocalSyncBundle();
    final result = SyncConsolidator.consolidate(
      local: localBundle,
      remote: remoteBundle,
    );
    if (result.localChanged) {
      await _applyMergedSyncBundle(result.mergedBundle, result);
    }
    return result;
  }

  Future<void> _applyMergedSyncBundle(
    SyncBundle merged,
    ConsolidationResult result,
  ) async {
    final snap = merged.telemetrySnapshot;
    activities = List<Activity>.from(snap.activities);
    connectedDevices = List<ConnectedDevice>.from(snap.connectedDevices);
    _stravaActivities = List<StravaActivityEnrichment>.from(
      snap.stravaActivities,
    );
    _stravaEnrichments = Map<String, StravaActivityEnrichment>.from(
      snap.stravaEnrichments,
    );
    _lastSyncedAt = snap.lastSyncedAt;

    if (activities.isNotEmpty) {
      final loadStats = TrainingLoadCalculator.computeFromActivities(activities);
      pmcSeries = loadStats.pmcSeries;
      profile = AthletePhysiologicalProfile(
        acwrRatio: loadStats.acwr ?? snap.profile.acwrRatio,
        acwrStatus: loadStats.acwrStatus ?? snap.profile.acwrStatus,
        ctlFitness: loadStats.ctl ?? snap.profile.ctlFitness,
        atlFatigue: loadStats.atl ?? snap.profile.atlFatigue,
        tsbForm: loadStats.tsb ?? snap.profile.tsbForm,
        restingHr: snap.profile.restingHr,
        hrvMs: snap.profile.hrvMs,
        ftpWatts: snap.profile.ftpWatts,
        weightKg: snap.profile.weightKg,
        vo2MaxEst: snap.profile.vo2MaxEst,
        enduranceScore: snap.profile.enduranceScore,
        hillScore: snap.profile.hillScore,
        dailySteps: snap.profile.dailySteps,
        activeCalories: snap.profile.activeCalories,
      );
    } else {
      pmcSeries = [];
      profile = snap.profile;
    }
    _rebuildWeeklyScheduleFromActivities();

    try {
      await _dataCache.save(snap);
    } catch (_) {}

    _trainingPlans = List<TrainingPlan>.from(merged.trainingPlans);
    _planUpdatedAt
      ..clear()
      ..addAll(merged.planUpdatedAt);
    _deletedPlanTombstones
      ..clear()
      ..addAll(merged.deletedPlanTombstones);
    if (_selectedPlanId == null ||
        !_trainingPlans.any((p) => p.id == _selectedPlanId)) {
      _selectedPlanId =
          _trainingPlans.isNotEmpty ? _trainingPlans.first.id : null;
    }
    _syncSelectedPlannedWorkout();
    await _reconcilePlanCompliance(persistIfChanged: false);
    try {
      await _persistTrainingPlans();
    } catch (_) {}

    final mergedGarmin = merged.garminSession;
    if (mergedGarmin != null) {
      if (mergedGarmin.hasSession) {
        final raw = mergedGarmin.sessionJson!;
        final sessionMap = raw['session'] is Map
            ? Map<String, dynamic>.from(raw['session'] as Map)
            : raw;
        try {
          final parsedSession = GarminSession.fromJson(sessionMap);
          final profileMap = raw['profile'] is Map
              ? Map<String, dynamic>.from(raw['profile'] as Map)
              : null;
          final parsedProfile = profileMap != null
              ? GarminUserProfile.fromJson(profileMap)
              : _userProfile;
          _session = parsedSession;
          _userProfile = parsedProfile;
          _authError = null;
          _syncError = null;
          _pendingMfa = null;
          _garminSessionUpdatedAt =
              mergedGarmin.updatedAt ?? DateTime.now().toUtc();
          _garminSignedOutAt = null;
          await _authStore.save(parsedSession, profile: parsedProfile);
        } catch (_) {}
      } else if (mergedGarmin.signedOutAt != null && _session != null) {
        _session = null;
        _userProfile = null;
        _garminSessionUpdatedAt = null;
        _garminSignedOutAt = mergedGarmin.signedOutAt;
        await _authStore.clear();
      }
    }

    final mergedStrava = merged.stravaSession;
    if (mergedStrava != null) {
      if (mergedStrava.hasSession) {
        try {
          final parsedStrava = StravaSession.fromJson(mergedStrava.sessionJson!);
          _stravaSession = parsedStrava;
          _stravaError = null;
          _stravaSessionUpdatedAt =
              mergedStrava.updatedAt ?? DateTime.now().toUtc();
          _stravaSignedOutAt = null;
          await _stravaStore.save(parsedStrava);
        } catch (_) {}
      } else if (mergedStrava.signedOutAt != null && _stravaSession != null) {
        _stravaSession = null;
        _stravaSessionUpdatedAt = null;
        _stravaSignedOutAt = mergedStrava.signedOutAt;
        await _stravaStore.clear();
      }
    }

    final mergedPrefs = merged.preferences;
    if (mergedPrefs != null) {
      if (mergedPrefs.isDarkMode != null &&
          mergedPrefs.isDarkMode != _isDarkMode) {
        _isDarkMode = mergedPrefs.isDarkMode!;
        AppColors.isDark = _isDarkMode;
      }
      if (mergedPrefs.useMetricUnits != null) {
        final targetUnit = mergedPrefs.useMetricUnits!
            ? UnitSystem.metric
            : UnitSystem.imperial;
        if (targetUnit != _unitSystem) {
          _unitSystem = targetUnit;
          _rebuildWeeklyScheduleFromActivities();
        }
      }
      _preferencesUpdatedAt = mergedPrefs.updatedAt;
    }

    if (merged.raceGoals.isNotEmpty || merged.raceGoalsUpdatedAt != null) {
      raceTargets = _parseRaceGoals(merged.raceGoals);
      _raceGoalsUpdatedAt = merged.raceGoalsUpdatedAt;
      try {
        await _persistRaceGoals();
      } catch (_) {}
    }

    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _backfillGeneration++;
    _chatGptAuthGeneration++;
    _lanSyncService?.removeListener(_onLanSyncChanged);
    _lanSyncService?.dispose();
    super.dispose();
  }
}
