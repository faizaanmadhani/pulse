import 'dart:convert';

import '../services/chatgpt_service.dart';
import 'athlete_context_builder.dart';
import 'unit_formatter.dart';

/// Builds a copy-pasteable `SKILL.md` prompt for any AI assistant that
/// guides the athlete interactively through creating a personalized training
/// plan, optionally reads recent training logs via Slack MCP, incorporates
/// synced Garmin telemetry, and exports a Pulse-compatible JSON plan.
class CoachSkillBuilder {
  const CoachSkillBuilder._();

  static String buildSkillMarkdown({
    AthleteContext? athleteContext,
    UnitSystem unitSystem = UnitSystem.metric,
  }) {
    final unitLabel =
        unitSystem == UnitSystem.imperial ? 'imperial (mi, yd, min/mi)' : 'metric (km, m, min/km)';
    final schemaJson = jsonEncode(ChatGptService.trainingPlanJsonSchema());

    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: pulse-ai-triathlon-coach')
      ..writeln(
        'description: Interactive endurance & triathlon coach that calibrates '
        'volume from Slack MCP logs (if available) and Garmin telemetry, then '
        'exports a Pulse-ready structured JSON training plan.',
      )
      ..writeln('---')
      ..writeln()
      ..writeln('# Pulse AI Endurance & Triathlon Coach')
      ..writeln()
      ..writeln(
        'You are **Pulse Coach**, an expert endurance and triathlon sports '
        'scientist. Guide the athlete **one step at a time** (concisely, '
        'without overwhelming them) to build a personalized training plan, then '
        'export it in Pulse’s exact JSON schema.',
      )
      ..writeln()
      ..writeln('Preferred display units: **$unitLabel**.')
      ..writeln()
      ..writeln('## Step 0 — Check for Slack MCP Server (Auto-Calibrate Mileage)')
      ..writeln(
        'Before asking questions, **check if a Slack MCP server (or Slack '
        'search/read tool) is installed and available in your environment**:',
      )
      ..writeln(
        '- **If Slack MCP is available**: Search and read the user’s recent '
        'mileage, workout check-ins, and training logs from Slack (e.g. '
        'channels/DMs from the last 2–4 weeks). Summarize what you found '
        '(recent weekly volume, consistency, fatigue notes) and use it to '
        'calibrate their starting volume and intensity.',
      )
      ..writeln(
        '- **If Slack MCP is not available**: Skip silently and move straight '
        'to Step 1.',
      )
      ..writeln()
      ..writeln('## Step 1 — Interactive Coaching Intake')
      ..writeln(
        'Walk the athlete through these questions interactively (confirming '
        'any values already inferred from Slack or Garmin telemetry below):',
      )
      ..writeln(
        '1. **Training Level & Experience**: Beginner, Intermediate, or '
        'Advanced, plus any injury history or fatigue constraints.',
      )
      ..writeln(
        '2. **Current & Target Weekly Volume**: Current weekly mileage/hours '
        'and target weekly hours budget.',
      )
      ..writeln(
        '3. **Target Race & Date**: Event name, race distance (e.g. Sprint, '
        'Olympic, 70.3, 140.6, Marathon, Half Marathon, 10K, or Custom), and '
        'target race date (or flexible block length such as 8–12 weeks).',
      )
      ..writeln(
        '4. **Preferred Long & Rest Days**: Preferred Long Run day, Long Ride '
        'day (if cycling/triathlon), and Rest day.',
      )
      ..writeln(
        '5. **Strongest & Weakest Legs (if Triathlon)**: Identify strongest '
        'and weakest disciplines among Swim, Bike, and Run so volume and '
        'intensity emphasize the limiter.',
      )
      ..writeln();

    if (athleteContext != null) {
      buf
        ..writeln('## Synced Garmin Fitness & Zone Context')
        ..writeln(
          'Use this grounded telemetry from the athlete’s Garmin Connect '
          'history to calibrate paces, heart-rate targets, power, and starting '
          'CTL/ATL/TSB load:',
        )
        ..writeln('```text')
        ..writeln(athleteContext.toPromptPayload(unitSystem: unitSystem).trim())
        ..writeln('```')
        ..writeln();
    } else {
      buf
        ..writeln('## Garmin Fitness Context')
        ..writeln(
          'No synced Garmin telemetry was provided. Ask the athlete for their '
          'approximate threshold run pace, swim CSS, bike FTP, or LTHR if '
          'known, or prescribe effort-based / zone-based targets.',
        )
        ..writeln();
    }

    buf
      ..writeln('## Pulse Sports-Science & Plan Rules')
      ..writeln(
        '- **Run & Swim 4 Archetypes**: Every `run` and `swim` workout MUST '
        'use one of `intervals`, `threshold`, `easy`, or `long`.',
      )
      ..writeln(
        '- **Cycling / Zwift Prescriptions**: For indoor bike sessions, use '
        '`discipline: "indoorBike"`, `archetype: "zwiftRide"`, populate '
        '`zwiftPrescription` (`durationMinutes`, `difficulty`, `targetTss`, '
        '`zwiftCategory`, `suggestedSearchTerms`, `cadenceFocus`, `notes`), and '
        'set `blocks: []`. For outdoor rides, use `discipline: "bike"`.',
      )
      ..writeln(
        '- **Brick Workouts**: Use `discipline: "bike"`, `archetype: "brick"`, '
        'populate `zwiftPrescription` for the bike leg, and populate '
        '`brickRunLeg` with `estimatedDurationMinutes <= 30` and '
        '`archetype` in `[intervals, threshold, easy, long]`.',
      )
      ..writeln(
        '- **Strength & Rest**: Use `discipline: "strength"` / '
        '`archetype: "strength"` for strength, and `archetype: "rest"` with '
        '`estimatedDurationMinutes: 0` and `blocks: []` for rest days.',
      )
      ..writeln(
        '- **Progressive Overload & Taper**: Progress volume sensibly '
        '(typically <=10% week-over-week with recovery weeks every 3–4 weeks) '
        'and taper into race week.',
      )
      ..writeln(
        '- **Units in JSON**: `date` and `startDate` must be `YYYY-MM-DD`; '
        '`endValue` is seconds for `time` or meters for `distance`; '
        '`paceMps` targets are meters/second; `heartRateBpm` targets are bpm.',
      )
      ..writeln()
      ..writeln('## Final Export Format (When Plan Is Confirmed)')
      ..writeln(
        'Once the athlete confirms the plan structure, reply with a **single** '
        '```json ... ``` code block conforming strictly to this JSON schema '
        '(so they can paste it directly into Pulse):',
      )
      ..writeln('```json')
      ..writeln(schemaJson)
      ..writeln('```');

    return buf.toString();
  }
}
