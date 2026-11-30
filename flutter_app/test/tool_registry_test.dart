import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/tool_registry.dart';

void main() {
  test('id dan label alat unik (label dipakai sebagai nama tab)', () {
    final ids = kAllTools.map((t) => t.id).toList();
    final labels = kAllTools.map((t) => t.label).toList();
    expect(ids.toSet().length, ids.length);
    expect(labels.toSet().length, labels.length);
  });

  test('semua alat AI ada di satu daftar: latih, tensor, tokenizer, model', () {
    for (final id in ['Latih', 'LoRA', 'Ubah bobot', 'Tokenizer', 'Parameter model', 'Edit model', 'Edit privasi', 'Model Saya', 'Model Hub', 'Copilot', 'Benchmark', 'Benchmark A/B', 'Impor', 'Engine', 'Fitur', 'Tema', 'Library', 'Activity']) {
      expect(toolById(id), isNotNull, reason: id);
    }
  });

  test('setiap kelompok punya judul dan isi', () {
    for (final g in kToolGroups) {
      expect(g.title, isNotEmpty);
      expect(g.tools, isNotEmpty);
    }
  });

  test('toolLabel memakai label alat, id tak dikenal ditampilkan apa adanya', () {
    expect(toolLabel('Ubah bobot'), 'Bobot & tensor');
    expect(toolLabel('tidak-ada'), 'tidak-ada');
    expect(toolById('tidak-ada'), isNull);
  });
}
