import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/model_library_page.dart';
import 'package:neuron_engine/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('neuron/project'),
      (call) async => call.method == 'localModels'
          ? [
              {'name': 'alpha-Q4_K_M.gguf', 'path': '/m/alpha.gguf', 'size': 500 * 1024 * 1024, 'active': true},
              {'name': 'beta-Q5_K_M.gguf', 'path': '/m/beta.gguf', 'size': 900 * 1024 * 1024, 'active': false},
            ]
          : null,
    );
  });

  testWidgets('menampilkan dua model dan memilih model kedua', (tester) async {
    String? used;
    await tester.pumpWidget(MaterialApp(
      theme: neuronTheme(),
      home: ModelLibraryPage(
        onUse: (p) async {
          used = p;
          return true;
        },
        onEdit: (_) {},
        onOpenHub: () {},
        onLog: (_, __) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('alpha-Q4_K_M.gguf'), findsOneWidget);
    expect(find.text('Buka Chat'), findsOneWidget);
    await tester.tap(find.text('Gunakan di Chat'));
    await tester.pumpAndSettle();
    expect(used, '/m/beta.gguf');
  });

  testWidgets('kartu punya aksi Edit dan Hapus yang terlihat', (tester) async {
    String? edited;
    await tester.pumpWidget(MaterialApp(
      theme: neuronTheme(),
      home: ModelLibraryPage(
        onUse: (_) async => true,
        onEdit: (p) => edited = p,
        onOpenHub: () {},
        onLog: (_, __) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsNWidgets(2));
    expect(find.text('Hapus'), findsNWidgets(2));
    await tester.tap(find.text('Hapus').first); // model aktif: hanya petunjuk, tidak ada dialog
    await tester.pump();
    expect(find.text('Hapus model?'), findsNothing);
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    expect(edited, '/m/beta.gguf');
  });
}
