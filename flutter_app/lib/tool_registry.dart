import 'package:flutter/material.dart';

/// Satu alat AI yang tampil sebagai node di pohon file Edit AI dan terbuka sebagai TAB di editor
/// yang sama (bukan halaman terpisah). [id] juga dipakai sebagai nama halaman di FeatureWorkspace.
class ToolEntry {
  const ToolEntry(this.id, this.label, this.icon, this.hint);

  final String id;
  final String label;
  final IconData icon;

  /// Keterangan singkat: tooltip di pohon dan petunjuk di palet perintah.
  final String hint;
}

/// Satu kelompok alat di pohon, mis. "LATIH & TENSOR".
class ToolGroup {
  const ToolGroup(this.title, this.tools);

  final String title;
  final List<ToolEntry> tools;
}

/// Semua alat AI di satu tempat. Urutan di sini = urutan di pohon file.
const List<ToolGroup> kToolGroups = [
  ToolGroup('MODEL', [
    ToolEntry('Model Saya', 'Model Saya', Icons.memory_outlined, 'Pilih dan gunakan model terpasang'),
    ToolEntry('Model lokal', 'Model lokal', Icons.phone_android_outlined, 'Impor dan kelola berkas GGUF'),
    ToolEntry('Model Hub', 'Model Hub', Icons.auto_awesome_outlined, 'Katalog model siap unduh'),
    ToolEntry('Hugging Face', 'Hugging Face', Icons.cloud_download_outlined, 'Cari dan unduh dari Hugging Face'),
    ToolEntry('Impor', 'Impor model', Icons.file_upload_outlined, 'Semua sumber impor model dan dokumen'),
  ]),
  ToolGroup('EDIT MODEL', [
    ToolEntry('Edit model', 'Info & kelola', Icons.edit_note_outlined, 'Info model, aktifkan, ganti nama, hapus'),
    ToolEntry('Metadata GGUF', 'Metadata & template', Icons.data_object_outlined, 'Header GGUF dan template chat'),
    ToolEntry('Tokenizer', 'Tokenizer', Icons.token_outlined, 'Vocab dan token khusus'),
    ToolEntry('Parameter model', 'Parameter model', Icons.tune_rounded, 'Parameter bawaan model'),
    ToolEntry('Edit privasi', 'Privasi', Icons.shield_outlined, 'Privasi dan guardrail per model'),
  ]),
  ToolGroup('LATIH & TENSOR', [
    ToolEntry('Latih', 'Latih (LoRA/QLoRA)', Icons.school_outlined, 'Fine-tuning lewat server training'),
    ToolEntry('LoRA', 'Adapter LoRA', Icons.layers_outlined, 'Pasang, lepas, dan uji adapter'),
    ToolEntry('Ubah bobot', 'Bobot & tensor', Icons.grid_on_outlined, 'Kuantisasi, tanam LoRA, gabung model'),
    ToolEntry('Benchmark', 'Benchmark', Icons.timer_outlined, 'Kecepatan dan kualitas'),
    ToolEntry('Benchmark A/B', 'Benchmark A/B', Icons.compare_arrows, 'Bandingkan 2 sampai 5 model'),
  ]),
  ToolGroup('AI & DATA', [
    ToolEntry('Copilot', 'Copilot', Icons.smart_toy_outlined, 'Saran perbaikan konfigurasi'),
    ToolEntry('Data & RAG', 'Pengetahuan / RAG', Icons.menu_book_outlined, 'Dokumen dan indeks pengetahuan'),
    ToolEntry('Hardware', 'Hardware', Icons.speed_outlined, 'Kesehatan perangkat dan mesin'),
  ]),
  ToolGroup('PENGATURAN', [
    ToolEntry('Engine', 'Mesin & RAG', Icons.settings_outlined, 'Model aktif, runtime native, RAG di chat'),
    ToolEntry('Fitur', 'Fitur & guardrail', Icons.rule_outlined, 'Tool calling, kata terlarang, regex'),
    ToolEntry('Tema', 'Tema', Icons.palette_outlined, 'Warna aksen'),
    ToolEntry('Library', 'Library', Icons.inventory_2_outlined, 'Ringkasan model dan dokumen pengetahuan'),
    ToolEntry('Activity', 'Log aktivitas', Icons.history_outlined, 'Riwayat operasi engine, chat, dan file'),
  ]),
];

/// Daftar datar semua alat.
Iterable<ToolEntry> get kAllTools sync* {
  for (final g in kToolGroups) {
    yield* g.tools;
  }
}

/// Alat dengan [id] tertentu, atau null bila tidak dikenal.
ToolEntry? toolById(String id) {
  for (final t in kAllTools) {
    if (t.id == id) return t;
  }
  return null;
}

/// Nama tab untuk [id]; id tak dikenal ditampilkan apa adanya.
String toolLabel(String id) => toolById(id)?.label ?? id;
