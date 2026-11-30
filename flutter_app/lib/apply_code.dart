/// Cara menerapkan blok kode dari jawaban AI ke berkas yang terbuka.
enum ApplyMode { replaceFile, replaceSelection, insertAtCursor }

String applyModeLabel(ApplyMode m) => switch (m) {
      ApplyMode.replaceFile => 'Ganti seluruh berkas',
      ApplyMode.replaceSelection => 'Ganti pilihan',
      ApplyMode.insertAtCursor => 'Sisipkan di kursor',
    };

/// True bila ada teks yang benar-benar terpilih (bukan sekadar kursor).
bool hasSelection(int start, int end) => start >= 0 && end >= 0 && start != end;

/// Hasil penerapan [code] pada [text]. Offset di luar rentang atau -1 dianggap akhir teks.
/// Fungsi murni: tidak mengubah apa pun; pemanggil memutuskan setelah melihat diff.
String applyCode(ApplyMode mode, String text, int selStart, int selEnd, String code) {
  int clamp(int v) => v < 0 ? text.length : (v > text.length ? text.length : v);
  var s = clamp(selStart);
  var e = clamp(selEnd);
  if (s > e) {
    final t = s;
    s = e;
    e = t;
  }
  switch (mode) {
    case ApplyMode.replaceFile:
      // Pertahankan baris baru di akhir berkas bila aslinya ada.
      return text.endsWith('\n') && !code.endsWith('\n') ? '$code\n' : code;
    case ApplyMode.replaceSelection:
      return text.replaceRange(s, e, code);
    case ApplyMode.insertAtCursor:
      return text.replaceRange(e, e, code);
  }
}
