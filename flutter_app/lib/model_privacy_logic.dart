import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'bridge.dart';
import 'privacy_logic.dart';

/// Mode privasi per model lokal.
/// - ketat: aturan model dipakai + instruksi balasan "private".
/// - kustom: aturan model dipakai apa adanya (diedit sendiri).
/// - terbuka: semua kata terlarang dan regex dikosongkan + instruksi balasan "open".
enum PrivacyMode { ketat, kustom, terbuka }

String privacyModeLabel(PrivacyMode m) => switch (m) {
      PrivacyMode.ketat => 'Ketat',
      PrivacyMode.kustom => 'Kustom',
      PrivacyMode.terbuka => 'Terbuka penuh',
    };

String privacyModeHint(PrivacyMode m) => switch (m) {
      PrivacyMode.ketat => 'Pakai aturan privasi model dan minta model menjaga rahasia.',
      PrivacyMode.kustom => 'Edit sendiri kata terlarang dan regex. Tidak ada yang diubah otomatis.',
      PrivacyMode.terbuka => 'Tanpa filter kata/regex dan jawaban seluas mungkin. Anda yang mengatur.',
    };

String _key(String path) => 'privacy_mode:${path.split('/').last}';

/// Null = pengguna belum pernah memilih mode untuk model ini (tidak ada yang diubah otomatis).
Future<PrivacyMode?> loadPrivacyMode(String path) async {
  final p = await SharedPreferences.getInstance();
  final v = p.getString(_key(path));
  for (final m in PrivacyMode.values) {
    if (m.name == v) return m;
  }
  return null;
}

Future<void> savePrivacyMode(String path, PrivacyMode mode) async {
  final p = await SharedPreferences.getInstance();
  await p.setString(_key(path), mode.name);
}

/// Ubah `responseMode` di features/features.json tanpa menyentuh field lain.
Future<void> setResponseMode(String mode) async {
  Map<String, dynamic> json = {};
  try {
    final d = jsonDecode(await Bridge.read('features/features.json'));
    if (d is Map) json = Map<String, dynamic>.from(d);
  } catch (_) {}
  json['responseMode'] = mode;
  await Bridge.write('features/features.json', const JsonEncoder.withIndent('  ').convert(json));
}

/// Terapkan [mode] untuk model [path]. Guardrail dan responseMode hanya berubah bila model sedang aktif.
Future<void> applyPrivacyMode(String path, PrivacyMode mode, {required bool isActive}) async {
  if (mode == PrivacyMode.terbuka) {
    await Bridge.privacyApply(path, buildPrivacyJson(const [], const []), use: false);
    if (isActive) {
      await Bridge.saveGuardrails(const [], const []);
      await setResponseMode('open');
    }
  } else if (mode == PrivacyMode.ketat && isActive) {
    await setResponseMode('private');
  }
  await savePrivacyMode(path, mode);
}

/// Dipanggil setelah model dipilih untuk Chat: guardrail mengikuti privasi MODEL ITU.
/// Tanpa mode tersimpan, tidak ada yang berubah (perilaku lama tetap).
Future<void> syncPrivacyOnSelect(String path) async {
  final mode = await loadPrivacyMode(path);
  if (mode == null) return;
  if (mode == PrivacyMode.terbuka) {
    await Bridge.saveGuardrails(const [], const []);
    await setResponseMode('open');
    return;
  }
  final r = await Bridge.privacyLoad(path);
  if (r['exists'] == true) {
    final p = previewPrivacy(r['text'] as String? ?? '');
    if (p.ok) await Bridge.saveGuardrails(p.words, p.regex);
  }
  if (mode == PrivacyMode.ketat) await setResponseMode('private');
}

/// Tebakan kuantisasi dari nama berkas, mis. "Q4_K_M". Kosong bila tidak dikenali.
String quantFromName(String name) {
  final m = RegExp(r'(IQ\d\w*|Q\d(?:_K)?(?:_[SML0-9])?|BF16|F16|F32)', caseSensitive: false).firstMatch(name);
  return m == null ? '' : m.group(0)!.toUpperCase();
}
