import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/editor_menu.dart';

void main() {
  const sep = EditorMenuSeparator();
  EditorMenuItem item(String label, {VoidCallback? onTap}) => EditorMenuItem(label, onTap: onTap);

  group('normalizeEntries', () {
    test('membuang pemisah di awal, akhir, dan yang beruntun', () {
      final out = normalizeEntries([sep, item('A'), sep, sep, item('B'), sep]);
      expect(out.length, 3);
      expect(out[0], isA<EditorMenuItem>());
      expect(out[1], isA<EditorMenuSeparator>());
      expect(out[2], isA<EditorMenuItem>());
    });

    test('ikut merapikan isi submenu', () {
      final out = normalizeEntries([
        EditorSubmenu('S', [sep, item('A'), sep]),
      ]);
      final sub = out.single as EditorSubmenu;
      expect(sub.entries.length, 1);
    });

    test('daftar kosong tetap kosong', () {
      expect(normalizeEntries(const []), isEmpty);
      expect(normalizeEntries([sep, sep]), isEmpty);
    });
  });

  group('EditorMenuItem', () {
    test('nonaktif bila onTap null', () {
      expect(item('A').enabled, false);
      expect(item('A', onTap: () {}).enabled, true);
    });
  });

  test('flattenItems menelusuri submenu', () {
    final labels = flattenItems([
      item('A'),
      sep,
      EditorSubmenu('S', [item('B'), EditorSubmenu('T', [item('C')])]),
    ]).map((e) => e.label).toList();
    expect(labels, ['A', 'B', 'C']);
  });

  group('EditorMenuBar', () {
    Widget host(List<EditorMenu> menus) => MaterialApp(home: Scaffold(body: EditorMenuBar(menus: menus)));

    testWidgets('menampilkan judul menu dan membuka item', (tester) async {
      var saved = 0;
      await tester.pumpWidget(host([
        EditorMenu('Berkas', [item('Simpan', onTap: () => saved++), item('Tutup')]),
        EditorMenu('Edit', [item('Undo')]),
      ]));
      expect(find.text('Berkas'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Simpan'), findsNothing);

      await tester.tap(find.text('Berkas'));
      await tester.pumpAndSettle();
      expect(find.text('Simpan'), findsOneWidget);

      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(saved, 1);
      expect(find.text('Simpan'), findsNothing); // menu menutup setelah dipilih
    });

    testWidgets('item nonaktif tidak menjalankan apa pun', (tester) async {
      await tester.pumpWidget(host([
        EditorMenu('Berkas', [item('Tutup')]),
      ]));
      await tester.tap(find.text('Berkas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tutup'));
      await tester.pumpAndSettle();
      expect(find.text('Tutup'), findsOneWidget); // masih terbuka karena item nonaktif
    });

    testWidgets('label pintasan tampil bila showShortcuts', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: EditorMenuBar(menus: [
            EditorMenu('Berkas', [EditorMenuItem('Simpan', shortcut: 'Ctrl+S', onTap: () {})]),
          ]),
        ),
      ));
      await tester.tap(find.text('Berkas'));
      await tester.pumpAndSettle();
      expect(find.text('Ctrl+S'), findsOneWidget);
    });

    testWidgets('submenu terbuka dan menjalankan item di dalamnya', (tester) async {
      var picked = '';
      await tester.pumpWidget(host([
        EditorMenu('Buka', [
          EditorSubmenu('Pindah ke tab', [
            EditorMenuItem('chat/params.json', checked: true, onTap: () => picked = 'chat'),
          ]),
        ]),
      ]));
      await tester.tap(find.text('Buka'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pindah ke tab'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('chat/params.json'));
      await tester.pumpAndSettle();
      expect(picked, 'chat');
    });
  });
}
