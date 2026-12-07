// This is a basic Flutter widget test for KineticApp.

import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_app/main.dart';

void main() {
  testWidgets('KineticApp onboarding smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const KineticApp());

    // Verify that the initial welcome screen is rendered.
    expect(find.text("Let's move."), findsOneWidget);
  });
}
