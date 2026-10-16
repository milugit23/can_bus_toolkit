import 'package:can_bus_toolkit_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('example app starts', (tester) async {
    await tester.pumpWidget(const CanBusToolkitExampleApp());
    expect(find.text('CAN Bus Toolkit'), findsOneWidget);
  });
}
