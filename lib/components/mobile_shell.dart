import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/app_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'garmin_sign_in_dialog.dart';

/// iOS-native adaptive shell with SafeArea-aware top bar and frosted CupertinoTabBar.
class MobileShell extends StatefulWidget {
  final AppState appState;
  final Widget child;
  final Widget? peerStatusWidget;

  const MobileShell({
    super.key,
    required this.appState,
    required this.child,
    this.peerStatusWidget,
  });

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  int _lastPrimaryTabIndex = 0;

  @override
  void didUpdateWidget(covariant MobileShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final idx = widget.appState.currentNavIndex;
    if (idx >= 0 && idx <= 4) {
      _lastPrimaryTabIndex = idx;
    }
  }

  String get _sectionTitle {
    if (widget.appState.selectedPlannedWorkout != null) {
      return 'Workout Details';
    }
    switch (widget.appState.currentNavIndex) {
      case 0:
        return 'Dashboard';
      case 1:
        return 'Calendar';
      case 2:
        return 'Training Plan';
      case 3:
        return 'Analytics';
      case 4:
        return widget.appState.selectedActivityId != null
            ? 'Activity Details'
            : 'Activities';
      case 5:
        return 'Strength';
      case 6:
        return 'Devices';
      default:
        return 'Pulse';
    }
  }

  bool get _showBackButton {
    final appState = widget.appState;
    if (appState.selectedPlannedWorkout != null) return true;
    if (appState.currentNavIndex == 4 && appState.selectedActivityId != null) {
      return true;
    }
    return appState.currentNavIndex == 5 || appState.currentNavIndex == 6;
  }

  void _handleBack() {
    final appState = widget.appState;
    if (appState.selectedPlannedWorkout != null) {
      appState.selectPlannedWorkout(null);
      return;
    }
    if (appState.currentNavIndex == 4 && appState.selectedActivityId != null) {
      appState.setSelectedActivityId(null);
      return;
    }
    appState.setNavIndex(_lastPrimaryTabIndex);
  }

  void _onTabTap(int tabIndex) {
    _lastPrimaryTabIndex = tabIndex;
    widget.appState.selectPlannedWorkout(null);
    widget.appState.setNavIndex(tabIndex);
    if (tabIndex == 4) {
      widget.appState.setSelectedActivityId(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final currentTabIndex =
        appState.currentNavIndex >= 0 && appState.currentNavIndex <= 4
            ? appState.currentNavIndex
            : _lastPrimaryTabIndex;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: appState.isDarkMode
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AppColors.surfaceLowest,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTopBar(context, appState),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                removeBottom: true,
                child: widget.child,
              ),
            ),
          ],
        ),
        bottomNavigationBar: _buildTabBar(context, currentTabIndex),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, AppState appState) {
    final isDevicesActive = appState.currentNavIndex == 6;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.toolbarBackground,
        border: Border(
          bottom: BorderSide(color: AppColors.borderSubtle),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 50,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                if (_showBackButton)
                  _MobileIconButton(
                    icon: CupertinoIcons.chevron_back,
                    tooltip: 'Back',
                    color: AppColors.accent,
                    onTap: _handleBack,
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(left: 6, right: 8),
                    child: Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.accent,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: const Icon(
                        CupertinoIcons.waveform_path_ecg,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    _sectionTitle,
                    style: AppTypography.headlineMd.copyWith(fontSize: 17),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (widget.peerStatusWidget != null) ...[
                  widget.peerStatusWidget!,
                  const SizedBox(width: 4),
                ],
                if (appState.isSignedIn)
                  _MobileIconButton(
                    icon: CupertinoIcons.refresh,
                    tooltip: appState.isSyncing ? 'Syncing' : 'Sync Garmin',
                    isLoading: appState.isSyncing,
                    color: appState.syncError != null
                        ? AppColors.error
                        : AppColors.onSurfaceVariant,
                    onTap: appState.isSyncing
                        ? null
                        : () => appState.syncFromGarmin(),
                  )
                else
                  _MobileIconButton(
                    icon: CupertinoIcons.person_crop_circle,
                    tooltip: 'Sign in with Garmin',
                    color: AppColors.accent,
                    onTap: () => showGarminSignInDialog(context, appState),
                  ),
                _MobileIconButton(
                  icon: appState.isDarkMode
                      ? CupertinoIcons.sun_max
                      : CupertinoIcons.moon,
                  tooltip: appState.isDarkMode
                      ? 'Switch to Light Mode'
                      : 'Switch to Dark Mode',
                  color: AppColors.onSurfaceVariant,
                  onTap: appState.toggleDarkMode,
                ),
                _MobileIconButton(
                  icon: CupertinoIcons.arrow_2_circlepath,
                  tooltip: 'Devices',
                  color: isDevicesActive
                      ? AppColors.accent
                      : AppColors.onSurfaceVariant,
                  isActive: isDevicesActive,
                  onTap: () {
                    appState.selectPlannedWorkout(null);
                    appState.setNavIndex(6);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabBar(BuildContext context, int currentTabIndex) {
    final bgColor = AppColors.isDark
        ? const Color(0xE61C1C1E)
        : const Color(0xEBFFFFFF);

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: CupertinoTheme(
          data: const CupertinoThemeData(
            textTheme: CupertinoTextThemeData(
              tabLabelTextStyle: TextStyle(
                fontFamily: AppTypography.systemFont,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.1,
              ),
            ),
          ),
          child: CupertinoTabBar(
          currentIndex: currentTabIndex,
          onTap: _onTabTap,
          backgroundColor: bgColor,
          activeColor: AppColors.accent,
          inactiveColor: AppColors.outline,
          height: 52,
          iconSize: 22,
          border: Border(
            top: BorderSide(
              color: AppColors.borderSubtle,
              width: 0.75,
            ),
          ),
          items: const [
            BottomNavigationBarItem(
              icon: Icon(CupertinoIcons.square_grid_2x2),
              activeIcon: Icon(CupertinoIcons.square_grid_2x2_fill),
              label: 'Dashboard',
            ),
            BottomNavigationBarItem(
              icon: Icon(CupertinoIcons.calendar),
              activeIcon: Icon(CupertinoIcons.calendar_today),
              label: 'Calendar',
            ),
            BottomNavigationBarItem(
              icon: Icon(CupertinoIcons.sparkles),
              activeIcon: Icon(CupertinoIcons.sparkles),
              label: 'Plan',
            ),
            BottomNavigationBarItem(
              icon: Icon(CupertinoIcons.chart_bar),
              activeIcon: Icon(CupertinoIcons.chart_bar_fill),
              label: 'Analytics',
            ),
            BottomNavigationBarItem(
              icon: Icon(CupertinoIcons.list_bullet),
              activeIcon: Icon(CupertinoIcons.list_bullet),
              label: 'Activities',
            ),
          ],
          ),
        ),
      ),
    );
  }
}

class _MobileIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;
  final bool isLoading;
  final bool isActive;

  const _MobileIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    this.onTap,
    this.isLoading = false,
    this.isActive = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: isActive
              ? BoxDecoration(
                  color: AppColors.accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          child: isLoading
              ? CupertinoActivityIndicator(radius: 9, color: color)
              : Icon(icon, size: 20, color: color),
        ),
      ),
    );
  }
}
