/// Aksi cepat "tanya model tentang berkas yang sedang dibuka".
/// Logika murni (tanpa Flutter) supaya mudah diuji.
enum FileTask { explain, findIssues, securityReview, summarize }

String fileTaskLabel(FileTask t) => switch (t) {
      FileTask.explain => 'Jelaskan',
      FileTask.findIssues => 'Cari masalah',
      FileTask.securityReview => 'Audit keamanan',
      FileTask.summarize => 'Ringkas',
    };

String _instruction(FileTask t, String path) => switch (t) {
      FileTask.explain => 'Jelaskan berkas `$path` ini dengan bahasa sederhana: tujuan tiap bagian dan nilai pentingnya.',
      FileTask.findIssues =>
        'Periksa berkas `$path` ini. Cari kesalahan, nilai yang tidak wajar, atau ketidakkonsistenan, lalu sarankan perbaikannya.',
      FileTask.securityReview =>
        'Audit keamanan berkas `$path` ini (konfigurasi milik saya sendiri): cari rahasia yang tertanam, izin yang terlalu longgar, '
            'dan pengaturan berisiko, lalu beri saran perbaikan yang aman.',
      FileTask.summarize => 'Ringkas isi berkas `$path` dalam 5 poin.',
    };

/// Batas isi berkas yang dikirim. Model kecil punya konteks pendek, jadi sisanya dipotong.
const kFilePromptMaxChars = 4000;

class FilePrompt {
  const FilePrompt(this.text, {required this.truncated, required this.sentChars, required this.totalChars});
  final String text;
  final bool truncated;
  final int sentChars;
  final int totalChars;
}

/// Pagar kode yang lebih panjang dari barisan backtick terpanjang di isi berkas,
/// agar isi berkas tidak bisa menutup blok lebih awal.
String _fenceFor(String content) {
  var longest = 0;
  var run = 0;
  for (final r in content.runes) {
    if (r == 0x60) {
      run++;
      if (run > longest) longest = run;
    } else {
      run = 0;
    }
  }
  return '`' * (longest < 3 ? 3 : longest + 1);
}

String _langOf(String path) {
  final i = path.lastIndexOf('.');
  if (i < 0 || i == path.length - 1) return '';
  final ext = path.substring(i + 1).toLowerCase();
  return RegExp(r'^[a-z0-9]{1,6}$').hasMatch(ext) ? ext : '';
}

/// Susun prompt: satu kalimat instruksi, lalu isi berkas dalam blok kode.
FilePrompt buildFilePrompt(FileTask task, String path, String content, {int maxChars = kFilePromptMaxChars}) {
  final total = content.length;
  final cut = total > maxChars;
  var body = cut ? content.substring(0, maxChars) : content;
  if (cut) {
    // Jangan memotong di tengah pasangan surrogate.
    final last = body.codeUnitAt(body.length - 1);
    if (last >= 0xD800 && last <= 0xDBFF) body = body.substring(0, body.length - 1);
  }
  final fence = _fenceFor(body);
  final note = cut ? '\n(Isi dipotong: $maxChars dari $total karakter dikirim.)' : '';
  final text = '${_instruction(task, path)}$note\n\n$fence${_langOf(path)}\n$body\n$fence';
  return FilePrompt(text, truncated: cut, sentChars: body.length, totalChars: total);
}

/// Tugas untuk potongan teks yang sedang dipilih di editor.
enum SelectionTask { explain, fix }

String selectionTaskLabel(SelectionTask t) => switch (t) {
      SelectionTask.explain => 'Jelaskan pilihan',
      SelectionTask.fix => 'Perbaiki pilihan',
    };

/// Prompt untuk teks terpilih. Tugas `fix` meminta satu blok kode berisi versi perbaikan saja,
/// sehingga hasilnya cocok dengan tombol Terapkan > Ganti pilihan.
FilePrompt buildSelectionPrompt(SelectionTask task, String path, String selected, {int maxChars = kFilePromptMaxChars}) {
  final total = selected.length;
  final cut = total > maxChars;
  var body = cut ? selected.substring(0, maxChars) : selected;
  if (cut) {
    final last = body.codeUnitAt(body.length - 1);
    if (last >= 0xD800 && last <= 0xDBFF) body = body.substring(0, body.length - 1);
  }
  final fence = _fenceFor(body);
  final ask = switch (task) {
    SelectionTask.explain => 'Jelaskan potongan berikut dari berkas `$path` dengan bahasa sederhana.',
    SelectionTask.fix =>
      'Perbaiki potongan berikut dari berkas `$path`. Balas dengan satu blok kode berisi versi perbaikan saja, '
          'tanpa mengubah bagian lain, lalu jelaskan perubahannya dalam satu atau dua kalimat.',
  };
  final note = cut ? '\n(Pilihan dipotong: $maxChars dari $total karakter dikirim.)' : '';
  return FilePrompt('$ask$note\n\n$fence${_langOf(path)}\n$body\n$fence', truncated: cut, sentChars: body.length, totalChars: total);
}
