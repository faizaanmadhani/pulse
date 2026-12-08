import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pulse_training_hub/components/mobile_shell.dart';
import 'package:pulse_training_hub/main.dart';
import 'package:pulse_training_hub/models/activity.dart';
import 'package:pulse_training_hub/models/training_plan.dart';
import 'package:pulse_training_hub/services/chatgpt_auth_store.dart';
import 'package:pulse_training_hub/services/garmin_auth_store.dart';
import 'package:pulse_training_hub/services/garmin_service.dart';
import 'package:pulse_training_hub/services/local_data_cache.dart';
import 'package:pulse_training_hub/services/strava_auth_store.dart';
import 'package:pulse_training_hub/services/training_plan_store.dart';
import 'package:pulse_training_hub/state/app_state.dart';
import 'package:pulse_training_hub/utils/responsive.dart';
import 'package:pulse_training_hub/views/activity_detail_view.dart';
import 'package:pulse_training_hub/views/scheduled_workout_detail_view.dart';

const String _screenshotDir =
    '/Users/faizaan/.gemini/antigravity/brain/5456c275-0b1f-4d50-b450-c376e6dfd907';

class _InMemoryDataCache extends LocalDataCache {
  CachedTelemetrySnapshot? _snapshot;

  @override
  Future<void> save(CachedTelemetrySnapshot snapshot) async {
    _snapshot = snapshot;
  }

  @override
  Future<CachedTelemetrySnapshot?> load() async => _snapshot;

  @override
  Future<void> clear() async {
    _snapshot = null;
  }
}

class _InMemoryAuthStore extends GarminAuthStore {
  GarminSession? _session;
  GarminUserProfile? _profile;
  List<Map<String, dynamic>> _goals = [];

  @override
  Future<void> save(GarminSession session, {GarminUserProfile? profile}) async {
    _session = session;
    if (profile != null) _profile = profile;
  }

  @override
  Future<({GarminSession session, GarminUserProfile? profile})?> load() async {
    if (_session == null) return null;
    return (session: _session!, profile: _profile);
  }

  @override
  Future<void> saveGoals(List<Map<String, dynamic>> goals) async {
    _goals = List<Map<String, dynamic>>.from(goals);
  }

  @override
  Future<List<Map<String, dynamic>>> loadGoals() async =>
      List<Map<String, dynamic>>.from(_goals);

  @override
  Future<void> clear() async {
    _session = null;
    _profile = null;
  }
}

class _InMemoryStravaAuthStore extends StravaAuthStore {
  StravaSession? _session;

  @override
  Future<void> save(StravaSession session) async => _session = session;

  @override
  Future<StravaSession?> load() async => _session;

  @override
  Future<void> clear() async => _session = null;
}

class _InMemoryChatGptAuthStore extends ChatGptAuthStore {
  ChatGptSession? _session;

  @override
  Future<void> save(ChatGptSession session) async => _session = session;

  @override
  Future<ChatGptSession?> load() async => _session;

  @override
  Future<void> clear() async => _session = null;
}

class _InMemoryTrainingPlanStore extends TrainingPlanStore {
  TrainingPlanSnapshot? _snapshot;

  @override
  Future<void> save(
    TrainingPlan? plan, [
    List<CoachMessage> messages = const [],
  ]) async {
    _snapshot = TrainingPlanSnapshot(
      plan: plan,
      messages: List<CoachMessage>.from(messages),
    );
  }

  @override
  Future<void> savePlans(
    List<TrainingPlan> plans, [
    List<CoachMessage> messages = const [],
  ]) async {
    _snapshot = TrainingPlanSnapshot(
      plans: List<TrainingPlan>.from(plans),
      messages: List<CoachMessage>.from(messages),
    );
  }

  @override
  Future<TrainingPlanSnapshot?> load() async => _snapshot;

  @override
  Future<void> clear() async => _snapshot = null;
}

MockClient _buildMockGarminClient() {
  final now = DateTime.now();
  String fmtTs(int daysAgo, int hour) {
    final d = now.subtract(Duration(days: daysAgo));
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')} '
        '${hour.toString().padLeft(2, '0')}:00:00';
  }

  return MockClient((request) async {
    final url = request.url.toString();
    if (url.contains('oauth_consumer.json')) {
      return http.Response(
          jsonEncode({'consumer_key': 'ck', 'consumer_secret': 'cs'}), 200);
    }
    if (url.contains('/sso/embed')) return http.Response('', 200);
    if (url.contains('/sso/signin') && request.method == 'GET') {
      return http.Response('<input name="_csrf" value="tok">', 200);
    }
    if (url.contains('/sso/signin') && request.method == 'POST') {
      return http.Response(
        '<html><head><title>Success</title></head><body>embed?ticket=ST-OK</body></html>',
        200,
      );
    }
    if (url.contains('/oauth/preauthorized')) {
      return http.Response('oauth_token=t1&oauth_token_secret=s1', 200);
    }
    if (url.contains('/oauth/exchange/user/2.0')) {
      return http.Response(
          jsonEncode({'access_token': 'acc1', 'expires_in': 3600}), 200);
    }
    if (url.contains('/socialProfile')) {
      return http.Response(
        jsonEncode({'displayName': 'alex_runner', 'fullName': 'Alex Rivera'}),
        200,
      );
    }
    if (url.contains('/search/activities')) {
      return http.Response(
        jsonEncode([
          {
            'activityId': 901,
            'activityName': 'Charles River Tempo Run',
            'activityType': {'typeKey': 'running'},
            'startTimeLocal': fmtTs(1, 7),
            'distance': 11200.0,
            'duration': 2850.0,
            'averageSpeed': 3.93,
            'averageHR': 156,
            'elevationGain': 64.0,
            'calories': 720,
            'locationName': 'Boston, MA',
          },
          {
            'activityId': 902,
            'activityName': 'Morning Endurance Ride',
            'activityType': {'typeKey': 'road_biking'},
            'startTimeLocal': fmtTs(2, 8),
            'distance': 42000.0,
            'duration': 4500.0,
            'averageSpeed': 9.33,
            'averageHR': 142,
            'avgPower': 230,
            'normPower': 242,
            'elevationGain': 410.0,
            'calories': 1050,
            'locationName': 'Concord, MA',
          },
          {
            'activityId': 903,
            'activityName': '2500m Threshold Swim',
            'activityType': {'typeKey': 'lap_swimming'},
            'startTimeLocal': fmtTs(3, 6),
            'distance': 2500.0,
            'duration': 2400.0,
            'averageSpeed': 1.04,
            'averageHR': 134,
            'calories': 440,
          },
          {
            'activityId': 904,
            'activityName': 'Triathlon Core & Posterior Chain',
            'activityType': {'typeKey': 'strength_training'},
            'startTimeLocal': fmtTs(4, 17),
            'distance': 0.0,
            'duration': 2700.0,
            'averageHR': 122,
            'calories': 360,
          },
        ]),
        200,
      );
    }
    if (url.contains('/deviceregistration/devices')) {
      return http.Response(
        jsonEncode([
          {
            'deviceId': '999',
            'productDisplayName': 'Forerunner 965',
            'deviceTypeName': 'Watch',
            'currentFirmwareVersion': '20.26',
          },
          {
            'deviceId': '1000',
            'productDisplayName': 'Edge 1040 Solar',
            'deviceTypeName': 'Bike Computer',
            'currentFirmwareVersion': '21.18',
          },
        ]),
        200,
      );
    }
    if (url.contains('/usersummary/daily/')) {
      return http.Response(
          jsonEncode({'restingHeartRate': 47, 'totalSteps': 10420}), 200);
    }
    if (url.contains('/hrv-service/hrv/')) {
      return http.Response(
          jsonEncode({'hrvSummary': {'lastNightAvg': 71}}), 200);
    }
    if (url.contains('/maxmet/latest/')) {
      return http.Response(
          jsonEncode([
            {'generic': {'vo2MaxPreciseValue': 55.4}}
          ]),
          200);
    }
    return http.Response('[]', 200);
  });
}

TrainingPlan _buildSamplePlan() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  final todayKey = PlannedWorkout.formatLocalDate(today);
  final tomorrowKey = PlannedWorkout.formatLocalDate(tomorrow);

  return TrainingPlan(
    id: 'plan_mobile_1',
    name: 'Oceanside 70.3 Build',
    createdAt: DateTime.utc(2026, 11, 20),
    updatedAt: DateTime.utc(2026, 11, 20),
    config: const TrainingPlanConfig(
      raceName: 'Spring 70.3',
      raceDistance: '70.3',
      raceDate: '2027-04-04',
      weeklyHoursBudget: 9.5,
      longRunDay: 'Sunday',
      longRideDay: 'Saturday',
      restDay: 'Friday',
      limiterSport: 'Swim',
    ),
    coachOverview: 'Polarized build emphasizing swim CSS and brick transitions.',
    weeks: [
      TrainingWeek(
        weekNumber: 1,
        startDate: todayKey,
        phaseName: 'Base',
        focusSummary: 'Aerobic base & pacing discipline',
        targetHours: 8.5,
        targetTss: 420,
        workouts: [
          PlannedWorkout(
            id: 'wo_run_1',
            date: todayKey,
            title: 'Threshold Cruise Intervals',
            discipline: SportDiscipline.run,
            archetype: WorkoutArchetype.threshold,
            estimatedDurationMinutes: 45,
            estimatedDistanceKm: 9.0,
            estimatedTss: 62,
            blocks: const [
              WorkoutBlock(
                step: WorkoutStep(
                  kind: StepKind.warmup,
                  endCondition: StepEndCondition.time,
                  endValue: 600,
                  targetKind: StepTargetKind.heartRateZone,
                  targetLow: 2,
                  targetHigh: 2,
                ),
              ),
              WorkoutBlock(
                repeatCount: 3,
                steps: [
                  WorkoutStep(
                    kind: StepKind.interval,
                    endCondition: StepEndCondition.time,
                    endValue: 480,
                    targetKind: StepTargetKind.paceMps,
                    targetLow: 3.7,
                    targetHigh: 3.9,
                  ),
                  WorkoutStep(
                    kind: StepKind.recovery,
                    endCondition: StepEndCondition.time,
                    endValue: 120,
                    targetKind: StepTargetKind.none,
                  ),
                ],
              ),
            ],
          ),
          PlannedWorkout(
            id: 'wo_bike_2',
            date: tomorrowKey,
            title: 'Endurance Aerobic Ride',
            discipline: SportDiscipline.bike,
            archetype: WorkoutArchetype.long,
            estimatedDurationMinutes: 90,
            estimatedTss: 78,
          ),
        ],
      ),
    ],
  );
}

Future<void> _loadCrispFonts() async {
  final sfnsFile = File('/System/Library/Fonts/SFNS.ttf');
  if (await sfnsFile.exists()) {
    final bytes = await sfnsFile.readAsBytes();
    final loader = FontLoader('.AppleSystemUIFont');
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  try {
    final cupertinoBytes =
        await rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf');
    final cupertinoLoader = FontLoader('packages/cupertino_icons/CupertinoIcons');
    cupertinoLoader.addFont(Future.value(cupertinoBytes));
    await cupertinoLoader.load();
  } catch (_) {
    // Ignore if asset path differs in a non-standard environment.
  }
}

Future<void> _captureScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData != null) {
      final outDir = Directory(_screenshotDir);
      if (!await outDir.exists()) {
        await outDir.create(recursive: true);
      }
      final file = File('$_screenshotDir/$filename');
      await file.writeAsBytes(byteData.buffer.asUint8List());
    }
  });
}

void main() {
  testWidgets(
      'iPhone 17 Pro (402x874) renders MobileShell and all 9 views with zero overflow & captures screenshots',
      (WidgetTester tester) async {
    await tester.runAsync(_loadCrispFonts);

    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final appState = AppState(
      garminService: GarminService(client: _buildMockGarminClient()),
      authStore: _InMemoryAuthStore(),
      dataCache: _InMemoryDataCache(),
      stravaStore: _InMemoryStravaAuthStore(),
      chatGptAuthStore: _InMemoryChatGptAuthStore(),
      trainingPlanStore: _InMemoryTrainingPlanStore(),
      autoRestoreSession: false,
    );

    final signedIn = await appState.signInWithGarmin(
      email: 'alex@example.com',
      password: 'secret',
    );
    expect(signedIn, isTrue);
    await appState.applyGeneratedPlan(_buildSamplePlan());

    final screenshotKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: screenshotKey,
        child: PulseTrainingApp(appState: appState),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MobileShell), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _captureScreenshot(tester, screenshotKey, 'mobile_dashboard.png');

    // 1. Calendar (Month, Week, Day)
    await tester.tap(find.text('Calendar').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureScreenshot(tester, screenshotKey, 'mobile_calendar.png');

    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 2. Training Plan
    await tester.tap(find.text('Plan').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureScreenshot(tester, screenshotKey, 'mobile_training_plan.png');

    // 3. Analytics
    await tester.tap(find.text('Analytics').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureScreenshot(tester, screenshotKey, 'mobile_analytics.png');

    // 4. Activities (Feed & Mobile List)
    await tester.tap(find.text('Activities').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureScreenshot(tester, screenshotKey, 'mobile_activities.png');

    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Activity Detail
    appState.setSelectedActivityId(appState.activities.first.id);
    await tester.pumpAndSettle();
    expect(find.byType(ActivityDetailView), findsOneWidget);
    expect(tester.takeException(), isNull);
    appState.setSelectedActivityId(null);
    await tester.pumpAndSettle();

    // 5. Strength
    appState.setNavIndex(5);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 6. Devices (via top bar Devices icon button)
    await tester.tap(find.byTooltip('Devices'));
    await tester.pumpAndSettle();
    expect(appState.currentNavIndex, 6);
    expect(tester.takeException(), isNull);
    await _captureScreenshot(tester, screenshotKey, 'mobile_devices.png');

    // ScheduledWorkoutDetailView
    appState.selectPlannedWorkout(appState.allScheduledWorkouts.first);
    await tester.pumpAndSettle();
    expect(find.byType(ScheduledWorkoutDetailView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'iPhone 18 Pro (440x956) and Responsive helpers behave accurately',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(440, 956);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final appState = AppState(
      garminService: GarminService(client: _buildMockGarminClient()),
      authStore: _InMemoryAuthStore(),
      dataCache: _InMemoryDataCache(),
      stravaStore: _InMemoryStravaAuthStore(),
      chatGptAuthStore: _InMemoryChatGptAuthStore(),
      trainingPlanStore: _InMemoryTrainingPlanStore(),
      autoRestoreSession: false,
    );

    await tester.pumpWidget(PulseTrainingApp(appState: appState));
    await tester.pumpAndSettle();

    expect(find.byType(MobileShell), findsOneWidget);
    final ctx = tester.element(find.byType(MobileShell));
    expect(Responsive.isCompact(ctx), isTrue);
    expect(Responsive.isPhone(ctx), isTrue);
    expect(
      Responsive.pagePadding(ctx),
      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
    expect(tester.takeException(), isNull);
  });
}
