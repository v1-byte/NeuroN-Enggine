import 'package:flutter/material.dart';

import 'theme.dart';

/// Satu topik panduan: ringkasan, langkah, tips, dan (opsional) tombol untuk langsung membuka fiturnya.
class GuideTopic {
  const GuideTopic({
    required this.icon,
    required this.color,
    required this.title,
    required this.summary,
    required this.steps,
    this.tips = const [],
    this.openTarget,
    this.openLabel,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String summary;
  final List<String> steps;
  final List<String> tips;

  /// Nama bagian ('Beranda', 'Chat', 'Workspace') atau id alat ('Model Hub', 'Latih', dst.).
  final String? openTarget;
  final String? openLabel;
}

class GuideGroup {
  const GuideGroup(this.title, this.topics);
  final String title;
  final List<GuideTopic> topics;
}

const List<GuideGroup> kGuideGroups = [
  GuideGroup('MULAI', [
    GuideTopic(
      icon: Icons.rocket_launch_outlined,
      color: blue,
      title: 'Mulai cepat',
      summary: 'Tiga langkah dari nol sampai bisa chat dengan AI lokal di HP.',
      steps: [
        'Siapkan model GGUF: impor dari penyimpanan HP, atau unduh dari Model Hub / Hugging Face.',
        'Aktifkan model di Model Saya. Status di bagian atas Beranda berubah menjadi \"Lokal · …\" bila engine siap.',
        'Buka tab Chat di bawah, lalu ketik pertanyaan Anda.',
      ],
      tips: ['Model kecil (1–3 miliar parameter) lebih lancar di HP dengan RAM terbatas.', 'Semua proses berjalan di perangkat; tidak perlu akun.'],
      openTarget: 'Beranda',
      openLabel: 'Ke Beranda',
    ),
    GuideTopic(
      icon: Icons.home_outlined,
      color: blue,
      title: 'Beranda',
      summary: 'Ringkasan status engine, model aktif, dokumen pengetahuan, dan aktivitas terakhir.',
      steps: [
        'Ketuk kartu Engine aktif untuk membuka pengaturan mesin.',
        'Gunakan kartu pintasan untuk Chat, Import, Library, Edit AI, dan Log aktivitas.',
      ],
      openTarget: 'Beranda',
      openLabel: 'Ke Beranda',
    ),
    GuideTopic(
      icon: Icons.explore_outlined,
      color: blue,
      title: 'Navigasi dan alur kerja',
      summary: 'Cara berpindah antar bagian aplikasi dan urutan kerja yang disarankan.',
      steps: [
        'Bilah bawah punya tiga bagian: Beranda, Chat, dan Edit AI.',
        'Di Edit AI, tombol ☰ membuka pohon file (geser dari tepi kiri juga bisa), tombol AI berisi semua aksi AI, dan tombol ⋮ berisi semua menu editor.',
        'Alur yang disarankan: pilih model, unduh, jalankan, lalu chat dan edit. Ringkasannya ada di Bantuan → Alur Edit AI.',
        'Tutorial singkat bisa dibuka lagi kapan saja lewat tombol Tutorial di halaman ini atau Bantuan → Tutorial.',
      ],
      openTarget: 'Workspace',
      openLabel: 'Buka Edit AI',
    ),
  ]),
  GuideGroup('MODEL', [
    GuideTopic(
      icon: Icons.file_upload_outlined,
      color: green,
      title: 'Import model dan dokumen',
      summary: 'Masukkan model GGUF, dokumen pengetahuan, atau dataset training dari penyimpanan HP.',
      steps: [
        'Buka Impor, lalu pilih tujuan: Model lokal (GGUF), Knowledge / RAG, atau Dataset training.',
        'Pilih berkas dari Download atau penyimpanan internal.',
        'Berkas disalin ke ruang aplikasi, jadi bisa diaktifkan lagi kapan saja.',
      ],
      tips: ['Ruang penyimpanan kosong harus cukup untuk salinan model.', 'Impor lewat URL langsung, cloud storage, atau transfer LAN belum tersedia.'],
      openTarget: 'Impor',
      openLabel: 'Buka Impor',
    ),
    GuideTopic(
      icon: Icons.auto_awesome_outlined,
      color: green,
      title: 'Model Hub dan Hugging Face',
      summary: 'Unduh model langsung dari katalog siap pakai atau cari sendiri di Hugging Face.',
      steps: [
        'Model Hub: pilih model dari katalog (ada rekomendasi sesuai RAM perangkat), lalu unduh.',
        'Hugging Face: cari repositori, lihat format, berkas bobot, dan total ukurannya, lalu pilih berkas GGUF untuk diunduh.',
        '\"Unduh model lengkap\" mengantrekan semua shard bobot beserta berkas tokenizer dan konfigurasi yang terdeteksi.',
        'Untuk repositori privat atau gated, isi token Hugging Face (opsional).',
        'Unduhan berjalan di latar belakang. Pakai Wi-Fi agar kuota aman.',
      ],
      tips: ['Format selain GGUF (mis. safetensors) belum bisa dijalankan langsung di HP.'],
      openTarget: 'Model Hub',
      openLabel: 'Buka Model Hub',
    ),
    GuideTopic(
      icon: Icons.memory_outlined,
      color: green,
      title: 'Model Saya dan Model lokal',
      summary: 'Daftar model yang sudah terpasang di aplikasi.',
      steps: [
        'Model Saya: pilih dan aktifkan model yang ingin dipakai chat.',
        'Model lokal: impor dan kelola berkas GGUF.',
        'Menu di tiap model: Pakai, Rename, Verifikasi SHA-256, Lihat metadata, dan Hapus.',
        'Model yang diunduh dari Hugging Face punya ikon Periksa pembaruan untuk mengecek versi terbaru repositorinya.',
        'Di tab Chat, ganti model lewat pemilih \"Model Chat\" tanpa keluar dari percakapan.',
      ],
      tips: ['Verifikasi SHA-256 berguna untuk memastikan berkas tidak rusak setelah diunduh atau disalin.'],
      openTarget: 'Model Saya',
      openLabel: 'Buka Model Saya',
    ),
  ]),
  GuideGroup('CHAT', [
    GuideTopic(
      icon: Icons.chat_bubble_outline,
      color: purple,
      title: 'Chat',
      summary: 'Ngobrol dengan model lokal. Riwayat tersimpan di perangkat.',
      steps: [
        'Pilih model lewat \"Model Chat\" di bawah header, lalu ketik pesan dan kirim.',
        'Ikon riwayat membuka percakapan lama; ikon tambah memulai percakapan baru.',
        'Di bawah tiap jawaban ada aksi: Salin, Lanjutkan (jawaban terpotong), Ulangi, Edit, dan Perbaiki (kirim ke Copilot bila jawaban kurang tepat).',
        'Percakapan juga bisa disalin seluruhnya dari menu panel AI.',
      ],
      tips: ['Aktifkan RAG di Mesin & RAG bila ingin jawaban memakai dokumen pengetahuan Anda.'],
      openTarget: 'Chat',
      openLabel: 'Buka Chat',
    ),
    GuideTopic(
      icon: Icons.theater_comedy_outlined,
      color: purple,
      title: 'Persona dan gaya jawaban',
      summary: 'Atur peran AI dan seberapa konsisten atau kreatif jawabannya.',
      steps: [
        'Persona: pilih dari daftar, atau ketuk \"Persona baru\" untuk membuat sendiri (peran dan gaya jawaban). Persona yang sudah ada bisa diedit.',
        'Persona berlaku mulai pesan berikutnya dan menggantikan system prompt proyek; instruksi akurasi aplikasi tetap ditambahkan.',
        'Preset akurasi (per model): Akurat untuk fakta, hitungan, dan kode; Bawaan mengikuti pengaturan proyek; Kreatif untuk ide dan tulisan bebas.',
      ],
      tips: ['Preset Kreatif membuat jawaban lebih bervariasi tetapi lebih mudah meleset.', 'Nilai parameter yang Anda atur sendiri tampil sebagai kustom.'],
      openTarget: 'Chat',
      openLabel: 'Buka Chat',
    ),
    GuideTopic(
      icon: Icons.difference_outlined,
      color: purple,
      title: 'Terapkan kode dari jawaban AI',
      summary: 'Masukkan blok kode dari jawaban chat ke berkas yang sedang terbuka, setelah melihat diff-nya.',
      steps: [
        'Buka berkas di Edit AI, lalu kembali ke jawaban AI yang berisi blok kode dan ketuk Terapkan.',
        'Pilih cara menerapkan: Ganti seluruh berkas, Ganti pilihan (teks yang Anda pilih), atau Sisipkan di kursor.',
        'Periksa diff berwarna di lembar pratinjau, lalu ketuk Terapkan atau Batal. Hasilnya bisa dibatalkan dengan Undo.',
      ],
      tips: ['Pilih dulu teks di editor lalu minta \"Perbaiki pilihan\" agar jawaban cocok dengan Ganti pilihan.'],
      openTarget: 'Workspace',
      openLabel: 'Buka Edit AI',
    ),
    GuideTopic(
      icon: Icons.smart_toy_outlined,
      color: purple,
      title: 'Copilot',
      summary: 'Asisten yang memberi saran perbaikan konfigurasi dari contoh jawaban yang buruk.',
      steps: [
        'Dari Chat, pilih jawaban yang kurang bagus untuk dikirim ke Copilot, atau buka Copilot dari menu AI.',
        'Tulis keluhan singkat, lalu baca saran perubahan prompt atau parameter. Perubahan tampil sebagai diff berwarna.',
        'Evaluasi sebelum dan sesudah membantu membandingkan hasilnya. Terima atau tolak saran, dan gunakan Undo bertingkat bila perlu.',
        'Uji lagi di Chat.',
      ],
      tips: ['Copilot hanya mengubah berkas yang diizinkan, dan evaluasinya berbasis kata sehingga kasar.', 'Riwayat undo Copilot hilang saat aplikasi ditutup.'],
      openTarget: 'Copilot',
      openLabel: 'Buka Copilot',
    ),
    GuideTopic(
      icon: Icons.menu_book_outlined,
      color: purple,
      title: 'Pengetahuan / RAG',
      summary: 'Beri model akses ke dokumen Anda agar jawaban berdasar isi dokumen.',
      steps: [
        'Impor dokumen lewat Impor → Knowledge / RAG.',
        'Buka Pengetahuan / RAG untuk melihat dokumen dan jumlah potongan teks (chunk) yang terindeks.',
        'Nyalakan \"RAG di chat\" di Mesin & RAG.',
      ],
      tips: ['RAG mati secara bawaan. Pastikan chat biasa sudah berjalan baik sebelum menyalakannya.', 'Embedding membutuhkan engine yang mendukungnya.'],
      openTarget: 'Data & RAG',
      openLabel: 'Buka Pengetahuan',
    ),
  ]),
  GuideGroup('EDIT AI', [
    GuideTopic(
      icon: Icons.edit_note_outlined,
      color: amber,
      title: 'Edit AI (workspace)',
      summary: 'Editor bergaya VS Code: pohon file di kiri, tab di tengah, semua alat AI terbuka sebagai tab.',
      steps: [
        'Buka berkas proyek dari pohon file; berkas yang berubah ditandai titik kuning sampai disimpan.',
        'Bar menu editor berisi File, Edit, Tampilan, Buka, AI, Alat, dan Bantuan.',
        'Untuk chat/params.json tersedia mode Inspektur di menu Tampilan.',
        'Tab yang terbuka dipulihkan saat aplikasi dibuka lagi. Berkas engine/api.json sengaja tidak dibuka otomatis karena bisa berisi kunci API.',
      ],
      tips: ['Simpan dengan Simpan atau Simpan semua; Kembalikan ke versi tersimpan membuang perubahan dan bisa dibatalkan dengan Undo.'],
      openTarget: 'Workspace',
      openLabel: 'Buka Edit AI',
    ),
    GuideTopic(
      icon: Icons.find_in_page_outlined,
      color: amber,
      title: 'Cari, ganti, dan periksa masalah',
      summary: 'Alat bantu mengedit berkas JSON dan konfigurasi dengan aman.',
      steps: [
        'Cari dan ganti: buka dari menu Edit. Ke baris… ada di menu Buka.',
        'Rapikan JSON merapikan format berkas JSON yang aktif.',
        'Panel Masalah menampilkan kesalahan pada berkas aktif (menu Tampilan → Masalah). Pindah antar masalah dengan Masalah berikutnya / sebelumnya.',
        'Undo dan Redo tersedia di menu Edit; blok JSON yang panjang bisa dilipat.',
      ],
      openTarget: 'Workspace',
      openLabel: 'Buka Edit AI',
    ),
    GuideTopic(
      icon: Icons.terminal_rounded,
      color: amber,
      title: 'Palet perintah dan pintasan',
      summary: 'Jalankan perintah apa pun dengan mengetik, dan pakai pintasan bila keyboard fisik terhubung.',
      steps: [
        'Buka Palet perintah lewat menu Tampilan atau ikon terminal di activity bar, lalu ketik untuk menyaring.',
        'Palet juga berisi \"Buka: …\" untuk semua alat AI, Panduan penggunaan, dan Pintasan keyboard.',
        'Pintasan: Ctrl+S simpan, Ctrl+Shift+S simpan semua, Ctrl+F cari, Ctrl+G ke baris, Ctrl+Shift+P palet, Ctrl+Shift+M panel Masalah, F8 / Shift+F8 masalah berikutnya / sebelumnya, Shift+Alt+F rapikan JSON.',
      ],
      tips: ['Perintah yang tidak berlaku untuk berkas aktif tampil nonaktif.'],
      openTarget: 'Workspace',
      openLabel: 'Buka Edit AI',
    ),
    GuideTopic(
      icon: Icons.auto_awesome_outlined,
      color: amber,
      title: 'Tanya AI tentang berkas',
      summary: 'Minta model lokal menjelaskan atau memeriksa berkas yang sedang dibuka.',
      steps: [
        'Di Panel AI, pilih tugas untuk seluruh berkas: Jelaskan, Cari masalah, Audit keamanan, atau Ringkas.',
        'Untuk teks terpilih: Jelaskan pilihan atau Perbaiki pilihan. Hasil perbaikan bisa langsung diterapkan lewat Ganti pilihan.',
        'Isi dari model lokal mengisi berkas workspace tertentu dari header model GGUF yang aktif. Baca model lokal (rinci) menampilkan metadata, RoPE, token khusus, tensor, dan integritas.',
        'Minta Copilot periksa berkas ini meneruskan berkas aktif ke Copilot.',
      ],
      tips: ['Isi berkas yang dikirim dibatasi panjangnya karena model kecil punya konteks pendek.', 'Tombol Isi dari model lokal nonaktif di berkas yang tidak punya padanan di header GGUF.'],
      openTarget: 'Workspace',
      openLabel: 'Buka Edit AI',
    ),
    GuideTopic(
      icon: Icons.data_object_outlined,
      color: amber,
      title: 'Edit model (GGUF)',
      summary: 'Lihat dan ubah informasi di dalam berkas model.',
      steps: [
        'Info & kelola: info model, aktifkan, ganti nama, atau hapus.',
        'Metadata & template: header GGUF dan template chat, dengan pratinjau langsung yang merender percakapan contoh. Spasi dan baris baru ditandai agar kesalahan template mudah terlihat.',
        'Tokenizer: vocab dan token khusus (hanya baca). Gunakan Uji tokenisasi (opsi Tambah BOS/EOS dan Kenali token khusus) dan daftar token berhalaman.',
        'Parameter model: nilai bawaan model, lengkap dengan Uji cepat. Kembalikan ke proyek menghapus penimpasan.',
        'Privasi: lihat topik Privasi dan guardrail per model.',
      ],
      tips: ['Hanya metadata header yang diubah, bobot tidak. Hasilnya berupa salinan baru, jadi siapkan ruang sebesar model.', 'Simpan salinan model sebelum mengubah metadata.'],
      openTarget: 'Edit model',
      openLabel: 'Buka Edit model',
    ),
    GuideTopic(
      icon: Icons.shield_outlined,
      color: amber,
      title: 'Privasi dan guardrail per model',
      summary: 'Atur privasi.json milik sebuah model.',
      steps: [
        'Buka Privasi, lalu pilih berkas yang akan diedit.',
        'Ambil dan edit isinya. Penanda \"belum disimpan\" muncul bila ada perubahan.',
        'Pilih Simpan saja, atau Simpan & pakai untuk langsung menerapkannya.',
      ],
      tips: ['Guardrail bukan jaminan keamanan; tetap perlu validasi dan pengawasan manusia.'],
      openTarget: 'Edit privasi',
      openLabel: 'Buka Privasi',
    ),
    GuideTopic(
      icon: Icons.school_outlined,
      color: amber,
      title: 'Latih, LoRA, dan Bobot',
      summary: 'Fine-tuning lewat server training, pemasangan adapter, dan operasi tensor.',
      steps: [
        'Latih (LoRA/QLoRA): impor dan validasi dataset, pilih model dasar, lalu mulai training remote. Progres bisa dipantau, dihentikan, dan disambung.',
        'Adapter LoRA: pasang, lepas, dan uji adapter pada model.',
        'Bobot & tensor: kuantisasi, tanam LoRA ke model, atau gabung model dengan arsitektur yang sama.',
      ],
      tips: ['Training dan operasi bobot berjalan di server HTTPS; HP hanya mengirim dan memantau.', 'Gabung model memakai rata-rata linear dan butuh RAM server besar.'],
      openTarget: 'Latih',
      openLabel: 'Buka Latih',
    ),
    GuideTopic(
      icon: Icons.timer_outlined,
      color: amber,
      title: 'Benchmark',
      summary: 'Ukur kecepatan dan kualitas model.',
      steps: [
        'Benchmark: jalankan uji kecepatan, auto-tune thread, uji kualitas mini, dan lihat perkiraan RAM pada model aktif.',
        'Benchmark A/B: bandingkan 2 sampai 5 model pada soal yang sama.',
      ],
      tips: ['Uji kualitas berbasis kata kunci sehingga hasilnya kasar; anggap sebagai perbandingan relatif.'],
      openTarget: 'Benchmark',
      openLabel: 'Buka Benchmark',
    ),
  ]),
  GuideGroup('PENGATURAN', [
    GuideTopic(
      icon: Icons.settings_outlined,
      color: muted,
      title: 'Mesin, fitur, dan hardware',
      summary: 'Atur engine lokal, guardrail, dan pantau kesehatan perangkat.',
      steps: [
        'Mesin & RAG: model aktif, runtime native, dan RAG di chat (ikon gerigi di header).',
        'Fitur & guardrail: tool calling, kata terlarang, dan regex.',
        'Hardware: kesehatan perangkat dan mesin.',
      ],
      tips: ['Inferensi lokal membutuhkan runtime llama.cpp yang cocok dengan arsitektur HP.'],
      openTarget: 'Engine',
      openLabel: 'Buka Mesin & RAG',
    ),
    GuideTopic(
      icon: Icons.inventory_2_outlined,
      color: muted,
      title: 'Library',
      summary: 'Kelola model dan sumber knowledge yang ada di perangkat dalam satu halaman.',
      steps: [
        'Pakai filter di atas (Semua, Model, Knowledge, Dataset, Adapter) untuk menyaring isi.',
        'Bagian MODEL menampilkan model lokal dan statusnya (Aktif atau Tersimpan), dengan pintasan Edit metadata.',
        'Bagian KNOWLEDGE menampilkan dokumen yang menjadi sumber RAG. Ikon Import file menambah berkas baru.',
      ],
      tips: ['Bagian Dataset dan Adapter di Library masih ringkasan kosong; kelola dataset di Latih dan adapter di Adapter LoRA.'],
      openTarget: 'Library',
      openLabel: 'Buka Library',
    ),
    GuideTopic(
      icon: Icons.palette_outlined,
      color: muted,
      title: 'Tema dan log',
      summary: 'Ganti warna aksen aplikasi dan lihat riwayat operasi.',
      steps: [
        'Tema: pilih Midnight, Ocean, Amethyst, Emerald, atau Amber. Pilihan tersimpan.',
        'Log aktivitas: riwayat operasi engine, chat, dan file untuk melacak masalah.',
      ],
      openTarget: 'Tema',
      openLabel: 'Buka Tema',
    ),
    GuideTopic(
      icon: Icons.system_update_alt,
      color: muted,
      title: 'Pembaruan dan Tentang',
      summary: 'Cek versi aplikasi dan pasang rilis baru.',
      steps: [
        'Saat aplikasi dibuka, NeuroN memeriksa rilis baru di GitHub Releases. Bila ada, muncul dialog \"Update NeuroN tersedia\".',
        'Pilih Unduh & pasang untuk melanjutkan ke installer Android, atau Nanti untuk melewatinya.',
        'Bantuan → Tentang NeuroN menampilkan versi dan informasi pembuat.',
      ],
      tips: ['Pengecekan update gagal tanpa mengganggu penggunaan bila tidak ada koneksi.'],
    ),
  ]),
];


/// Halaman Panduan Penggunaan Fitur. [onOpen] dipanggil dengan target topik, lalu halaman ditutup.
class PanduanPage extends StatefulWidget {
  const PanduanPage({super.key, this.onOpen, this.onTutorial});

  final ValueChanged<String>? onOpen;
  final VoidCallback? onTutorial;

  @override
  State<PanduanPage> createState() => _PanduanPageState();
}

class _PanduanPageState extends State<PanduanPage> {
  String _q = '';

  bool _match(GuideTopic t) {
    final q = _q.trim().toLowerCase();
    if (q.isEmpty) return true;
    return t.title.toLowerCase().contains(q) ||
        t.summary.toLowerCase().contains(q) ||
        t.steps.any((s) => s.toLowerCase().contains(q)) ||
        t.tips.any((s) => s.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final groups = <GuideGroup>[];
    for (final g in kGuideGroups) {
      final topics = g.topics.where(_match).toList();
      if (topics.isNotEmpty) groups.add(GuideGroup(g.title, topics));
    }
    return Scaffold(
      backgroundColor: ink,
      appBar: AppBar(
        backgroundColor: panel,
        title: const Text('Panduan penggunaan', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        actions: [
          if (widget.onTutorial != null)
            TextButton.icon(
              onPressed: widget.onTutorial,
              icon: const Icon(Icons.school_outlined, size: 18),
              label: const Text('Tutorial'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          TextField(
            onChanged: (v) => setState(() => _q = v),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 20),
              hintText: 'Cari fitur, mis. import, RAG, LoRA…',
            ),
          ),
          const SizedBox(height: 14),
          if (groups.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: Text('Tidak ada topik yang cocok.', style: TextStyle(color: muted, fontSize: 13))),
            ),
          for (final g in groups) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
              child: Text(g.title, style: const TextStyle(color: muted, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.4)),
            ),
            for (final t in g.topics) _topicCard(t),
          ],
        ],
      ),
    );
  }

  Widget _topicCard(GuideTopic t) => Card(
        color: panel,
        margin: const EdgeInsets.only(bottom: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: line)),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: PageStorageKey<String>('guide_${t.title}'),
            initiallyExpanded: _q.trim().isNotEmpty,
            tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            leading: Icon(t.icon, color: t.color),
            title: Text(t.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(t.summary, style: const TextStyle(color: muted, fontSize: 11.5, height: 1.35)),
            ),
            children: [
              for (var i = 0; i < t.steps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      margin: const EdgeInsets.only(right: 10, top: 1),
                      decoration: BoxDecoration(color: t.color.withOpacity(.18), shape: BoxShape.circle),
                      child: Text('${i + 1}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: t.color)),
                    ),
                    Expanded(child: Text(t.steps[i], style: const TextStyle(fontSize: 12.5, height: 1.45))),
                  ]),
                ),
              if (t.tips.isNotEmpty) ...[
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(9)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final tip in t.tips)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Icon(Icons.lightbulb_outline, size: 14, color: amber),
                          const SizedBox(width: 8),
                          Expanded(child: Text(tip, style: const TextStyle(fontSize: 11.5, color: muted, height: 1.4))),
                        ]),
                      ),
                  ]),
                ),
              ],
              if (t.openTarget != null && widget.onOpen != null) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: () => widget.onOpen!(t.openTarget!),
                    icon: const Icon(Icons.arrow_forward, size: 16),
                    label: Text(t.openLabel ?? 'Buka fitur'),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
}

/// Buka halaman panduan. [onOpen] menerima target fitur setelah halaman ditutup.
Future<void> showPanduan(BuildContext context, {ValueChanged<String>? onOpen, VoidCallback? onTutorial}) async {
  String? target;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (ctx) => PanduanPage(
      onOpen: onOpen == null
          ? null
          : (t) {
              target = t;
              Navigator.of(ctx).pop();
            },
      onTutorial: onTutorial,
    ),
  ));
  final t = target;
  if (t != null && onOpen != null) onOpen(t);
}
