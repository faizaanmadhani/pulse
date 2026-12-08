import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_training_hub/components/top_hud.dart';
import 'package:pulse_training_hub/state/app_state.dart';
import 'package:pulse_training_hub/views/device_sync_view.dart';

void main() {
  testWidgets('DeviceSyncView and TopHud render Local Wi-Fi Sync card cleanly', (tester) async {
    final appState = AppState(autoRestoreSession: false);
    addTearDown(appState.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TopHud(appState: appState),
              Expanded(child: DeviceSyncView(appState: appState)),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Local Wi-Fi Sync (Mac ↔ iPhone)'), findsOneWidget);
    expect(
      find.text(
        'Open Pulse on your Mac or iPhone on the same Wi-Fi network to pair and sync automatically.',
      ),
      findsOneWidget,
    );
  });
}
