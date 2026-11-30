import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/splash.dart';

void main() {
  testWidgets('animasi pembuka selesai lalu menampilkan aplikasi', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashGate(child: Text('isi-app'))));
    expect(find.text('isi-app'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('isi-app'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('isi-app'), findsOneWidget);
  });

  testWidgets('ketuk layar melewati animasi', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashGate(child: Text('isi-app'))));
    await tester.tap(find.byType(FrostbyteSplash));
    await tester.pumpAndSettle();
    expect(find.text('isi-app'), findsOneWidget);
  });

  testWidgets('enabled=false langsung menampilkan aplikasi', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashGate(enabled: false, child: Text('isi-app'))));
    expect(find.text('isi-app'), findsOneWidget);
  });
}
