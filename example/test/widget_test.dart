import 'package:can_bus_toolkit_example/app/app_state.dart';
import 'package:can_bus_toolkit_example/app/saved_commands.dart';
import 'package:can_bus_toolkit_example/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('starts without a USB plugin and runs the demo vehicle', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    // No native plugin in widget tests: answer the plugin's event channels silently.
    for (final name in [
      'deviceEvents',
      'frameBatches',
      'busStates',
      'statistics',
    ]) {
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        EventChannel('dev.flutter.pigeon.can_bus_toolkit.CanUsbEventApi.$name'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    }
    final state = AppState(await Settings.load());
    await tester.pumpWidget(CanBusToolkitExampleApp(state: state));
    await tester.runAsync(state.init);
    await tester.pump();
    expect(find.text('Devices'), findsOneWidget);
    expect(find.textContaining('USB unavailable'), findsOneWidget);

    await tester.tap(find.text('Demo vehicle'));
    await tester.pumpAndSettle();
    expect(
      find.text('Listen-only'),
      findsOneWidget,
      reason: 'first connection defaults to listen-only',
    );
    await tester.tap(find.text('Connect'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(state.isDemo, isTrue);
    expect(state.isConnected, isTrue);
    expect(state.config.listenOnly, isTrue);
    expect(state.frames.total, greaterThan(0));

    await tester.runAsync(state.disconnect);
    await tester.pump(const Duration(seconds: 1));
    expect(state.isConnected, isFalse);

    // Dispose screens and state so their timers stop.
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}
