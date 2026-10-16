import 'package:flutter/material.dart';

void main() {
  runApp(const CanBusToolkitExampleApp());
}

/// Demo app for can_bus_toolkit. Screens are added in phase 10.
class CanBusToolkitExampleApp extends StatelessWidget {
  /// Creates the demo app.
  const CanBusToolkitExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CAN Bus Toolkit',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: Scaffold(
        appBar: AppBar(title: const Text('CAN Bus Toolkit')),
        body: const Center(child: Text('can_bus_toolkit example')),
      ),
    );
  }
}
