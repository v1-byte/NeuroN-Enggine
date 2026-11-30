# Copilot: saran perbaikan konfigurasi + eval sebelum/sesudah

> **Status UI Flutter (2026-11-30):** layar **Edit AI → AI & DATA → Copilot** kini lengkap: diff berwarna per berkas (nomor baris lama/baru, +N −M, pilihan Diff/Sebelum/Usulan), **Uji usulan** (eval sebelum → sesudah tanpa menyimpan), terima/tolak per berkas, **Terapkan yang ditinjau**, **Tolak semua**, serta **Riwayat patch** dengan undo bertingkat. Belum dikompilasi dan belum diuji di perangkat dengan model nyata. Lihat [MIGRASI_FLUTTER.md](MIGRASI_FLUTTER.md).


Copilot membaca keluhanmu, lalu mengusulkan perubahan ke file konfigurasi project. Kamu meninjau setiap perubahan
sebagai diff, lalu menerima atau menolaknya. Eval membandingkan jawaban model sebelum dan sesudah perubahan.

## 1. Alur kerja

Di Flutter, buka **Edit AI → AI & DATA → Copilot** (atau **AI → Minta Copilot periksa berkas ini** di editor; berkas yang sedang dibuka ikut dikirim sebagai *fokus* dan bisa dilepas lewat chip Fokus).

1. Isi keluhan (dan contoh output bila ada), lalu tekan **Minta saran**.
2. Tiap usulan tampil sebagai kartu per berkas: alasan, status validasi, dan **diff berwarna** (hijau = tambah, merah = hapus, dengan nomor baris lama/baru dan ringkasan +N −M). Segmen **Sebelum** dan **Usulan** menampilkan teks utuh; **Tampilkan semua baris** membuka bagian yang dipangkas.
3. (Opsional) **Uji usulan**: menjalankan kasus di `eval/cases.json` pada project sekarang lalu pada salinan yang sudah ditambal di memori, dan menampilkan perbandingan per kasus (membaik / memburuk / tetap lulus / tetap gagal). Tidak ada yang disimpan.
4. Centang bahwa diff (dan hasil eval) sudah ditinjau, lalu **Terapkan**, atau **Tolak**. **Terapkan yang ditinjau (n)** menerapkan semua usulan yang sudah dicentang; **Tolak semua** membuang seluruh usulan tanpa menyentuh berkas. Bila eval menunjukkan kasus memburuk, aplikasi meminta konfirmasi tambahan sebelum menerapkan.
5. Patch yang diterima masuk **Riwayat patch**. **Batalkan terakhir** memulihkan isi lama; **Batalkan semua** membatalkan dari yang terbaru sampai riwayat habis atau ada yang tidak bisa dibatalkan. **Eval sesudah penerapan** membandingkan hasil sekarang dengan eval terakhir sebelum patch pertama diterima (hanya ada bila eval sudah dijalankan sebelum menerapkan).

Persetujuan pengguna tetap wajib. Perubahan yang diterima langsung disimpan ke project.

### Undo bertingkat
- Pembatalan selalu dari patch terbaru (LIFO), supaya urutan perubahan pada berkas yang sama tetap konsisten.
- Undo **ditolak** bila berkas sudah diubah lagi sejak patch diterima, agar suntingan Anda tidak tertimpa. Dalam kasus itu batalkan manual di editor, lalu pakai **Lepas dari riwayat** (berkas tidak diubah).
- Riwayat disimpan di memori selama aplikasi hidup. Menutup aplikasi sepenuhnya menghapusnya; setelah itu pembatalan hanya manual lewat editor.

## 2. Aturan keamanan
- **Copilot tidak pernah menulis sendiri.** Setiap perubahan butuh persetujuanmu.
- **Setiap usulan divalidasi** dengan skema yang sama seperti editor (`VirtualTree.write`). Usulan yang tidak valid ditandai error dan tidak bisa diterima.
- **File yang dilarang:** `engine/api.json`, `eval/cases.json` (agar Copilot tidak mengubah soal ujinya sendiri), `model/quantization.json`, `model/lora.json`, `model/ops.json`, dan `training/train.json`.
- **Konflik dicek.** Jika kamu mengedit file setelah saran dibuat, usulan untuk file itu ditolak dan kamu diminta meminta saran ulang.
- **Tombol terima dikunci** sampai usulan ditinjau (centang), dan Terapkan ditolak native-side bila isi berkas berubah.
- **Eval pratinjau tidak menyimpan.** "Uji usulan" hanya menambal salinan project di memori. Bila patch mengubah konfigurasi yang memengaruhi model (hardware, template, panjang konteks), model dimuat ulang untuk eval itu dan dimuat ulang lagi setelahnya, jadi lebih lambat.

## 3. Format balasan model (untuk referensi)
Copilot meminta model membalas satu objek JSON:
```json
{"reason":"jawaban terlalu panjang","changes":[
  {"path":"chat/params.json","merge":{"maxTokens":128,"temperature":0.4}},
  {"path":"chat/system_prompt.md","content":"Jawab singkat dalam bahasa Indonesia."}
]}
```
- File JSON memakai `merge` (JSON Merge Patch, RFC 7386): hanya field yang diubah. `null` menghapus field.
- File teks (`chat/system_prompt.md`, `model/Modelfile`, `model/chat_template.jinja`) memakai `content` penuh.
- Model kecil (<3B) sering salah format. Jika balasan tidak berisi JSON, Copilot menampilkan pesan error dan kamu bisa minta ulang.

## 4. Kasus eval (`eval/cases.json`)
Buka **eval/cases.json** di Explorer. Contoh:
```json
{
  "cases": [
    {"name":"sapa","prompt":"Halo, siapa namamu?","mustContain":["asisten"],"mustNotContain":["sebagai AI"]},
    {"name":"singkat","prompt":"Apa ibu kota Indonesia?","mustContain":["Jakarta"]}
  ],
  "maxTokens": 256
}
```
- `prompt`: pertanyaan yang dikirim ke model (wajib).
- `mustContain`: semua kata harus muncul di jawaban (tanpa membedakan huruf besar/kecil).
- `mustNotContain`: tidak boleh ada kata ini.
- Jawaban kosong selalu dianggap gagal.
- `maxTokens`: batas panjang jawaban saat eval.

Eval memakai temperature 0 dan seed tetap, sehingga hasil antar-putaran lebih stabil.

## 5. Batasan yang perlu diketahui
- **Eval hanya memeriksa kata.** Ini tidak mengukur kualitas jawaban secara menyeluruh. Gunakan kasus yang spesifik dan tambah kasus seiring waktu.
- **Jumlah kasus kecil** membuat perbedaan hasil mudah terjadi karena kebetulan. Anggap hasil sebagai petunjuk, bukan bukti.
- **Context window HP terbatas.** Copilot hanya mengirim isi empat file fokus (`chat/params.json`, `chat/system_prompt.md`, `knowledge/rag.json`, `hardware/engine.json`). Nama file lain ikut disebut, tetapi isinya tidak.
- **Ganti model memuat ulang engine.** Jika eval sesudah mengubah konfigurasi yang memengaruhi model (mis. hardware atau path model), model akan dimuat ulang dan eval lebih lama.
- **Belum dikompilasi/diuji di perangkat.** Logika murni (perbandingan eval, riwayat, penomoran diff) punya tes Dart dan Kotlin, tetapi tes itu belum dijalankan di lingkungan penyusunan ini.
- **Eval membandingkan berdasarkan urutan kasus.** Bila `eval/cases.json` diubah di antara dua putaran, hanya kasus bersama yang dibandingkan dan diberi tanda.
- **Riwayat undo tidak bertahan setelah aplikasi ditutup.**
