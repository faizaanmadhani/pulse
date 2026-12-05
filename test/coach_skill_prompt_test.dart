import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_training_hub/models/training_plan.dart';
import 'package:pulse_training_hub/services/chatgpt_service.dart';
import 'package:pulse_training_hub/utils/athlete_context_builder.dart';
import 'package:pulse_training_hub/utils/coach_skill_prompt.dart';
import 'package:pulse_training_hub/utils/unit_formatter.dart';

void main() {
  group('CoachSkillBuilder.buildSkillMarkdown', () {
    test('includes Step 0 Slack MCP server detection and mileage log instructions', () {
      final markdown = CoachSkillBuilder.buildSkillMarkdown();

      expect(markdown, contains('name: pulse-ai-triathlon-coach'));
      expect(markdown, contains('Step 0'));
      expect(markdown, contains('Slack MCP'));
      expect(markdown, contains('mileage'));
      expect(markdown, contains('workout check-ins'));
      expect(markdown, contains('If Slack MCP is not available'));
    });

    test('includes interactive intake questions for level, mileage, race/date, and triathlon legs', () {
      final markdown = CoachSkillBuilder.buildSkillMarkdown();

      expect(markdown, contains('Step 1'));
      expect(markdown, contains('Training Level & Experience'));
      expect(markdown, contains('Beginner, Intermediate, or Advanced'));
      expect(markdown, contains('Current & Target Weekly Volume'));
      expect(markdown, contains('weekly mileage/hours'));
      expect(markdown, contains('Target Race & Date'));
      expect(markdown, contains('target race date'));
      expect(markdown, contains('Preferred Long & Rest Days'));
      expect(markdown, contains('Strongest & Weakest Legs'));
      expect(markdown, contains('Swim, Bike, and Run'));
    });

    test('injects grounded Garmin CTL/ATL/TSB and zones when athleteContext is provided', () {
      final context = AthleteContext(
        asOfDate: DateTime(2026, 12, 5),
        zones: const AthleteZonesSnapshot(
          lthr: 168,
          runThresholdPaceSecPerKm: 255,
          swimCssSecPer100m: 105,
          bikeFtpWatts: 265,
        ),
        ctl: 64.2,
        atl: 71.5,
        tsb: -7.3,
        acwr: 1.11,
        acwrStatus: 'Optimal',
        restingHr: 48,
        hrvMs: 62,
        vo2MaxEst: 56.4,
        avgWeeklyHours4w: 8.5,
        avgWeeklyHours12w: 7.8,
      );

      final markdown = CoachSkillBuilder.buildSkillMarkdown(
        athleteContext: context,
        unitSystem: UnitSystem.metric,
      );

      expect(markdown, contains('Synced Garmin Fitness & Zone Context'));
      expect(markdown, contains('CTL 64.2'));
      expect(markdown, contains('ATL 71.5'));
      expect(markdown, contains('TSB -7.3'));
      expect(markdown, contains('LTHR 168'));
      expect(markdown, contains('265'));
      expect(markdown, contains('metric (km, m, min/km)'));
    });

    test('shows fallback Garmin context prompt when athleteContext is null and supports imperial units', () {
      final markdown = CoachSkillBuilder.buildSkillMarkdown(
        athleteContext: null,
        unitSystem: UnitSystem.imperial,
      );

      expect(markdown, contains('No synced Garmin telemetry was provided'));
      expect(markdown, contains('imperial (mi, yd, min/mi)'));
    });

    test('includes Pulse sports-science rules and embedded JSON schema', () {
      final markdown = CoachSkillBuilder.buildSkillMarkdown();

      expect(markdown, contains('Run & Swim 4 Archetypes'));
      expect(markdown, contains('`intervals`, `threshold`, `easy`, or `long`'));
      expect(markdown, contains('Cycling / Zwift Prescriptions'));
      expect(markdown, contains('`discipline: "indoorBike"`, `archetype: "zwiftRide"`'));
      expect(markdown, contains('Brick Workouts'));
      expect(markdown, contains('estimatedDurationMinutes <= 30'));

      final expectedSchema = jsonEncode(ChatGptService.trainingPlanJsonSchema());
      expect(markdown, contains('```json\n$expectedSchema\n```'));
    });
  });
}
