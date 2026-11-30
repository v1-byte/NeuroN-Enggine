import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/editor_flow.dart';
import 'package:neuron_engine/syntax_highlight.dart';

void main() {
  test('belum ada file → langkah 1 (Pilih)', () {
    expect(editorFlowStep(hasFile: false, dirty: false, errors: 0), 0);
    expect(editorFlowStep(hasFile: false, dirty: true, errors: 3), 0);
  });
  test('file terbuka tanpa perubahan → langkah 2 (Edit)', () {
    expect(editorFlowStep(hasFile: true, dirty: false, errors: 0), 1);
  });
  test('ada perubahan dan galat → langkah 3 (Periksa)', () {
    expect(editorFlowStep(hasFile: true, dirty: true, errors: 2), 2);
  });
  test('ada perubahan tanpa galat → langkah 4 (Simpan)', () {
    expect(editorFlowStep(hasFile: true, dirty: true, errors: 0), 3);
  });
  test('petunjuk ada untuk semua langkah', () {
    for (var i = 0; i < kEditorFlowSteps.length; i++) {
      expect(editorFlowHint(i, errors: 1).isNotEmpty, true);
    }
    expect(editorFlowHint(2, errors: 2), contains('2 galat'));
  });
  test('breadcrumb', () {
    expect(breadcrumbParts(null), ['Project']);
    expect(breadcrumbParts('chat/params.json'), ['Project', 'chat', 'params.json']);
  });
  test('label bahasa', () {
    expect(languageLabel(SyntaxLanguage.json), 'JSON');
    expect(languageLabel(SyntaxLanguage.none), 'Teks biasa');
  });
}
