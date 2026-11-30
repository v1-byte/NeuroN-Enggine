import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/model_privacy_logic.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('tebak kuantisasi dari nama berkas', () {
    expect(quantFromName('qwen2.5-0.5b-instruct-q4_k_m.gguf'), 'Q4_K_M');
    expect(quantFromName('model-F16.gguf'), 'F16');
    expect(quantFromName('polos.gguf'), '');
  });

  test('mode privasi tersimpan per berkas model', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await loadPrivacyMode('/m/a.gguf'), isNull);
    await savePrivacyMode('/m/a.gguf', PrivacyMode.terbuka);
    expect(await loadPrivacyMode('/x/a.gguf'), PrivacyMode.terbuka);
    expect(await loadPrivacyMode('/m/b.gguf'), isNull);
  });
}
