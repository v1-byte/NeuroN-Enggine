import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/apply_code.dart';
import 'package:neuron_engine/apply_code_sheet.dart';
import 'package:neuron_engine/chat_pane.dart';
import 'package:neuron_engine/markdown_text.dart';

Future<void> open(WidgetTester tester, {required String text, required String code, int s = -1, int e = -1, String path = 'a.txt', void Function(ApplyMode?)? onResult}) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (c) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () async {
              final r = await showApplyCodeSheet(c, path: path, text: text, selStart: s, selEnd: e, code: code);
              onResult?.call(r);
            },
            child: const Text('buka'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('buka'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Terapkan mengembalikan mode default (ganti berkas) bila tanpa pilihan', (tester) async {
    ApplyMode? got;
    await open(tester, text: 'a\nb', code: 'a\nX', onResult: (r) => got = r);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('Ganti pilihan'), findsNothing);
    await tester.tap(find.text('Terapkan'));
    await tester.pumpAndSettle();
    expect(got, ApplyMode.replaceFile);
  });

  testWidgets('dengan pilihan, mode Ganti pilihan tersedia dan dipilih lebih dulu', (tester) async {
    ApplyMode? got;
    await open(tester, text: 'abc\ndef', code: 'ZZ', s: 4, e: 7, onResult: (r) => got = r);
    expect(find.text('Ganti pilihan'), findsOneWidget);
    await tester.tap(find.text('Terapkan'));
    await tester.pumpAndSettle();
    expect(got, ApplyMode.replaceSelection);
  });

  testWidgets('tanpa perubahan: tombol Terapkan nonaktif; Batal mengembalikan null', (tester) async {
    ApplyMode? got = ApplyMode.replaceFile;
    await open(tester, text: 'same', code: 'same', onResult: (r) => got = r);
    expect(find.text('Tidak ada perubahan.'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(got, isNull);
  });

  testWidgets('peringatan bila hasil JSON tidak valid', (tester) async {
    await open(tester, text: '{"a":1}', code: '{"a":', path: 'x.json');
    expect(find.textContaining('bukan JSON yang valid'), findsOneWidget);
  });

  testWidgets('blok kode jawaban punya tombol Terapkan saat callback diberikan', (tester) async {
    String? code;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: RichMessage(text: 'Ini:\n```json\n{"a":1}\n```', onApplyCode: (c, l) => code = c))),
    ));
    await tester.tap(find.text('Terapkan'));
    expect(code, '{"a":1}');
  });

  testWidgets('tanpa callback, tombol Terapkan tidak ada', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RichMessage(text: '```\nx\n```'))));
    expect(find.text('Terapkan'), findsNothing);
  });

  test('chatTranscript melewati baris error dan kosong', () {
    final t = chatTranscript(const [
      ChatLine('user', 'halo'),
      ChatLine('assistant', 'hai'),
      ChatLine('error', 'gagal'),
      ChatLine('assistant', ''),
    ]);
    expect(t, 'Anda:\nhalo\n\nAI:\nhai');
  });
}
