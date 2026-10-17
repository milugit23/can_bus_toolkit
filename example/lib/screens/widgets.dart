import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:flutter/material.dart';

import '../app/app_state.dart';

/// Provides [AppState] to the widget tree.
class AppScope extends InheritedWidget {
  /// Creates the scope.
  const AppScope({super.key, required this.state, required super.child});

  /// Shared state.
  final AppState state;

  /// The nearest [AppState].
  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.state;

  /// The nearest [AppState] without subscribing to changes (safe in callbacks).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.state;

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      !identical(state, oldWidget.state);
}

/// Bus state as a small coloured chip.
class BusStatusChip extends StatelessWidget {
  /// Creates the chip.
  const BusStatusChip({super.key, required this.state});

  /// Shared state.
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final s = state.status.state;
    final (color, label) = switch (s) {
      CanBusState.active => (Colors.green, 'Active'),
      CanBusState.errorWarning => (Colors.amber, 'Warning'),
      CanBusState.errorPassive => (Colors.orange, 'Passive'),
      CanBusState.busOff => (Colors.red, 'Bus-off'),
      CanBusState.connecting => (Colors.blueGrey, 'Connecting'),
      CanBusState.disconnected => (Colors.grey, 'Offline'),
    };
    return Chip(
      avatar: CircleAvatar(backgroundColor: color, radius: 6),
      label: Text(
        state.isConnected
            ? '$label · ${state.config.bitrate.label}${state.config.listenOnly ? ' · LO' : ''}'
            : label,
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}

/// Shown on screens that need an open bus.
class NotConnected extends StatelessWidget {
  /// Creates the placeholder.
  const NotConnected({
    super.key,
    this.message =
        'Connect an adapter or start the demo vehicle on the Devices screen.',
  });

  /// Explanation.
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.usb_off,
            size: 48,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

/// Shows an error in a snack bar.
void showError(BuildContext context, Object error) {
  final text = error is CanException ? error.message : '$error';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Shows a short message in a snack bar.
void showInfo(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Monospace text style for frame data.
TextStyle mono(BuildContext context, {Color? color, FontWeight? weight}) =>
    TextStyle(
      fontFamily: 'monospace',
      fontSize: 13,
      color: color,
      fontWeight: weight,
    );
