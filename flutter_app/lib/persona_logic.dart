import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persona (mirip "Pals" di PocketPal): peran + gaya jawaban yang bisa dipilih di Chat.
/// Logika murni (tanpa UI) supaya bisa dites. Persona dikirim per permintaan ke native (lihat Bridge.chat);
/// system prompt persona menggantikan system prompt proyek, dan instruksi akurasi aplikasi tetap ditambahkan.

const int kPersonaNameMax = 40;
const int kPersonaPromptMax = 2000; // sama dengan ChatResponsePrompt.MAX_PERSONA_CHARS di Kotlin
const int kPersonaMax = 30;
const String kPersonaDefaultId = 'default';

class Persona {
  const Persona({
    required this.id,
    required this.name,
    this.emoji = '🙂',
    this.prompt = '',
    this.temperature,
    this.builtin = false,
  });

  final String id;
  final String name;
  final String emoji;

  /// Kosong = pakai system prompt proyek apa adanya.
  final String prompt;

  /// null = pakai suhu bawaan model/proyek.
  final double? temperature;
  final bool builtin;

  bool get isDefault => id == kPersonaDefaultId;

  Persona copyWith({String? name, String? emoji, String? prompt, double? temperature, bool clearTemperature = false}) => Persona(
        id: id,
        name: name ?? this.name,
        emoji: emoji ?? this.emoji,
        prompt: prompt ?? this.prompt,
        temperature: clearTemperature ? null : (temperature ?? this.temperature),
        builtin: builtin,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'emoji': emoji,
        'prompt': prompt,
        if (temperature != null) 'temperature': temperature,
      };

  factory Persona.fromJson(Map<String, dynamic> j) => Persona(
        id: (j['id'] as String?)?.trim().isNotEmpty == true ? (j['id'] as String).trim() : newPersonaId(),
        name: ((j['name'] as String?) ?? '').trim(),
        emoji: ((j['emoji'] as String?) ?? '').trim().isEmpty ? '🙂' : (j['emoji'] as String).trim(),
        prompt: (j['prompt'] as String?) ?? '',
        temperature: (j['temperature'] as num?)?.toDouble(),
      );
}

/// Persona bawaan. Tidak bisa diubah/dihapus; salin lewat "Duplikat" untuk memodifikasi.
const List<Persona> kBuiltinPersonas = [
  Persona(id: kPersonaDefaultId, name: 'Asisten umum', emoji: '🤖', builtin: true),
  Persona(
    id: 'tutor',
    name: 'Tutor sabar',
    emoji: '🎓',
    builtin: true,
    temperature: 0.4,
    prompt: 'Kamu adalah tutor yang sabar. Jelaskan konsep langkah demi langkah dengan bahasa sederhana dan satu contoh singkat. '
        'Setelah menjelaskan, ajukan satu pertanyaan kecil untuk mengecek pemahaman. Jangan langsung memberi jawaban akhir '
        'bila pengguna sedang berlatih soal; beri petunjuk dulu.',
  ),
  Persona(
    id: 'coder',
    name: 'Teman ngoding',
    emoji: '💻',
    builtin: true,
    temperature: 0.2,
    prompt: 'Kamu adalah pair programmer berpengalaman. Beri kode yang ringkas dan benar dalam blok kode, sebutkan bahasa/versi yang '
        'diasumsikan, dan jelaskan alasan pilihan dalam 1-3 kalimat. Jika permintaan ambigu, tanyakan satu hal yang paling penting. '
        'Jangan mengarang nama fungsi atau library; katakan bila tidak yakin.',
  ),
  Persona(
    id: 'translator',
    name: 'Penerjemah ID↔EN',
    emoji: '🌐',
    builtin: true,
    temperature: 0.2,
    prompt: 'Kamu adalah penerjemah. Jika teks pengguna berbahasa Indonesia, terjemahkan ke bahasa Inggris; jika berbahasa Inggris, '
        'terjemahkan ke bahasa Indonesia. Keluarkan hanya terjemahannya, tanpa penjelasan, kecuali pengguna memintanya.',
  ),
  Persona(
    id: 'editor',
    name: 'Editor tulisan',
    emoji: '✍️',
    builtin: true,
    temperature: 0.5,
    prompt: 'Kamu adalah editor. Perbaiki ejaan, tata bahasa, dan kejelasan teks pengguna tanpa mengubah maknanya. '
        'Tampilkan versi yang sudah diperbaiki lebih dulu, lalu daftar singkat perubahan penting.',
  ),
];

int _idCounter = 0;

/// ID unik untuk persona buatan pengguna (tanpa dependensi uuid).
String newPersonaId() => 'u${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_idCounter++).toRadixString(36)}';

/// Kembalikan pesan galat, atau null bila persona valid.
String? validatePersona(Persona p) {
  if (p.name.trim().isEmpty) return 'Nama persona wajib diisi.';
  if (p.name.trim().length > kPersonaNameMax) return 'Nama terlalu panjang (maks $kPersonaNameMax karakter).';
  if (p.prompt.length > kPersonaPromptMax) return 'Instruksi terlalu panjang (maks $kPersonaPromptMax karakter).';
  final t = p.temperature;
  if (t != null && (t.isNaN || t < 0 || t > 2)) return 'Suhu harus antara 0 dan 2.';
  return null;
}

/// Argumen `persona` untuk Bridge.chat; null bila persona tidak mengubah apa pun (perilaku sama seperti tanpa persona).
Map<String, dynamic>? personaToChatArg(Persona? p) {
  if (p == null) return null;
  final prompt = p.prompt.trim();
  if (prompt.isEmpty && p.temperature == null) return null;
  return {
    'prompt': prompt.length > kPersonaPromptMax ? prompt.substring(0, kPersonaPromptMax) : prompt,
    if (p.temperature != null) 'temperature': p.temperature,
  };
}

/// Semua persona: bawaan dulu, lalu buatan pengguna.
List<Persona> allPersonas(List<Persona> custom) => [...kBuiltinPersonas, ...custom];

/// Cari persona aktif; jatuh ke bawaan "Asisten umum" bila id tidak ditemukan (misalnya sudah dihapus).
Persona resolvePersona(String? id, List<Persona> custom) {
  for (final p in allPersonas(custom)) {
    if (p.id == id) return p;
  }
  return kBuiltinPersonas.first;
}

/// Salin persona bawaan/buatan menjadi persona baru milik pengguna.
Persona duplicatePersona(Persona p) => Persona(
      id: newPersonaId(),
      name: '${p.name} (salinan)'.length > kPersonaNameMax ? p.name : '${p.name} (salinan)',
      emoji: p.emoji,
      prompt: p.prompt,
      temperature: p.temperature,
    );

/// Ekspor satu persona sebagai JSON yang bisa dikirim ke orang lain (skema "neuron-persona/1"). Tanpa id: ID dibuat baru saat impor.
String personaToShareJson(Persona p) => const JsonEncoder.withIndent('  ').convert({
      'schema': 'neuron-persona/1',
      'name': p.name,
      'emoji': p.emoji,
      'prompt': p.prompt,
      if (p.temperature != null) 'temperature': p.temperature,
    });

/// Impor dari JSON hasil [personaToShareJson]. Melempar [FormatException] dengan pesan yang bisa ditampilkan.
/// Teks dari sumber lain diperlakukan sebagai data: hanya field yang dikenal yang dibaca, dan hasilnya divalidasi.
Persona personaFromShareJson(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw.trim());
  } catch (_) {
    throw const FormatException('Teks bukan JSON yang valid.');
  }
  if (decoded is! Map || decoded['schema'] != 'neuron-persona/1') {
    throw const FormatException('Bukan persona NeuroN (schema neuron-persona/1 tidak ditemukan).');
  }
  final p = Persona(
    id: newPersonaId(),
    name: ((decoded['name'] as String?) ?? '').trim(),
    emoji: ((decoded['emoji'] as String?) ?? '').trim().isEmpty ? '🙂' : (decoded['emoji'] as String).trim(),
    prompt: (decoded['prompt'] as String?) ?? '',
    temperature: (decoded['temperature'] as num?)?.toDouble(),
  );
  final err = validatePersona(p);
  if (err != null) throw FormatException(err);
  return p;
}

/// Ganti persona dengan id yang sama, atau tambahkan di akhir. Batas [kPersonaMax]; yang paling lama tetap di depan.
List<Persona> upsertPersona(List<Persona> custom, Persona p) {
  final i = custom.indexWhere((x) => x.id == p.id);
  if (i >= 0) return [...custom]..[i] = p;
  if (custom.length >= kPersonaMax) throw const FormatException('Jumlah persona sudah mencapai batas ($kPersonaMax). Hapus sebagian dulu.');
  return [...custom, p];
}

List<Persona> removePersona(List<Persona> custom, String id) => custom.where((p) => p.id != id).toList();

const _kCustomKey = 'personas_v1';
const _kActiveKey = 'persona_active_v1';

Future<List<Persona>> loadCustomPersonas() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_kCustomKey);
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => Persona.fromJson(Map<String, dynamic>.from(e)))
        .where((p) => validatePersona(p) == null && !p.builtin)
        .take(kPersonaMax)
        .toList();
  } catch (_) {
    return const []; // data rusak tidak boleh menghalangi chat
  }
}

Future<void> saveCustomPersonas(List<Persona> custom) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_kCustomKey, jsonEncode(custom.map((e) => e.toJson()).toList()));
}

Future<String?> loadActivePersonaId() async => (await SharedPreferences.getInstance()).getString(_kActiveKey);

Future<void> saveActivePersonaId(String id) async => (await SharedPreferences.getInstance()).setString(_kActiveKey, id);
