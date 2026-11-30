import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/activity_bar.dart';

void main() {
  testWidgets('activity bar: ketuk item dan tampilkan lencana', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          ActivityBar(
            items: [
              ActivityBarItem(icon: Icons.folder_copy_outlined, tooltip: 'Explorer', selected: true, onTap: () => taps++),
              ActivityBarItem(icon: Icons.error_outline_rounded, tooltip: 'Masalah', badge: 120, onTap: () {}),
            ],
            bottomItems: [ActivityBarItem(icon: Icons.settings_outlined, tooltip: 'Pengaturan', onTap: () {})],
          ),
        ]),
      ),
    ));
    expect(find.text('99+'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.folder_copy_outlined));
    expect(taps, 1);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
  });
}
