import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/panduan_page.dart';
import 'package:neuron_engine/tool_registry.dart';

void main() {
  testWidgets('panduan menampilkan topik dan bisa dicari', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PanduanPage()));
    expect(find.text('Panduan penggunaan'), findsOneWidget);
    expect(find.text('Mulai cepat'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'lora');
    await tester.pump();
    expect(find.text('Latih, LoRA, dan Bobot'), findsOneWidget);
    expect(find.text('Mulai cepat'), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzzzzz');
    await tester.pump();
    expect(find.text('Tidak ada topik yang cocok.'), findsOneWidget);
  });

  testWidgets('tombol buka fitur memanggil onOpen dengan target', (tester) async {
    String? opened;
    await tester.pumpWidget(MaterialApp(home: PanduanPage(onOpen: (t) => opened = t)));
    await tester.tap(find.text('Mulai cepat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ke Beranda').first);
    await tester.pump();
    expect(opened, 'Beranda');
  });

  test('semua topik punya langkah dan target yang dikenal', () {
    for (final g in kGuideGroups) {
      for (final t in g.topics) {
        expect(t.steps, isNotEmpty, reason: t.title);
      }
    }
  });

  test('openTarget mengarah ke bagian atau alat yang ada', () {
    const sections = {'Beranda', 'Chat', 'Workspace'};
    for (final g in kGuideGroups) {
      for (final t in g.topics) {
        final target = t.openTarget;
        if (target == null) continue;
        expect(sections.contains(target) || toolById(target) != null, isTrue, reason: '${t.title} -> $target');
      }
    }
  });

  test('setiap alat AI di registry punya topik panduan', () {
    final targets = {for (final g in kGuideGroups) for (final t in g.topics) if (t.openTarget != null) t.openTarget};
    // Alat yang dijelaskan sebagai bagian dari topik lain.
    const covered = {'Model lokal', 'Hugging Face', 'Metadata GGUF', 'Tokenizer', 'Parameter model', 'LoRA', 'Ubah bobot', 'Benchmark A/B', 'Hardware', 'Fitur', 'Activity'};
    for (final tool in kAllTools) {
      expect(targets.contains(tool.id) || covered.contains(tool.id), isTrue, reason: tool.id);
    }
  });
}
