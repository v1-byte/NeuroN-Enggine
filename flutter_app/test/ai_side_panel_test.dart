import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/ai_side_panel.dart';
import 'package:neuron_engine/editor_menu.dart';
import 'package:neuron_engine/file_prompt.dart';

void main() {
  testWidgets('panel AI: tampilkan model, jalankan perintah, lipat', (tester) async {
    var ran = 0;
    var closed = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 280,
          child: AiSidePanel(
            entries: [
              EditorMenuItem('Buka Copilot', icon: Icons.smart_toy_outlined, onTap: () => ran++),
              const EditorMenuSeparator(),
              const EditorMenuItem('Nonaktif', icon: Icons.block),
            ],
            modelName: 'Foundation-Sec 8B',
            onClose: () => closed++,
            onModels: () {},
          ),
        ),
      ),
    ));
    expect(find.text('Foundation-Sec 8B'), findsOneWidget);
    await tester.tap(find.text('Buka Copilot'));
    await tester.tap(find.text('Nonaktif'));
    expect(ran, 1);
    await tester.tap(find.byTooltip('Lipat panel AI'));
    expect(closed, 1);
  });

  testWidgets('FoldHandle: label mengikuti keadaan', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Row(children: [FoldHandle(side: FoldSide.left, open: true, onTap: () => taps++)])),
    ));
    expect(find.byTooltip('Lipat panel kiri'), findsOneWidget);
    await tester.tap(find.byType(FoldHandle));
    expect(taps, 1);
  });

  testWidgets('panel AI dengan Chat: tab Chat dulu, tab Perintah bisa dibuka', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 340,
          child: AiSidePanel(
            entries: [EditorMenuItem('Buka Copilot', icon: Icons.smart_toy_outlined, onTap: () {})],
            modelName: 'alpha-Q4_K_M.gguf',
            onClose: () {},
            onModels: () {},
            chat: const Center(child: Text('ISI CHAT')),
            modelSelector: const Text('PEMILIH MODEL'),
          ),
        ),
      ),
    ));
    expect(find.text('PEMILIH MODEL'), findsOneWidget);
    expect(find.text('ISI CHAT'), findsOneWidget);
    expect(find.text('Buka Copilot'), findsNothing);
    await tester.tap(find.text('Perintah'));
    await tester.pump();
    expect(find.text('Buka Copilot'), findsOneWidget);
    expect(find.text('ISI CHAT'), findsNothing);
  });

  testWidgets('aksi cepat berkas: kirim tugas, nonaktif saat sibuk atau tanpa berkas', (tester) async {
    FileTask? got;
    Future<void> show({String? file, bool busy = false}) => tester.pumpWidget(MaterialApp(
          home: Scaffold(body: FileQuickActions(fileName: file, busy: busy, onTask: (t) => got = t)),
        ));
    await show(file: 'params.json');
    await tester.tap(find.text('Audit keamanan'));
    expect(got, FileTask.securityReview);
    got = null;
    await show(file: 'params.json', busy: true);
    await tester.tap(find.text('Jelaskan'), warnIfMissed: false);
    expect(got, isNull);
    await show();
    expect(find.text('Buka berkas untuk memakai aksi cepat'), findsOneWidget);
  });

  testWidgets('chip pilihan hanya tampil saat ada teks terpilih', (tester) async {
    SelectionTask? got;
    Future<void> show(int n) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: FileQuickActions(fileName: 'a.json', busy: false, onTask: (_) {}, selectionChars: n, onSelectionTask: (t) => got = t),
          ),
        ));
    await show(0);
    expect(find.text('Perbaiki pilihan'), findsNothing);
    await show(42);
    expect(find.textContaining('42 karakter'), findsOneWidget);
    await tester.tap(find.text('Perbaiki pilihan'));
    expect(got, SelectionTask.fix);
  });

  testWidgets('header Chat: tombol Chat baru dan Salin percakapan', (tester) async {
    var fresh = 0;
    var copy = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 340,
          child: AiSidePanel(
            entries: const [],
            modelName: 'm',
            onClose: () {},
            onModels: () {},
            chat: const SizedBox.shrink(),
            onNewChat: () => fresh++,
            onCopyChat: () => copy++,
          ),
        ),
      ),
    ));
    await tester.tap(find.byTooltip('Chat baru'));
    await tester.tap(find.byTooltip('Salin percakapan'));
    expect(fresh, 1);
    expect(copy, 1);
  });
}
