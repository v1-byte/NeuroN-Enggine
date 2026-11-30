import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/chat_pane.dart';
import 'package:neuron_engine/file_prompt.dart';

void main() {
  test('prompt memuat instruksi, path, dan isi berkas dalam blok kode', () {
    final p = buildFilePrompt(FileTask.explain, 'chat/params.json', '{"a":1}');
    expect(p.truncated, false);
    expect(p.text.contains('chat/params.json'), true);
    expect(p.text.contains('```json\n{"a":1}\n```'), true);
  });

  test('berkas panjang dipotong dan diberi catatan', () {
    final p = buildFilePrompt(FileTask.summarize, 'a.txt', 'x' * 5000, maxChars: 100);
    expect(p.truncated, true);
    expect(p.sentChars, 100);
    expect(p.totalChars, 5000);
    expect(p.text.contains('100 dari 5000'), true);
  });

  test('pagar kode lebih panjang dari backtick di dalam isi berkas', () {
    final p = buildFilePrompt(FileTask.findIssues, 'doc.md', 'a\n```\nb\n```\n');
    expect(p.text.contains('````md'), true);
  });

  test('pemotongan tidak merusak pasangan surrogate (emoji)', () {
    final p = buildFilePrompt(FileTask.explain, 'a.txt', 'ab😀cd', maxChars: 3);
    expect(p.sentChars, 2); // emoji tidak ikut karena terpotong di tengah
  });

  test('ekstensi tidak wajar tidak dijadikan bahasa blok kode', () {
    final p = buildFilePrompt(FileTask.explain, 'Makefile', 'all:');
    expect(p.text.contains('```\nall:\n```'), true);
  });

  testWidgets('pesan panjang dilipat lalu bisa dibuka', (tester) async {
    final long = 'baris pertama\n${List.filled(40, 'isi panjang sekali').join('\n')}';
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CollapsibleText(long)))));
    expect(find.textContaining('Tampilkan semua'), findsOneWidget);
    await tester.tap(find.textContaining('Tampilkan semua'));
    await tester.pump();
    expect(find.text('Ciutkan'), findsOneWidget);
  });

  testWidgets('pesan pendek tidak dilipat', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CollapsibleText('halo'))));
    expect(find.textContaining('Tampilkan semua'), findsNothing);
  });

  test('prompt pilihan: fix meminta satu blok kode, explain tidak', () {
    final fix = buildSelectionPrompt(SelectionTask.fix, 'a.dart', 'int x = ;');
    expect(fix.text.contains('satu blok kode'), true);
    expect(fix.text.contains('```dart\nint x = ;\n```'), true);
    final ex = buildSelectionPrompt(SelectionTask.explain, 'a.dart', 'int x = 1;');
    expect(ex.text.contains('satu blok kode'), false);
  });

  test('prompt pilihan panjang dipotong', () {
    final p = buildSelectionPrompt(SelectionTask.explain, 'a.txt', 'y' * 300, maxChars: 50);
    expect(p.truncated, true);
    expect(p.sentChars, 50);
  });
}
