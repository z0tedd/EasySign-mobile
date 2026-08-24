// Smoke test: the app boots and renders the recognition screen even when
// the camera/model plugins are unavailable (errors are caught internally and
// surfaced via the status chip).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/main.dart';
import 'package:rsl_sign/src/ui/recognition_screen.dart';

void main() {
  testWidgets('app boots to recognition screen', (WidgetTester tester) async {
    await tester.pumpWidget(const RslSignApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(RecognitionScreen), findsOneWidget);
    // The status chip is always present in the top bar.
    expect(find.byType(Icon), findsWidgets);
  });
}
