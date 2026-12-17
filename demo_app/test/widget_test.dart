import 'package:demo_app/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ticking a task updates the count', (tester) async {
    await tester.pumpWidget(const DemoApp());
    expect(find.text('0 of 3 done'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();
    expect(find.text('1 of 3 done'), findsOneWidget);
  });
}
