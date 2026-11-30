import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/editor_menu.dart';
import 'package:neuron_engine/editor_sidebar.dart';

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
