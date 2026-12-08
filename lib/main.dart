import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'theme/app_colors.dart';
import 'theme/app_typography.dart';
import 'state/app_state.dart';
import 'components/top_hud.dart';
import 'components/navigation_sidebar.dart';
import 'components/mobile_shell.dart';
import 'components/peer_pairing_dialog.dart';
import 'utils/responsive.dart';
import 'views/dashboard_view.dart';
import 'views/calendar_view.dart';
import 'views/training_plan_view.dart';
import 'views/scheduled_workout_detail_view.dart';
import 'views/analytics_view.dart';
import 'views/activities_view.dart';
import 'views/strength_view.dart';
import 'views/device_sync_view.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PulseTrainingApp());
}

class PulseTrainingApp extends StatefulWidget {
  final AppState? appState;

  const PulseTrainingApp({super.key, this.appState});

  @override
  State<PulseTrainingApp> createState() => _PulseTrainingAppState();
}

class _PulseTrainingAppState extends State<PulseTrainingApp>
    with WidgetsBindingObserver {
  late final AppState _appState;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  String? _shownPairingRequestKey;
  bool _isPairingDialogOpen = false;
  BuildContext? _pairingDialogContext;

  @override
  void initState() {
    super.initState();
    _appState = widget.appState ?? AppState();
    WidgetsBinding.instance.addObserver(this);
    _appState.addListener(_handleAppStateChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _appState.removeListener(_handleAppStateChanged);
    if (widget.appState == null) {
      _appState.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_appState.onAppResumed());
    }
  }

  void _handleAppStateChanged() {
    final req = _appState.pendingPairingRequest;
    if (req == null || req.isExpired) {
      _shownPairingRequestKey = null;
      final dialogCtx = _pairingDialogContext;
      if (_isPairingDialogOpen && dialogCtx != null && dialogCtx.mounted) {
        _pairingDialogContext = null;
        final route = ModalRoute.of(dialogCtx);
        if (route != null && route.isCurrent && Navigator.of(dialogCtx).canPop()) {
          Navigator.of(dialogCtx).pop(false);
        }
      }
      return;
    }
    final reqKey = '${req.peerId}:${req.verificationCode}';
    if (_isPairingDialogOpen || _shownPairingRequestKey == reqKey) {
      return;
    }
    _shownPairingRequestKey = reqKey;
    _isPairingDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _isPairingDialogOpen = false;
        return;
      }
      final currentReq = _appState.pendingPairingRequest;
      if (currentReq == null ||
          currentReq.isExpired ||
          '${currentReq.peerId}:${currentReq.verificationCode}' != reqKey) {
        _isPairingDialogOpen = false;
        return;
      }
      final ctx = _navigatorKey.currentContext;
      if (ctx == null) {
        _isPairingDialogOpen = false;
        return;
      }
      try {
        await showDialog<bool>(
          context: ctx,
          barrierDismissible: false,
          builder: (dialogContext) {
            _pairingDialogContext = dialogContext;
            return PeerPairingDialog(
              request: currentReq,
              onConfirm: () => _appState.confirmPendingPairing(),
              onDecline: () => _appState.declinePendingPairing(),
            );
          },
        );
      } finally {
        _pairingDialogContext = null;
        _isPairingDialogOpen = false;
      }
    });
  }

  Widget? _buildMobilePeerStatusWidget() {
    final onlinePeers = _appState.connectedOnlinePeers;
    if (onlinePeers.isEmpty) return null;
    final peer = onlinePeers.first;
    final isSyncing = _appState.isLanSyncing;
    final shortLabel = isSyncing
        ? 'Syncing'
        : (peer.platform.toLowerCase().contains('mac') ? 'Mac' : 'iPhone');

    return GestureDetector(
      onTap: () {
        _appState.selectPlannedWorkout(null);
        _appState.setNavIndex(6);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.runTertiary.withOpacity(0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.runTertiary.withOpacity(0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isSyncing)
              const SizedBox(
                width: 10,
                height: 10,
                child: CupertinoActivityIndicator(radius: 5),
              )
            else
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: AppColors.runTertiary,
                  shape: BoxShape.circle,
                ),
              ),
            const SizedBox(width: 5),
            Text(
              shortLabel,
              style: AppTypography.bodySm.copyWith(
                fontSize: 11.5,
                color: AppColors.runTertiary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _appState,
      builder: (context, _) {
        final isDark = _appState.isDarkMode;
        final baseTheme = isDark ? ThemeData.dark() : ThemeData.light();

        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'Pulse Training',
          debugShowCheckedModeBanner: false,
          theme: baseTheme.copyWith(
            scaffoldBackgroundColor: AppColors.surfaceLowest,
            colorScheme: (isDark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
              surface: AppColors.surfaceContainer,
              primary: AppColors.accent,
              secondary: AppColors.bikeSecondary,
              tertiary: AppColors.runTertiary,
              error: AppColors.error,
              onSurface: AppColors.onSurface,
            ),
            dividerColor: AppColors.borderDivider,
            scrollbarTheme: ScrollbarThemeData(
              thumbColor: WidgetStateProperty.all(AppColors.outline.withOpacity(0.35)),
              radius: const Radius.circular(4),
              thickness: WidgetStateProperty.all(6),
            ),
          ),
          home: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < Responsive.compactBreakpoint) {
                return MobileShell(
                  appState: _appState,
                  peerStatusWidget: _buildMobilePeerStatusWidget(),
                  child: _buildActiveView(_appState.currentNavIndex),
                );
              }
              return Scaffold(
                backgroundColor: AppColors.surfaceLowest,
                body: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Native macOS full-height Sidebar
                    NavigationSidebar(appState: _appState),

                    // Right Content Column: Unified Toolbar + Main View
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TopHud(appState: _appState),
                          Expanded(
                            child: Container(
                              color: AppColors.surfaceLowest,
                              child: _buildActiveView(_appState.currentNavIndex),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildActiveView(int index) {
    final selectedPlannedWorkout = _appState.selectedPlannedWorkout;
    if (selectedPlannedWorkout != null) {
      return ScheduledWorkoutDetailView(
        workout: selectedPlannedWorkout,
        appState: _appState,
      );
    }

    switch (index) {
      case 0:
        return DashboardView(appState: _appState);
      case 1:
        return CalendarView(appState: _appState);
      case 2:
        return TrainingPlanView(appState: _appState);
      case 3:
        return AnalyticsView(appState: _appState);
      case 4:
        return ActivitiesView(appState: _appState);
      case 5:
        return StrengthView(appState: _appState);
      case 6:
        return DeviceSyncView(appState: _appState);
      default:
        return DashboardView(appState: _appState);
    }
  }
}
