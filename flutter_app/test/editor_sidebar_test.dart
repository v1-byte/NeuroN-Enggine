import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/editor_menu.dart';
import 'package:neuron_engine/editor_sidebar.dart';
import 'package:neuron_engine/tool_registry.dart';

void main() {
  group('buildFileTree', () {
    test('mengelompokkan per folder; folder lebih dulu lalu file', () {
      final root = buildFileTree(['Modelfile', 'chat/params.json', 'chat/template.jinja', 'model/ops.json']);
      expect(root.children.map((c) => c.name).toList(), ['chat', 'model', 'Modelfile']);
      final chat = root.children.first;
      expect(chat.isDir, true);
      expect(chat.children.map((c) => c.path).toList(), ['chat/params.json', 'chat/template.jinja']);
    });

    test('daftar kosong menghasilkan pohon kosong', () {
      expect(buildFileTree(const []).children, isEmpty);
    });
  });

  group('FileTreeSidebar', () {
    Widget host({required void Function(String) onOpen, String? active, bool Function(String)? dirty}) => MaterialApp(
          home: Scaffold(
            body: FileTreeSidebar(
              paths: const ['chat/params.json', 'model/ops.json'],
              active: active,
              isDirty: dirty ?? (_) => false,
              onOpen: onOpen,
            ),
          ),
        );

    testWidgets('mengetuk file memanggil onOpen dengan path penuh', (tester) async {
      String? opened;
      await tester.pumpWidget(host(onOpen: (p) => opened = p));
      await tester.tap(find.text('params.json'));
      expect(opened, 'chat/params.json');
    });

    testWidgets('folder bisa dilipat', (tester) async {
      await tester.pumpWidget(host(onOpen: (_) {}));
      expect(find.text('params.json'), findsOneWidget);
      await tester.tap(find.text('chat'));
      await tester.pump();
      expect(find.text('params.json'), findsNothing);
      expect(find.text('ops.json'), findsOneWidget);
    });

    testWidgets('titik kuning tampil untuk file yang belum disimpan', (tester) async {
      await tester.pumpWidget(host(onOpen: (_) {}, dirty: (p) => p == 'model/ops.json'));
      expect(find.byIcon(Icons.circle), findsOneWidget);
    });
  });

  group('FileTreeSidebar dengan alat AI (satu pohon)', () {
    Widget host({void Function(String)? onTool, String? activeTool, Set<String> open = const {}}) => MaterialApp(
          home: Scaffold(
            body: FileTreeSidebar(
              paths: const ['chat/params.json', 'model/ops.json'],
              active: null,
              isDirty: (_) => false,
              onOpen: (_) {},
              toolGroups: kToolGroups,
              activeTool: activeTool,
              openTools: open,
              onOpenTool: onTool,
            ),
          ),
        );

    // Daftar panjang dan ListView hanya membangun baris yang terlihat: pakai layar tinggi agar semua baris ada.
    Future<void> show(WidgetTester tester, Widget w) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(w);
    }

    testWidgets('file project dan alat AI tampil di pohon yang sama', (tester) async {
      await show(tester, host());
      expect(find.text('EXPLORER'), findsOneWidget);
      expect(find.text('FILE PROJECT'), findsOneWidget);
      expect(find.text('params.json'), findsOneWidget);
      expect(find.text('LATIH & TENSOR'), findsOneWidget);
      expect(find.text('Latih (LoRA/QLoRA)'), findsOneWidget);
      expect(find.text('Bobot & tensor'), findsOneWidget);
      expect(find.text('Tokenizer'), findsOneWidget);
      expect(find.text('PENGATURAN'), findsOneWidget);
      expect(find.text('Mesin & RAG'), findsOneWidget);
      expect(find.text('Log aktivitas'), findsOneWidget);
    });

    testWidgets('mengetuk alat memanggil onOpenTool dengan id-nya', (tester) async {
      String? opened;
      await show(tester, host(onTool: (id) => opened = id));
      await tester.tap(find.text('Latih (LoRA/QLoRA)'));
      expect(opened, 'Latih');
      await tester.tap(find.text('Bobot & tensor'));
      expect(opened, 'Ubah bobot');
    });

    testWidgets('kelompok alat bisa dilipat', (tester) async {
      await show(tester, host());
      expect(find.text('Tokenizer'), findsOneWidget);
      await tester.tap(find.text('EDIT MODEL'));
      await tester.pump();
      expect(find.text('Tokenizer'), findsNothing);
      expect(find.text('Latih (LoRA/QLoRA)'), findsOneWidget);
    });

    testWidgets('bagian FILE PROJECT bisa dilipat tanpa menyembunyikan alat', (tester) async {
      await show(tester, host());
      await tester.tap(find.text('FILE PROJECT'));
      await tester.pump();
      expect(find.text('params.json'), findsNothing);
      expect(find.text('Latih (LoRA/QLoRA)'), findsOneWidget);
    });

    testWidgets('alat yang tabnya terbuka diberi penanda', (tester) async {
      await show(tester, host(open: {'Latih', 'Tokenizer'}));
      expect(find.byIcon(Icons.circle), findsNWidgets(2));
    });
  });

  testWidgets('showEditorMenuSheet menutup lembar lalu menjalankan aksi; item nonaktif tidak bisa diketuk', (tester) async {
    var ran = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () => showEditorMenuSheet(ctx, title: 'AI', menus: [
              EditorMenu('AI', [
                EditorMenuItem('Aktif', onTap: () => ran++),
                const EditorMenuItem('Mati'),
              ]),
            ]),
            child: const Text('buka'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mati'));
    await tester.pumpAndSettle();
    expect(ran, 0);
    expect(find.text('Aktif'), findsOneWidget);
    await tester.tap(find.text('Aktif'));
    await tester.pumpAndSettle();
    expect(ran, 1);
    expect(find.text('Aktif'), findsNothing);
  });
}
