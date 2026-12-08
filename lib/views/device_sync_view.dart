import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../state/app_state.dart';
import '../models/device_status.dart';
import '../models/sync_peer.dart';
import '../components/garmin_sign_in_dialog.dart';
import '../components/gear_tracker_card.dart';
import '../components/strava_connect_dialog.dart';
import '../components/macos_ui.dart';
import '../utils/responsive.dart';

class DeviceSyncView extends StatelessWidget {
  final AppState appState;

  const DeviceSyncView({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final isCompact = Responsive.isCompact(context);
    return SingleChildScrollView(
      padding: isCompact ? Responsive.pagePadding(context) : const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Local Wi-Fi Sync (Mac <-> iPhone) Card
          _buildLocalWifiSyncCard(context),

          const SizedBox(height: 16),

          // Garmin Connect Account Connection Card
          _buildGarminAccountCard(context),

          const SizedBox(height: 16),

          // Strava Account & Activity Enrichment Card
          _buildStravaAccountCard(context),

          const SizedBox(height: 16),

          // AI Coach Skill Card (Any AI + Slack MCP)
          _buildAiCoachSkillCard(),

          const SizedBox(height: 16),

          // Paired Garmin Devices (Real from Garmin Connect)
          _buildPairedDevicesSection(context),

          const SizedBox(height: 16),

          // Gear Mileage Tracker (Shoes & Bikes synced from Garmin + Strava)
          GearTrackerCard(
            items: appState.gearInventory,
            unitSystem: appState.unitSystem,
            isStravaConnected: appState.isStravaConnected,
            onConnectStrava: () {
              showStravaConnectDialog(
                context,
                onConnectOAuth: ({required clientId, required clientSecret}) =>
                    appState.connectStravaOAuth(
                  clientId: clientId,
                  clientSecret: clientSecret,
                ),
                onConnectAccessToken: (token) => appState.connectStravaAccessToken(token),
                initialError: appState.stravaError,
              );
            },
          ),

          const SizedBox(height: 16),

          // Synced Data Summary
          _buildSyncSummaryCard(),

          if (!Platform.isIOS) ...[
            const SizedBox(height: 16),

            // App Version & GitHub Releases Auto-Update Card (macOS DMG only)
            _buildAppUpdateCard(context),
          ],
        ],
      ),
    );
  }

  Widget _buildLocalWifiSyncCard(BuildContext context) {
    final isPhone = Responsive.isPhone(context);
    final paired = appState.pairedPeers;
    final nearby = appState.nearbyUnpairedPeers;
    final isListening = appState.isLanSyncRunning;

    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.accent.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  CupertinoIcons.wifi,
                  size: 24,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(width: 14),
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
                          'Local Wi-Fi Sync (Mac ↔ iPhone)',
                          style: AppTypography.headlineMd,
                        ),
                        MacStatusBadge(
                          label: isListening
                              ? (isPhone ? 'Listening' : 'Listening on Local Wi-Fi')
                              : 'Standby',
                          color: isListening
                              ? AppColors.runTertiary
                              : AppColors.outline,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'This device: ${appState.localDeviceName}',
                      style: AppTypography.bodySm,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (appState.lanSyncError != null) ...[
            const SizedBox(height: 10),
            Text(
              appState.lanSyncError!,
              style: AppTypography.bodySm.copyWith(color: AppColors.error),
            ),
          ],
          if (paired.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Paired Devices',
              style: AppTypography.bodySm.copyWith(
                color: AppColors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (final peer in paired) ...[
              _buildPeerTile(context, peer: peer, isPaired: true, isPhone: isPhone),
              if (peer != paired.last) const SizedBox(height: 8),
            ],
          ],
          if (nearby.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Nearby Unpaired Pulse Devices',
              style: AppTypography.bodySm.copyWith(
                color: AppColors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (final peer in nearby) ...[
              _buildPeerTile(context, peer: peer, isPaired: false, isPhone: isPhone),
              if (peer != nearby.last) const SizedBox(height: 8),
            ],
          ],
          if (paired.isEmpty && nearby.isEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceLow,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Text(
                'Open Pulse on your Mac or iPhone on the same Wi-Fi network to pair and sync automatically.',
                style: AppTypography.bodySm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPeerTile(
    BuildContext context, {
    required SyncPeer peer,
    required bool isPaired,
    required bool isPhone,
  }) {
    final isIosPeer = peer.platform.toLowerCase().contains('ios') ||
        peer.platform.toLowerCase().contains('iphone');
    final peerIcon = isIosPeer
        ? CupertinoIcons.device_phone_portrait
        : CupertinoIcons.device_laptop;
    final statusText = peer.isOnline ? 'Online • Same Wi-Fi' : 'Offline';
    final statusColor = peer.isOnline ? AppColors.runTertiary : AppColors.outline;
    final lastSyncedText = peer.lastSyncedAt != null
        ? 'Last synced ${_formatTimeAgo(peer.lastSyncedAt!)}'
        : 'Not synced yet';

    final info = Row(
      children: [
        Icon(peerIcon, size: 22, color: AppColors.onSurface),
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
                    peer.deviceName,
                    style: AppTypography.bodyMd.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  MacStatusBadge(label: statusText, color: statusColor),
                ],
              ),
              if (isPaired) ...[
                const SizedBox(height: 2),
                Text(
                  lastSyncedText,
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final actions = <Widget>[
      if (isPaired) ...[
        MacPushButton(
          label: appState.isLanSyncing ? 'Syncing...' : 'Sync Now',
          icon: CupertinoIcons.arrow_2_circlepath,
          isPrimary: true,
          isLoading: appState.isLanSyncing,
          onPressed: (!peer.isOnline || appState.isLanSyncing)
              ? null
              : () => appState.syncWithPeer(peer),
        ),
        MacPushButton(
          label: 'Unpair',
          isDestructive: true,
          onPressed: () => appState.unpairPeer(peer.deviceId),
        ),
      ] else
        MacPushButton(
          label: 'Pair',
          icon: CupertinoIcons.link,
          isPrimary: true,
          onPressed: () => appState.pairWithPeer(peer),
        ),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            )
          : Row(
              children: [
                Expanded(child: info),
                const SizedBox(width: 12),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ),
    );
  }

  String _formatTimeAgo(DateTime timestamp) {
    final diff = DateTime.now().toUtc().difference(timestamp.toUtc());
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Widget _buildGarminAccountCard(BuildContext context) {
    final profile = appState.userProfile;
    final isPhone = Responsive.isPhone(context);
    final infoRow = Row(
      children: [
        Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: appState.isSignedIn
                ? AppColors.accent.withOpacity(0.14)
                : AppColors.surfaceLow,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: appState.isSignedIn
                ? Text(
                    profile?.initials ?? 'G',
                    style: AppTypography.headlineLg.copyWith(color: AppColors.accent),
                  )
                : Icon(CupertinoIcons.person_crop_circle, size: 26, color: AppColors.outline),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      appState.isSignedIn
                          ? (profile?.fullName.isNotEmpty == true
                              ? profile!.fullName
                              : (profile?.displayName ?? 'Garmin Connect Account'))
                          : 'Garmin Connect',
                      style: AppTypography.headlineMd,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  MacStatusBadge(
                    label: appState.isSignedIn ? 'Connected' : 'Not Connected',
                    color: appState.isSignedIn ? AppColors.runTertiary : AppColors.outline,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                appState.isSignedIn
                    ? '${appState.lastSyncedLabel} • ${appState.activities.length} activities loaded'
                    : 'Sign in with your Garmin Connect account to pull your real activities, devices, and health metrics.',
                style: AppTypography.bodySm,
              ),
              if (appState.syncError != null) ...[
                const SizedBox(height: 6),
                Text(
                  appState.syncError!,
                  style: AppTypography.bodySm.copyWith(color: AppColors.error),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final actions = <Widget>[
      if (appState.isSignedIn) ...[
        MacPushButton(
          label: appState.isSyncing ? 'Syncing...' : 'Sync Now',
          icon: CupertinoIcons.arrow_2_circlepath,
          isPrimary: true,
          isLoading: appState.isSyncing,
          onPressed: appState.isSyncing ? null : () => appState.syncFromGarmin(),
        ),
        MacPushButton(
          label: 'Sign Out',
          isDestructive: true,
          onPressed: () => appState.signOutGarmin(),
        ),
      ] else
        MacPushButton(
          label: 'Sign in with Garmin',
          icon: CupertinoIcons.person_crop_circle_badge_checkmark,
          isPrimary: true,
          onPressed: () => showGarminSignInDialog(context, appState),
        ),
    ];

    return MacCard(
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                infoRow,
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            )
          : Row(
              children: [
                Expanded(child: infoRow),
                const SizedBox(width: 12),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ),
    );
  }

  Widget _buildStravaAccountCard(BuildContext context) {
    const stravaOrange = Color(0xFFFC4C02);
    final isConnected = appState.isStravaConnected;
    final athleteName = appState.stravaSession?.athleteName;
    final isPhone = Responsive.isPhone(context);

    final infoRow = Row(
      children: [
        Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isConnected ? stravaOrange.withOpacity(0.14) : AppColors.surfaceLow,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Icon(
              CupertinoIcons.flame_fill,
              size: 24,
              color: isConnected ? stravaOrange : AppColors.outline,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      isConnected
                          ? (athleteName != null && athleteName.isNotEmpty
                              ? 'Strava • $athleteName'
                              : 'Strava Connected')
                          : 'Strava Enrichment',
                      style: AppTypography.headlineMd,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  MacStatusBadge(
                    label: isConnected ? 'Connected' : 'Not Connected',
                    color: isConnected ? stravaOrange : AppColors.outline,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                isConnected
                    ? '${appState.stravaMatchedCount} Garmin activities joined with Strava titles, descriptions, kudos, comments & segment PRs'
                    : 'Connect Strava to join your Garmin workouts with Strava titles, descriptions, kudos, comments, and segment PRs.',
                style: AppTypography.bodySm,
              ),
              if (appState.stravaError != null) ...[
                const SizedBox(height: 6),
                Text(
                  appState.stravaError!,
                  style: AppTypography.bodySm.copyWith(color: AppColors.error),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final actions = <Widget>[
      if (isConnected) ...[
        MacPushButton(
          label: appState.isSyncingStrava ? 'Syncing' : 'Sync Strava',
          icon: CupertinoIcons.arrow_2_circlepath,
          isLoading: appState.isSyncingStrava,
          onPressed: appState.isSyncingStrava ? null : () => appState.syncFromStrava(),
        ),
        MacPushButton(
          label: 'Disconnect',
          isDestructive: true,
          onPressed: () => appState.disconnectStrava(),
        ),
      ] else
        MacPushButton(
          label: 'Connect Strava',
          icon: CupertinoIcons.link,
          isPrimary: true,
          onPressed: () {
            showStravaConnectDialog(
              context,
              onConnectOAuth: ({required clientId, required clientSecret}) =>
                  appState.connectStravaOAuth(
                clientId: clientId,
                clientSecret: clientSecret,
              ),
              onConnectAccessToken: (token) => appState.connectStravaAccessToken(token),
              initialError: appState.stravaError,
            );
          },
        ),
    ];

    return MacCard(
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                infoRow,
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            )
          : Row(
              children: [
                Expanded(child: infoRow),
                const SizedBox(width: 12),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ),
    );
  }

  Widget _buildAiCoachSkillCard() {
    const coachTeal = Color(0xFF10A37F);

    return MacCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 520;
          final infoRow = Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: coachTeal.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(
                  child: Icon(
                    CupertinoIcons.sparkles,
                    size: 24,
                    color: coachTeal,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'AI Coach Skill (Any AI + Slack MCP)',
                            style: AppTypography.headlineMd,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const MacStatusBadge(
                          label: 'Skill Ready',
                          color: coachTeal,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Copy the Pulse Coach Skill into your preferred AI assistant to build personalized plans (auto-detecting Slack MCP mileage logs when available), then paste the exported JSON into Training Plan.',
                      style: AppTypography.bodySm,
                    ),
                  ],
                ),
              ),
            ],
          );
          final button = MacPushButton(
            label: 'Open Training Plan',
            icon: CupertinoIcons.sparkles,
            isPrimary: true,
            onPressed: () => appState.setNavIndex(2),
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                infoRow,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerLeft, child: button),
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: infoRow),
              const SizedBox(width: 12),
              button,
            ],
          );
        },
      ),
    );
  }

  Widget _buildPairedDevicesSection(BuildContext context) {
    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Registered Garmin Devices', style: AppTypography.headlineMd),
              Text(
                '${appState.connectedDevices.length} device(s)',
                style: AppTypography.bodySm,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (!appState.isSignedIn)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'Sign in with Garmin Connect to view your paired watches, bike computers, and sensors.',
                  style: AppTypography.bodyMd,
                ),
              ),
            )
          else if (appState.connectedDevices.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  appState.isSyncing
                      ? 'Fetching your registered Garmin devices...'
                      : 'No registered devices returned by Garmin Connect.',
                  style: AppTypography.bodyMd,
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth > 900
                    ? 3
                    : (constraints.maxWidth < 520 ? 1 : 2);
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: appState.connectedDevices.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    mainAxisExtent: 108,
                  ),
                  itemBuilder: (context, index) => _buildDeviceTile(appState.connectedDevices[index]),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildDeviceTile(ConnectedDevice dev) {
    final isBike = dev.name.toLowerCase().contains('edge') || dev.category.toLowerCase().contains('bike');
    final icon = isBike ? Icons.directions_bike_rounded : Icons.watch_rounded;
    final accent = isBike ? AppColors.bikeSecondary : AppColors.accent;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(icon, size: 16, color: accent),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  dev.name,
                  style: AppTypography.headlineSm,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text(
            '${dev.category} • ${dev.firmwareVersion}',
            style: AppTypography.bodySm,
            overflow: TextOverflow.ellipsis,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  dev.lastSyncTime,
                  style: AppTypography.bodySm.copyWith(fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              MacStatusBadge(label: 'Paired', color: AppColors.runTertiary),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSyncSummaryCard() {
    final privacyCopy = Platform.isIOS
        ? 'All Garmin API requests are sent directly from your iPhone to Garmin Connect. Your password is never saved; only your OAuth session token is stored locally inside the iOS app sandbox.'
        : 'All Garmin API requests are sent directly from your Mac to Garmin Connect. Your password is never saved; only your OAuth session token is stored locally in macOS Application Support with user-only permissions.';
    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Data Privacy & Local Storage', style: AppTypography.headlineMd),
          const SizedBox(height: 8),
          Text(
            privacyCopy,
            style: AppTypography.bodyMd,
          ),
        ],
      ),
    );
  }

  Widget _buildAppUpdateCard(BuildContext context) {
    final update = appState.availableUpdate;
    final isChecking = appState.isCheckingForUpdates;
    final isInstalling = appState.isInstallingUpdate;
    final isPhone = Responsive.isPhone(context);

    final infoRow = Row(
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: (update != null ? AppColors.runTertiary : AppColors.accent)
                .withOpacity(0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            update != null
                ? CupertinoIcons.arrow_down_circle_fill
                : CupertinoIcons.cloud_download,
            size: 18,
            color: update != null ? AppColors.runTertiary : AppColors.accent,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text('Pulse App Updates', style: AppTypography.headlineMd),
                  MacStatusBadge(
                    label: 'v${appState.appVersion}',
                    color: AppColors.accent,
                  ),
                  if (update != null)
                    MacStatusBadge(
                      label: '${update.tagName} Available',
                      color: AppColors.runTertiary,
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                appState.updateStatusMessage ??
                    'Checks GitHub Releases (faizaanmadhani/pulse) and updates in place without unlinking Garmin or Strava.',
                style: AppTypography.bodySm,
              ),
            ],
          ),
        ),
      ],
    );

    final actionButton = (update != null && update.canAutoInstall)
        ? MacPushButton(
            label: isInstalling
                ? 'Installing…'
                : 'Install ${update.tagName} & Relaunch',
            icon: CupertinoIcons.arrow_down_circle_fill,
            isPrimary: true,
            isLoading: isInstalling,
            onPressed: isInstalling ? null : appState.installAvailableUpdate,
          )
        : MacPushButton(
            label: isChecking ? 'Checking…' : 'Check for Updates',
            icon: CupertinoIcons.refresh,
            isLoading: isChecking,
            onPressed: isChecking || isInstalling
                ? null
                : () => appState.checkForUpdates(silent: false),
          );

    return MacCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isPhone)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                infoRow,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerLeft, child: actionButton),
              ],
            )
          else
            Row(
              children: [
                Expanded(child: infoRow),
                const SizedBox(width: 12),
                actionButton,
              ],
            ),
          if (isInstalling) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: appState.updateDownloadProgress.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: AppColors.surfaceLowest,
                valueColor: AlwaysStoppedAnimation(AppColors.runTertiary),
              ),
            ),
          ],
          if (update != null && update.releaseNotes.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surfaceLowest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderDivider),
              ),
              child: Text(
                update.releaseNotes,
                style: AppTypography.bodySm,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          if (appState.updateError != null) ...[
            const SizedBox(height: 8),
            Text(
              appState.updateError!,
              style: AppTypography.bodySm.copyWith(color: AppColors.error),
            ),
          ],
        ],
      ),
    );
  }
}
