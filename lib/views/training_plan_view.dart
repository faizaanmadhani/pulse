import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../components/macos_ui.dart';
import '../utils/responsive.dart';
import '../models/activity.dart';
import '../models/training_plan.dart';
import '../state/app_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../utils/athlete_context_builder.dart';
import '../utils/coach_skill_prompt.dart';
import '../utils/unit_formatter.dart';

class TrainingPlanView extends StatefulWidget {
  final AppState appState;

  const TrainingPlanView({super.key, required this.appState});

  @override
  State<TrainingPlanView> createState() => _TrainingPlanViewState();
}

class _TrainingPlanViewState extends State<TrainingPlanView> {
  AppState get appState => widget.appState;

  late final TextEditingController _importJsonController;

  bool _showHeroImport = false;
  bool _skillCopied = false;
  bool _showSkillPreview = false;
  bool _stackOnImport = true;
  TrainingPlan? _draftPreviewPlan;
  String? _localError;

  final Set<int> _expandedWeeks = <int>{};
  final Set<String> _dismissedAdaptationBannerPlanIds = <String>{};
  String? _expandedWeeksPlanId;

  @override
  void initState() {
    super.initState();
    _importJsonController = TextEditingController();
    final plan = appState.activeTrainingPlan;
    if (plan != null) {
      _syncExpandedWeeksForPlan(plan);
    }
  }

  @override
  void didUpdateWidget(covariant TrainingPlanView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final plan = appState.activeTrainingPlan;
    if (plan != null) {
      _syncExpandedWeeksForPlan(plan);
    }
  }

  @override
  void dispose() {
    _importJsonController.dispose();
    super.dispose();
  }

  void _syncExpandedWeeksForPlan(TrainingPlan plan) {
    if (_expandedWeeksPlanId == plan.id) return;
    _expandedWeeksPlanId = plan.id;
    _expandedWeeks.clear();
    if (plan.weeks.isEmpty) return;

    final todayKey = PlannedWorkout.formatLocalDate(DateTime.now());
    int? currentWeekNum;
    for (final week in plan.weeks) {
      if (week.workouts.any((w) => w.date == todayKey)) {
        currentWeekNum = week.weekNumber;
        break;
      }
    }
    _expandedWeeks.add(plan.weeks.first.weekNumber);
    if (currentWeekNum != null) {
      _expandedWeeks.add(currentWeekNum);
    }
  }

  TrainingPlanConfig _buildDefaultImportConfig(
    AthleteZonesSnapshot zones,
    AthleteContext athleteContext,
  ) {
    final baseHours = athleteContext.avgWeeklyHours4w.isFinite &&
            athleteContext.avgWeeklyHours4w >= 2.0
        ? athleteContext.avgWeeklyHours4w.clamp(2.0, 25.0).toDouble()
        : 8.0;
    return TrainingPlanConfig(
      raceName: 'AI Coach Plan',
      raceDistance: 'Custom',
      raceDate: '',
      weeklyHoursBudget: baseHours,
      longRunDay: 'Sunday',
      longRideDay: 'Saturday',
      restDay: 'Friday',
      limiterSport: 'None',
      zones: zones,
    );
  }

  @override
  Widget build(BuildContext context) {
    final plans = appState.activeTrainingPlans;
    final activePlan = appState.activeTrainingPlan;
    final zones = appState.deriveAthleteZones();
    final athleteContext = appState.deriveAthleteContext();
    final showHero = activePlan == null || _showHeroImport;
    final errorMessage = _localError ?? appState.planError;

    return SingleChildScrollView(
      padding: Responsive.isCompact(context)
          ? Responsive.pagePadding(context)
          : const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (errorMessage != null) ...[
            _buildErrorBanner(errorMessage),
            const SizedBox(height: 16),
          ],
          if (plans.isNotEmpty) ...[
            _buildStackedPlansBar(
              context,
              plans: plans,
              activePlan: activePlan,
              showingHero: showHero,
            ),
            const SizedBox(height: 16),
          ],
          if (showHero) ...[
            _buildCoachSkillHeroWorkspace(
              context,
              derivedZones: zones,
              athleteContext: athleteContext,
              hasExistingPlans: plans.isNotEmpty,
            ),
            if (_draftPreviewPlan != null) ...[
              const SizedBox(height: 16),
              _buildPlanPreviewCard(
                _draftPreviewPlan!,
                hasExistingPlans: plans.isNotEmpty,
              ),
            ],
            const SizedBox(height: 16),
            _buildGarminContextStrip(
              zones,
              athleteContext: athleteContext,
            ),
          ] else ...[
            _buildActivePlanOverview(
              context,
              plan: activePlan,
              derivedZones: zones,
              athleteContext: athleteContext,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String error) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.errorContainer,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.error.withOpacity(0.32)),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            size: 16,
            color: AppColors.error,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              error,
              style: AppTypography.bodySm.copyWith(color: AppColors.error),
            ),
          ),
          const SizedBox(width: 8),
          MacPushButton(
            label: 'Dismiss',
            onPressed: () {
              setState(() => _localError = null);
              appState.clearPlanError();
            },
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Stacked Plans Companion Bar
  // ---------------------------------------------------------------------------

  Widget _buildStackedPlansBar(
    BuildContext context, {
    required List<TrainingPlan> plans,
    required TrainingPlan? activePlan,
    required bool showingHero,
  }) {
    return MacCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.layers_alt_fill,
                    size: 16,
                    color: AppColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Active Training Plans',
                    style: AppTypography.headlineMd,
                  ),
                  const SizedBox(width: 8),
                  MacStatusBadge(
                    label: '${plans.length} ${plans.length == 1 ? 'Plan' : 'Plans'}',
                    color: AppColors.accent,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (showingHero && activePlan != null)
                    MacPushButton(
                      label: 'Back to Active Plan',
                      icon: CupertinoIcons.chevron_back,
                      onPressed: () {
                        setState(() {
                          _showHeroImport = false;
                          _draftPreviewPlan = null;
                          _localError = null;
                        });
                      },
                    )
                  else
                    MacPushButton(
                      label: '+ New / Stack Plan',
                      icon: CupertinoIcons.plus,
                      isPrimary: true,
                      onPressed: () {
                        setState(() {
                          _showHeroImport = true;
                          _stackOnImport = true;
                          _localError = null;
                        });
                      },
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 10.0;
              final cols = constraints.maxWidth >= 920
                  ? 3
                  : (constraints.maxWidth >= 560 ? 2 : 1);
              final cardWidth =
                  (constraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: plans.map((p) {
                  final isSelected = activePlan?.id == p.id && !showingHero;
                  return SizedBox(
                    width: cardWidth,
                    child: _buildStackedPlanCard(
                      context,
                      plan: p,
                      isSelected: isSelected,
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStackedPlanCard(
    BuildContext context, {
    required TrainingPlan plan,
    required bool isSelected,
  }) {
    final allWorkouts = plan.allWorkouts;
    final nonRest =
        allWorkouts.where((w) => w.archetype != WorkoutArchetype.rest).toList();
    final completed =
        nonRest.where((w) => w.status == WorkoutStatus.completed).length;
    final adherenceVals = nonRest
        .where((w) => w.status == WorkoutStatus.completed)
        .map((w) => w.adherencePercent)
        .whereType<double>()
        .where((v) => v.isFinite)
        .toList();
    final avgCompliance = adherenceVals.isNotEmpty
        ? adherenceVals.reduce((a, b) => a + b) / adherenceVals.length
        : (nonRest.isNotEmpty ? (completed / nonRest.length) * 100.0 : null);

    return InkWell(
      onTap: () {
        appState.selectActivePlan(plan.id);
        setState(() {
          _showHeroImport = false;
          _draftPreviewPlan = null;
          _localError = null;
        });
      },
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.accent.withOpacity(AppColors.isDark ? 0.16 : 0.08)
              : AppColors.surfaceLowest,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: isSelected ? AppColors.accent : AppColors.borderDivider,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    plan.name,
                    style: AppTypography.headlineSm.copyWith(
                      color: isSelected ? AppColors.accent : AppColors.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isSelected)
                  MacStatusBadge(
                    label: 'Viewing',
                    color: AppColors.accent,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                MacStatusBadge(
                  label: '${plan.weeks.length} Weeks',
                  color: AppColors.swimPrimary,
                ),
                MacStatusBadge(
                  label: '$completed/${nonRest.length} Done',
                  color: AppColors.runTertiary,
                ),
                if (avgCompliance != null && avgCompliance.isFinite)
                  MacStatusBadge(
                    label: '${avgCompliance.round()}% Compliance',
                    color: avgCompliance >= 80
                        ? AppColors.runTertiary
                        : AppColors.bikeSecondary,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                MacPushButton(
                  label: 'Cancel Plan',
                  icon: CupertinoIcons.trash,
                  isDestructive: true,
                  onPressed: () => _confirmCancelPlan(context, plan),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmCancelPlan(
    BuildContext context,
    TrainingPlan plan,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.borderSubtle),
        ),
        title: Text('Cancel "${plan.name}"?', style: AppTypography.headlineMd),
        content: Text(
          'This removes the plan and its uncompleted workouts from your Pulse schedule. Any already synced Garmin workouts remain on Garmin Connect unless removed.',
          style: AppTypography.bodyMd,
        ),
        actions: [
          MacPushButton(
            label: 'Keep Plan',
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          MacPushButton(
            label: 'Cancel Plan',
            isDestructive: true,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await appState.cancelTrainingPlan(plan.id);
    }
  }

  // ---------------------------------------------------------------------------
  // Hero Workspace: Copyable AI Coach Skill + JSON Import (~65-70% focus)
  // ---------------------------------------------------------------------------

  Widget _buildCoachSkillHeroWorkspace(
    BuildContext context, {
    required AthleteZonesSnapshot derivedZones,
    required AthleteContext athleteContext,
    required bool hasExistingPlans,
  }) {
    final skillMarkdown = CoachSkillBuilder.buildSkillMarkdown(
      athleteContext: athleteContext,
      unitSystem: appState.unitSystem,
    );

    return MacCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      CupertinoIcons.sparkles,
                      size: 20,
                      color: AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Plan Your Training with Any AI',
                          style: AppTypography.headlineLg,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Copy the Pulse Coach Skill into your favorite AI assistant, calibrate with your Garmin & Slack logs, and paste the exported JSON below.',
                          style: AppTypography.bodyMd,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_skillCopied)
                MacStatusBadge(
                  label: 'Copied!',
                  color: AppColors.runTertiary,
                ),
            ],
          ),
          const SizedBox(height: 18),
          _buildThreeStepVisualFlow(context),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MacPushButton(
                label: _skillCopied ? 'Copied!' : 'Copy Coach Skill',
                icon: _skillCopied
                    ? CupertinoIcons.checkmark_alt
                    : CupertinoIcons.doc_on_doc,
                isPrimary: true,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: skillMarkdown));
                  if (!mounted) return;
                  setState(() => _skillCopied = true);
                },
              ),
              MacPushButton(
                label: _showSkillPreview
                    ? 'Hide Skill Markdown'
                    : 'Preview Skill Markdown',
                icon: _showSkillPreview
                    ? CupertinoIcons.eye_slash
                    : CupertinoIcons.eye,
                onPressed: () =>
                    setState(() => _showSkillPreview = !_showSkillPreview),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.strengthContainer,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: AppColors.strengthViolet.withOpacity(0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.bolt_horizontal_circle_fill,
                      size: 13,
                      color: AppColors.strengthViolet,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Slack MCP mileage auto-detection included',
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.strengthViolet,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_showSkillPreview) ...[
            const SizedBox(height: 12),
            Container(
              constraints: const BoxConstraints(maxHeight: 210),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceLowest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderDivider),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  skillMarkdown,
                  style: AppTypography.telemetrySm.copyWith(fontSize: 11),
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Divider(height: 1, color: AppColors.borderDivider),
          const SizedBox(height: 18),
          _buildJsonImportArea(
            context,
            derivedZones: derivedZones,
            athleteContext: athleteContext,
            hasExistingPlans: hasExistingPlans,
          ),
        ],
      ),
    );
  }

  Widget _buildThreeStepVisualFlow(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 760;
        final steps = [
          _buildStepCard(
            stepNumber: '1',
            title: 'Copy Pulse Coach Skill',
            description:
                'Packages your synced Garmin CTL/ATL/TSB, HR/Pace/CSS/FTP zones, and sports-science rules.',
            icon: CupertinoIcons.doc_on_clipboard,
            accent: AppColors.accent,
          ),
          _buildStepCard(
            stepNumber: '2',
            title: 'Paste into Your AI Assistant',
            description:
                'Guides you step-by-step through race goals & schedule.',
            badge: 'Slack MCP Auto-Detection',
            icon: CupertinoIcons.chat_bubble_2_fill,
            accent: AppColors.strengthViolet,
          ),
          _buildStepCard(
            stepNumber: '3',
            title: 'Paste Exported JSON Below',
            description:
                'Validates the schema and schedules Swim, Bike, Run, Zwift & Brick sessions to Pulse.',
            icon: CupertinoIcons.calendar_badge_plus,
            accent: AppColors.runTertiary,
          ),
        ];

        if (isWide) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: steps[0]),
                const SizedBox(width: 12),
                Expanded(child: steps[1]),
                const SizedBox(width: 12),
                Expanded(child: steps[2]),
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            steps[0],
            const SizedBox(height: 10),
            steps[1],
            const SizedBox(height: 10),
            steps[2],
          ],
        );
      },
    );
  }

  Widget _buildStepCard({
    required String stepNumber,
    required String title,
    required String description,
    required IconData icon,
    required Color accent,
    String? badge,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.borderDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  stepNumber,
                  style: AppTypography.telemetrySm.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.headlineSm,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(description, style: AppTypography.bodySm),
          if (badge != null) ...[
            const SizedBox(height: 8),
            MacStatusBadge(
              label: badge,
              color: accent,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildJsonImportArea(
    BuildContext context, {
    required AthleteZonesSnapshot derivedZones,
    required AthleteContext athleteContext,
    required bool hasExistingPlans,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppColors.accent.withOpacity(0.28),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.arrow_down_doc_fill,
                    size: 16,
                    color: AppColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Import Exported Plan JSON',
                      style: AppTypography.headlineMd,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  MacPushButton(
                    label: 'Paste from Clipboard',
                    icon: CupertinoIcons.doc_on_clipboard,
                    onPressed: () async {
                      final data = await Clipboard.getData('text/plain');
                      if (!mounted) return;
                      if (data?.text != null && data!.text!.trim().isNotEmpty) {
                        setState(() {
                          _importJsonController.text = data.text!;
                          _localError = null;
                        });
                      }
                    },
                  ),
                  if (_importJsonController.text.isNotEmpty)
                    MacPushButton(
                      label: 'Clear',
                      onPressed: () {
                        setState(() {
                          _importJsonController.clear();
                          _draftPreviewPlan = null;
                          _localError = null;
                        });
                      },
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _importJsonController,
            minLines: 6,
            maxLines: 10,
            onChanged: (_) => setState(() {}),
            style: AppTypography.telemetrySm.copyWith(
              color: AppColors.onSurface,
              fontSize: 12,
            ),
            decoration: _inputDecoration(
              'Paste AI-exported JSON output here (raw JSON or ```json ... ``` code block)…',
            ),
          ),
          if ((_localError ?? appState.planError) != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.errorContainer,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.error.withOpacity(0.32)),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    size: 14,
                    color: AppColors.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _localError ?? appState.planError!,
                      style: AppTypography.bodySm.copyWith(color: AppColors.error),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              if (hasExistingPlans)
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Import Mode:', style: AppTypography.headlineSm),
                    _choiceChip(
                      label: 'Stack with Existing Plans',
                      selected: _stackOnImport,
                      onTap: () => setState(() => _stackOnImport = true),
                    ),
                    _choiceChip(
                      label: 'Replace Current Plan',
                      selected: !_stackOnImport,
                      onTap: () => setState(() => _stackOnImport = false),
                    ),
                  ],
                )
              else
                Text(
                  'Supports multi-week Swim, Bike, Run, Zwift & Brick plans.',
                  style: AppTypography.bodySm,
                ),
              MacPushButton(
                label: 'Import & Preview Plan',
                icon: CupertinoIcons.checkmark_seal,
                isPrimary: true,
                onPressed: () {
                  final raw = _importJsonController.text.trim();
                  if (raw.isEmpty) {
                    setState(() {
                      _localError =
                          'Paste the JSON training plan from your AI assistant before importing.';
                    });
                    return;
                  }
                  setState(() => _localError = null);
                  final cfg =
                      _buildDefaultImportConfig(derivedZones, athleteContext);
                  final imported = appState.importTrainingPlanFromText(
                    raw,
                    config: cfg,
                  );
                  if (!mounted || imported == null) return;
                  setState(() {
                    _draftPreviewPlan = imported;
                  });
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPlanPreviewCard(
    TrainingPlan preview, {
    required bool hasExistingPlans,
  }) {
    final totalSessions = preview.allWorkouts
        .where((w) => w.archetype != WorkoutArchetype.rest)
        .length;
    final shouldStack = hasExistingPlans && _stackOnImport;

    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.checkmark_seal_fill,
                    size: 16,
                    color: AppColors.runTertiary,
                  ),
                  const SizedBox(width: 8),
                  Text('Imported Plan Preview', style: AppTypography.headlineMd),
                ],
              ),
              MacStatusBadge(
                label: '${preview.weeks.length} Weeks • $totalSessions Sessions',
                color: AppColors.accent,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(preview.name, style: AppTypography.headlineLg),
          if (preview.coachOverview.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(preview.coachOverview, style: AppTypography.bodyMd),
          ],
          const SizedBox(height: 12),
          for (final w in preview.weeks.take(4)) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.surfaceLowest,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: AppColors.borderDivider),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Week ${w.weekNumber} • ${w.phaseName}',
                      style: AppTypography.headlineSm.copyWith(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${w.targetHours.isFinite ? w.targetHours.toStringAsFixed(1) : '0.0'}h • ${w.targetTss} TSS',
                    style: AppTypography.telemetrySm,
                  ),
                ],
              ),
            ),
          ],
          if (preview.weeks.length > 4)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '+ ${preview.weeks.length - 4} more weeks included',
                style: AppTypography.bodySm,
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              MacPushButton(
                label: shouldStack
                    ? 'Stack Plan to Calendar'
                    : 'Apply Plan to Calendar',
                icon: CupertinoIcons.checkmark_circle_fill,
                isPrimary: true,
                onPressed: () async {
                  await appState.applyGeneratedPlan(
                    preview,
                    stack: shouldStack,
                  );
                  if (!mounted) return;
                  setState(() {
                    _draftPreviewPlan = null;
                    _showHeroImport = false;
                    _importJsonController.clear();
                    _localError = null;
                  });
                  appState.clearPlanError();
                },
              ),
              MacPushButton(
                label: 'Discard',
                isDestructive: true,
                onPressed: () => setState(() => _draftPreviewPlan = null),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Companion: Grounded Garmin Fitness Context Strip
  // ---------------------------------------------------------------------------

  Widget _buildGarminContextStrip(
    AthleteZonesSnapshot zones, {
    required AthleteContext athleteContext,
  }) {
    final unit = appState.unitSystem;
    final runPace = zones.runThresholdPaceSecPerKm;
    final swimCss = zones.swimCssSecPer100m;
    final runPaceText = runPace != null && runPace.isFinite && runPace > 0
        ? UnitFormatter.formatPaceOrSpeed(
            SportDiscipline.run,
            1000.0 / runPace,
            unit,
          )
        : '—';
    final swimCssText = swimCss != null && swimCss.isFinite && swimCss > 0
        ? UnitFormatter.formatPaceOrSpeed(
            SportDiscipline.swim,
            100.0 / swimCss,
            unit,
          )
        : '—';

    final ctl = athleteContext.ctl;
    final atl = athleteContext.atl;
    final tsb = athleteContext.tsb;
    final ctlText = ctl != null && ctl.isFinite ? ctl.toStringAsFixed(0) : '—';
    final atlText = atl != null && atl.isFinite ? atl.toStringAsFixed(0) : '—';
    final tsbText = tsb != null && tsb.isFinite
        ? '${tsb >= 0 ? '+' : ''}${tsb.toStringAsFixed(0)}'
        : '—';

    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Grounded Garmin Fitness Context',
                  style: AppTypography.headlineMd,
                ),
              ),
              MacStatusBadge(
                label: appState.isSignedIn ? 'Garmin Synced' : 'Derived Defaults',
                color: appState.isSignedIn
                    ? AppColors.runTertiary
                    : AppColors.outline,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _metricTile(
                'CTL / ATL / TSB',
                '$ctlText / $atlText / $tsbText',
                AppColors.accent,
              ),
              _metricTile(
                'LTHR / Max HR',
                '${zones.lthr} / ${zones.maxHr} bpm',
                AppColors.error,
              ),
              _metricTile(
                'Run Threshold',
                runPaceText,
                AppColors.runTertiary,
              ),
              _metricTile(
                'Swim CSS',
                swimCssText,
                AppColors.swimPrimary,
              ),
              _metricTile(
                'Bike FTP',
                zones.bikeFtpWatts != null ? '${zones.bikeFtpWatts} W' : '—',
                AppColors.bikeSecondary,
              ),
              _metricTile(
                '4w Volume',
                '${athleteContext.avgWeeklyHours4w.isFinite ? athleteContext.avgWeeklyHours4w.toStringAsFixed(1) : '0.0'} hrs/wk',
                AppColors.strengthViolet,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Active Plan Schedule & Garmin Sync View
  // ---------------------------------------------------------------------------

  Widget _buildActivePlanOverview(
    BuildContext context, {
    required TrainingPlan plan,
    required AthleteZonesSnapshot derivedZones,
    required AthleteContext athleteContext,
  }) {
    final allWorkouts = plan.allWorkouts;
    final nonRest =
        allWorkouts.where((w) => w.archetype != WorkoutArchetype.rest).toList();
    final completedList =
        nonRest.where((w) => w.status == WorkoutStatus.completed).toList();
    final syncedCount = allWorkouts.where((w) => w.isSyncedToGarmin).length;
    final adherenceValues = completedList
        .map((w) => w.adherencePercent)
        .whereType<double>()
        .where((v) => v.isFinite)
        .toList();
    final avgAdherence = adherenceValues.isNotEmpty
        ? adherenceValues.reduce((a, b) => a + b) / adherenceValues.length
        : null;
    final currentPhase = _resolveCurrentPhase(plan);

    final adaptationTriggers = _detectAdaptationTriggers(plan);
    final showAdaptationBanner = adaptationTriggers.isNotEmpty &&
        !_dismissedAdaptationBannerPlanIds.contains(plan.id);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showAdaptationBanner) ...[
          _buildProactiveAdaptationBanner(
            context,
            plan: plan,
            triggers: adaptationTriggers,
          ),
          const SizedBox(height: 16),
        ],
        MacCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.start,
                spacing: 12,
                runSpacing: 10,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(plan.name, style: AppTypography.headlineLg),
                        const SizedBox(height: 4),
                        Text(
                          '${plan.config.raceName} • ${plan.config.raceDistance}'
                          '${plan.config.raceDate.isNotEmpty ? ' • Race ${plan.config.raceDate}' : ''}'
                          ' • ${plan.config.weeklyHoursBudget.isFinite ? plan.config.weeklyHoursBudget.toStringAsFixed(1) : '0.0'} hrs/wk',
                          style: AppTypography.bodyMd,
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      MacPushButton(
                        label: appState.isSyncingGarminWorkouts
                            ? 'Syncing…'
                            : 'Sync Next 2 Weeks to Garmin',
                        icon: CupertinoIcons.arrow_2_circlepath,
                        isPrimary: true,
                        isLoading: appState.isSyncingGarminWorkouts,
                        onPressed: appState.isSignedIn &&
                                !appState.isSyncingGarminWorkouts
                            ? () => appState.syncUpcomingWorkoutsToGarmin(
                                  days: 14,
                                )
                            : null,
                      ),
                      MacPushButton(
                        label: 'Adapt Remaining Plan',
                        icon: CupertinoIcons.sparkles,
                        onPressed: () => _showAdaptPlanDialog(context, plan),
                      ),
                      MacPushButton(
                        label: 'Cancel Plan',
                        icon: CupertinoIcons.trash,
                        isDestructive: true,
                        onPressed: () => _confirmCancelPlan(context, plan),
                      ),
                    ],
                  ),
                ],
              ),
              if (plan.coachOverview.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(plan.coachOverview, style: AppTypography.bodyMd),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  MacStatusBadge(
                    label: '$currentPhase Phase',
                    color: AppColors.strengthViolet,
                  ),
                  MacStatusBadge(
                    label: '${plan.weeks.length} Weeks',
                    color: AppColors.accent,
                  ),
                  MacStatusBadge(
                    label: '${completedList.length} / ${nonRest.length} Completed',
                    color: AppColors.runTertiary,
                  ),
                  if (avgAdherence != null && avgAdherence.isFinite)
                    MacStatusBadge(
                      label: '${avgAdherence.round()}% Avg Adherence',
                      color: avgAdherence >= 85
                          ? AppColors.runTertiary
                          : AppColors.bikeSecondary,
                    ),
                  MacStatusBadge(
                    label: '$syncedCount Synced to Watch',
                    color: AppColors.swimPrimary,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildGarminContextStrip(
          plan.config.zones,
          athleteContext: athleteContext,
        ),
        const SizedBox(height: 16),
        if (Responsive.isCompact(context) && plan.weeks.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: plan.weeks.map((week) {
                final isSelected = _expandedWeeks.contains(week.weekNumber);
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        if (isSelected) {
                          _expandedWeeks.remove(week.weekNumber);
                        } else {
                          _expandedWeeks.add(week.weekNumber);
                        }
                      });
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.accent
                            : AppColors.surfaceContainer,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.accent
                              : AppColors.borderSubtle,
                        ),
                      ),
                      child: Text(
                        'W${week.weekNumber} • ${week.phaseName}',
                        style: AppTypography.bodySm.copyWith(
                          color: isSelected
                              ? Colors.white
                              : AppColors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
        ],
        for (final week in plan.weeks) ...[
          _buildWeekCard(week),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildWeekCard(TrainingWeek week) {
    final isExpanded = _expandedWeeks.contains(week.weekNumber);
    final dateRangeText = _formatWeekDateRange(week);

    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () {
              setState(() {
                if (isExpanded) {
                  _expandedWeeks.remove(week.weekNumber);
                } else {
                  _expandedWeeks.add(week.weekNumber);
                }
              });
            },
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Week ${week.weekNumber} • ${week.phaseName}',
                          style: AppTypography.headlineMd,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (dateRangeText.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(dateRangeText, style: AppTypography.bodySm),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${week.targetHours.isFinite ? week.targetHours.toStringAsFixed(1) : '0.0'}h • ${week.targetTss} TSS',
                    style: AppTypography.telemetrySm,
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    isExpanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 15,
                    color: AppColors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            if (week.focusSummary.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(week.focusSummary, style: AppTypography.bodySm),
            ],
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 10.0;
                final cols = constraints.maxWidth >= 900
                    ? 3
                    : (constraints.maxWidth >= 520 ? 2 : 1);
                final itemWidth =
                    (constraints.maxWidth - spacing * (cols - 1)) / cols;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: week.workouts.map((w) {
                    return SizedBox(
                      width: itemWidth,
                      child: _buildWorkoutCard(w),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWorkoutCard(PlannedWorkout w) {
    final (sportColor, sportIcon) = _sportVisual(w.discipline);
    final archetypeLabel = _archetypeLabel(w.archetype);
    final unit = appState.unitSystem;
    final dt = w.scheduledDate;
    final dateStr = dt != null ? DateFormat('EEE, MMM d').format(dt) : w.date;
    final hasDist = w.estimatedDistanceKm != null &&
        w.estimatedDistanceKm!.isFinite &&
        w.estimatedDistanceKm! > 0;
    final distStr = hasDist
        ? UnitFormatter.formatDistance(
            w.estimatedDistanceKm!,
            unit,
            discipline: w.discipline,
            decimals: w.discipline == SportDiscipline.swim ? 0 : 1,
          )
        : null;

    return InkWell(
      onTap: () => appState.selectPlannedWorkout(w),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: AppColors.surfaceLowest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: w.status == WorkoutStatus.completed
                ? AppColors.runTertiary.withOpacity(0.42)
                : AppColors.borderDivider,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(sportIcon, size: 14, color: sportColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    dateStr,
                    style: AppTypography.bodySm,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (w.isSyncedToGarmin) ...[
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Synced to Garmin Watch',
                    child: Icon(
                      CupertinoIcons.checkmark_shield_fill,
                      size: 13,
                      color: AppColors.runTertiary,
                    ),
                  ),
                ],
                if (w.status == WorkoutStatus.completed) ...[
                  const SizedBox(width: 4),
                  Icon(
                    CupertinoIcons.checkmark_circle_fill,
                    size: 13,
                    color: AppColors.runTertiary,
                  ),
                ] else if (w.status == WorkoutStatus.skipped) ...[
                  const SizedBox(width: 4),
                  Icon(
                    CupertinoIcons.xmark_circle,
                    size: 13,
                    color: AppColors.outline,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              w.title,
              style: AppTypography.headlineSm.copyWith(fontSize: 12.5),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                MacStatusBadge(label: archetypeLabel, color: sportColor),
                if (w.archetype == WorkoutArchetype.brick &&
                    w.brickRunLeg != null)
                  MacStatusBadge(
                    label: '+ ${w.brickRunLeg!.estimatedDurationMinutes}m Run',
                    color: AppColors.runTertiary,
                  ),
                Text(
                  '${w.estimatedDurationMinutes}m'
                  '${distStr != null ? ' • $distStr' : ''}'
                  '${w.estimatedTss != null && w.estimatedTss!.isFinite && w.estimatedTss! > 0 ? ' • ${w.estimatedTss!.round()} TSS' : ''}',
                  style: AppTypography.telemetrySm,
                ),
                if (w.adherencePercent != null && w.adherencePercent!.isFinite)
                  MacStatusBadge(
                    label: '${w.adherencePercent!.round()}%',
                    color: w.adherencePercent! >= 85
                        ? AppColors.runTertiary
                        : AppColors.bikeSecondary,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers & Reusable Building Blocks
  // ---------------------------------------------------------------------------

  String _resolveCurrentPhase(TrainingPlan plan) {
    if (plan.weeks.isEmpty) return 'Base';
    final todayKey = PlannedWorkout.formatLocalDate(DateTime.now());
    for (final week in plan.weeks) {
      if (week.workouts.any((w) => w.date == todayKey)) {
        return week.phaseName;
      }
    }
    return plan.weeks.first.phaseName;
  }

  String _formatWeekDateRange(TrainingWeek week) {
    DateTime? start = DateTime.tryParse(week.startDate);
    if (start == null && week.workouts.isNotEmpty) {
      start = week.workouts.first.scheduledDate;
    }
    if (start == null) return '';
    final end = start.add(const Duration(days: 6));
    final fmt = DateFormat('MMM d');
    return '${fmt.format(start)} – ${fmt.format(end)}';
  }

  Widget _choiceChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withOpacity(AppColors.isDark ? 0.24 : 0.12)
              : AppColors.surfaceLowest,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: AppTypography.bodySm.copyWith(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? AppColors.accent : AppColors.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _metricTile(String label, String value, Color accent) {
    return Container(
      constraints: const BoxConstraints(minWidth: 145),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: AppTypography.bodySm),
          const SizedBox(height: 4),
          Text(
            value,
            style: AppTypography.telemetryMd.copyWith(
              color: accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: AppTypography.bodyMd.copyWith(color: AppColors.outline),
      filled: true,
      fillColor: AppColors.surfaceLowest,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.accent, width: 1.5),
      ),
    );
  }

  static (Color, IconData) _sportVisual(SportDiscipline d) {
    return switch (d) {
      SportDiscipline.run => (AppColors.runTertiary, CupertinoIcons.flame),
      SportDiscipline.swim => (
          AppColors.swimPrimary,
          CupertinoIcons.drop_fill,
        ),
      SportDiscipline.bike => (
          AppColors.bikeSecondary,
          CupertinoIcons.speedometer,
        ),
      SportDiscipline.indoorBike => (
          AppColors.bikeSecondary,
          CupertinoIcons.bolt_fill,
        ),
      SportDiscipline.strength => (
          AppColors.strengthViolet,
          CupertinoIcons.sportscourt,
        ),
    };
  }

  List<String> _detectAdaptationTriggers(TrainingPlan plan) {
    final reasons = <String>[];
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final windowStart = today.subtract(const Duration(days: 14));

    int missedCount = 0;
    int skippedCount = 0;
    for (final w in plan.allWorkouts) {
      if (w.archetype == WorkoutArchetype.rest) continue;
      final dt = w.scheduledDate ?? DateTime.tryParse(w.date);
      if (dt == null) continue;
      final d = DateTime(dt.year, dt.month, dt.day);
      if (d.isBefore(windowStart)) continue;
      if (d.isBefore(today) && w.status == WorkoutStatus.scheduled) {
        missedCount++;
      } else if (!d.isAfter(today) && w.status == WorkoutStatus.skipped) {
        skippedCount++;
      }
    }

    if (missedCount > 0 && skippedCount > 0) {
      reasons.add(
        '${missedCount + skippedCount} missed/skipped workouts in the last 14 days ($missedCount overdue, $skippedCount skipped)',
      );
    } else if (missedCount > 0) {
      reasons.add(
        '$missedCount missed ${missedCount == 1 ? 'workout' : 'workouts'} in the last 14 days',
      );
    } else if (skippedCount > 0) {
      reasons.add(
        '$skippedCount skipped ${skippedCount == 1 ? 'workout' : 'workouts'} in the last 14 days',
      );
    }

    final profile = appState.profile;
    final acwr = profile.acwrRatio;
    final tsb = profile.tsbForm;
    final highAcwr = acwr != null && acwr.isFinite && acwr > 1.35;
    final lowTsb = tsb != null && tsb.isFinite && tsb < -20;

    if (highAcwr && lowTsb) {
      reasons.add(
        'High fatigue: ACWR ${acwr.toStringAsFixed(2)}, Form ${tsb.round()}',
      );
    } else if (highAcwr) {
      reasons.add('High fatigue: ACWR ${acwr.toStringAsFixed(2)} (> 1.35)');
    } else if (lowTsb) {
      reasons.add('High fatigue: Form ${tsb.round()} (< -20)');
    }

    return reasons;
  }

  Widget _buildProactiveAdaptationBanner(
    BuildContext context, {
    required TrainingPlan plan,
    required List<String> triggers,
  }) {
    final warningColor = AppColors.bikeSecondary;
    final isPhone = Responsive.isPhone(context);

    final infoRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: warningColor.withOpacity(0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            size: 20,
            color: warningColor,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Proactive Adaptation Recommended',
                    style: AppTypography.headlineMd,
                  ),
                  MacStatusBadge(
                    label: 'Auto-Detected',
                    color: warningColor,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                triggers.join(' • '),
                style: AppTypography.bodySm,
              ),
            ],
          ),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        MacPushButton(
          label: 'Adapt Remaining Plan',
          icon: CupertinoIcons.sparkles,
          isPrimary: true,
          onPressed: () => _showAdaptPlanDialog(context, plan),
        ),
        MacPushButton(
          label: 'Dismiss',
          onPressed: () => setState(
            () => _dismissedAdaptationBannerPlanIds.add(plan.id),
          ),
        ),
      ],
    );

    return MacCard(
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                infoRow,
                const SizedBox(height: 12),
                actions,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: infoRow),
                const SizedBox(width: 12),
                actions,
              ],
            ),
    );
  }

  Future<void> _showAdaptPlanDialog(
    BuildContext context,
    TrainingPlan plan,
  ) async {
    final adapted = await Responsive.showAdaptiveModal<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _AdaptPlanDialog(
        appState: appState,
        plan: plan,
      ),
    );
    if (adapted == true && mounted) {
      setState(() {
        _localError = null;
      });
    }
  }

  static String _archetypeLabel(WorkoutArchetype a) {
    return switch (a) {
      WorkoutArchetype.intervals => 'Intervals',
      WorkoutArchetype.threshold => 'Threshold',
      WorkoutArchetype.easy => 'Easy',
      WorkoutArchetype.long => 'Long',
      WorkoutArchetype.zwiftRide => 'Zwift',
      WorkoutArchetype.brick => 'Brick',
      WorkoutArchetype.strength => 'Strength',
      WorkoutArchetype.rest => 'Rest',
    };
  }
}

class _AdaptPlanDialog extends StatefulWidget {
  final AppState appState;
  final TrainingPlan plan;

  const _AdaptPlanDialog({
    required this.appState,
    required this.plan,
  });

  @override
  State<_AdaptPlanDialog> createState() => _AdaptPlanDialogState();
}

class _AdaptPlanDialogState extends State<_AdaptPlanDialog> {
  final TextEditingController _feedbackController = TextEditingController();
  final TextEditingController _jsonController = TextEditingController();
  bool _copiedPrompt = false;
  bool _importing = false;
  String? _error;

  @override
  void dispose() {
    _feedbackController.dispose();
    _jsonController.dispose();
    super.dispose();
  }

  Future<void> _copyAdaptPrompt() async {
    final prompt = widget.appState.buildCopyableAdaptPrompt(
      userFeedback: _feedbackController.text,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;
    setState(() {
      _copiedPrompt = true;
      _error = null;
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    if (!mounted) return;
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      setState(() {
        _jsonController.text = data.text!;
        _error = null;
      });
    }
  }

  Future<void> _importAdaptedPlan() async {
    final raw = _jsonController.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _error = 'Paste the adapted JSON from your AI assistant before importing.';
      });
      return;
    }

    setState(() {
      _importing = true;
      _error = null;
    });

    final adapted = widget.appState.importTrainingPlanFromText(
      raw,
      config: widget.plan.config,
      asAdaptation: true,
    );
    if (adapted == null) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _error = widget.appState.planError ??
            'Could not parse adapted plan JSON. Ensure you pasted the ```json ... ``` block.';
      });
      return;
    }

    await widget.appState.applyGeneratedPlan(adapted);
    widget.appState.clearPlanError();
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              CupertinoIcons.sparkles,
              size: 18,
              color: AppColors.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Adapt Remaining Plan',
                style: AppTypography.headlineLg,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Copy the adaptation prompt (with your Garmin adherence, CTL/ATL/TSB, Slack MCP instructions, and current plan JSON) into your preferred AI assistant, then paste the adapted JSON below. Past, completed, and skipped workouts are preserved verbatim.',
          style: AppTypography.bodySm,
        ),
        const SizedBox(height: 14),
        Text(
          '1. Optional Athlete Feedback',
          style: AppTypography.headlineSm,
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _feedbackController,
          minLines: 2,
                  maxLines: 3,
                  style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
                  decoration: InputDecoration(
                    hintText:
                        'e.g. "Missed Tuesday run, legs feel heavy, cap weekend ride at 2h"',
                    hintStyle: AppTypography.bodySm.copyWith(color: AppColors.outline),
                    filled: true,
                    fillColor: AppColors.surfaceLowest,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: AppColors.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: MacPushButton(
                    label: _copiedPrompt
                        ? 'Copied Adapt Skill/Prompt'
                        : 'Copy Adapt Skill/Prompt',
                    icon: _copiedPrompt
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.doc_on_doc,
                    isPrimary: !_copiedPrompt,
                    onPressed: _copyAdaptPrompt,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Text(
                      '2. Paste Adapted JSON',
                      style: AppTypography.headlineSm,
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        MacPushButton(
                          label: 'Paste from Clipboard',
                          icon: CupertinoIcons.doc_on_clipboard,
                          onPressed: _pasteFromClipboard,
                        ),
                        if (_jsonController.text.isNotEmpty)
                          MacPushButton(
                            label: 'Clear',
                            onPressed: () => setState(() {
                              _jsonController.clear();
                              _error = null;
                            }),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _jsonController,
                  minLines: 5,
                  maxLines: 8,
                  onChanged: (_) => setState(() {}),
                  style: AppTypography.telemetrySm.copyWith(
                    color: AppColors.onSurface,
                    fontSize: 12,
                  ),
                  decoration: InputDecoration(
                    hintText:
                        'Paste adapted plan JSON from your AI assistant (raw JSON or ```json ... ``` code block)…',
                    hintStyle: AppTypography.bodySm.copyWith(color: AppColors.outline),
                    filled: true,
                    fillColor: AppColors.surfaceLowest,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: AppColors.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: AppColors.error.withOpacity(0.32),
                      ),
                    ),
                    child: Text(
                      _error!,
                      style: AppTypography.bodySm.copyWith(color: AppColors.error),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    MacPushButton(
                      label: 'Cancel',
                      onPressed: _importing
                          ? null
                          : () {
                              widget.appState.clearPlanError();
                              Navigator.of(context).pop(false);
                            },
                    ),
                    MacPushButton(
                      label: _importing ? 'Importing…' : 'Import Adapted Plan',
                      icon: CupertinoIcons.checkmark_seal_fill,
                      isPrimary: true,
                      isLoading: _importing,
                      onPressed: _importing ? null : _importAdaptedPlan,
                    ),
                  ],
                ),
              ],
            );

    if (Responsive.isCompact(context)) {
      return content;
    }

    return Dialog(
      backgroundColor: AppColors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AppColors.borderSubtle),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(child: content),
        ),
      ),
    );
  }
}
