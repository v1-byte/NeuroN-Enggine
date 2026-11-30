# Benchmark

Lainnya → **Benchmark**. Semua pengukuran berjalan di perangkat pada model yang sedang aktif; tidak ada data yang dikirim keluar.

> **Status: BELUM dikompilasi atau dijalankan.** Kode ditulis tanpa Kotlin/NDK/Flutter di lingkungan penulis. Angka pertama dari perangkat nyata adalah verifikasi pertamanya.

## Yang diukur
| Metrik | Arti | Sumber |
|---|---|---|
| **Prefill** (pp) | Kecepatan membaca prompt, token/detik. Menentukan lama menunggu jawaban pertama pada prompt panjang atau RAG. | `nativeBench` |
| **Generate** (tg) | Kecepatan menulis jawaban, token/detik. Menentukan kenyamanan membaca. | `nativeBench` |
| **Median ± simpangan baku** | Beberapa putaran; satu putaran yang melambat karena panas tidak merusak hasil. | `benchmark_logic.dart` |
| **Perkiraan muat di RAM** | Bobot + KV cache + ±300 MB overhead, dibanding RAM bebas. Nyaman ≤70%, mepet ≤92%. | `FitEstimator` |
| **Kualitas mini** | 12 kasus uji berbasis kata kunci, skor per kategori. | `QualitySuite` |
| **Akselerasi** | Perbandingan CPU vs GPU/NPU yang terdeteksi (tok/detik generate). | `AccelAdvisor`, `accelRun` |

Selain halaman ini, setiap jawaban chat kini membawa `GenStats` lengkap: jumlah token prompt, token yang dipakai ulang dari prefix cache, lama prefill, dan waktu sampai token pertama (TTFT).

## Cara kerja uji kecepatan
`nativeBench(pp, tg)` meniru `llama-bench`: membersihkan KV cache, memproses `pp` token dummy (teks tetap yang diulang) dalam batch `n_batch`, lalu menghasilkan `tg` token dengan sampler greedy yang **tidak berhenti di EOS**. KV cache dibersihkan lagi sesudahnya supaya token uji tidak menjadi prefix cache chat. Jumlah token yang benar-benar diproses dilaporkan balik, jadi uji yang dibatalkan di tengah tidak menghasilkan angka palsu.

## Auto-tune thread
Mencoba kandidat thread (`ThreadSweep`: 2, setengah, tiga perempat, core-1, semua core) dengan uji pendek pp128/tg32 melalui `llama_set_n_threads` tanpa memuat ulang model. Pada CPU big.LITTLE, lebih banyak thread tidak selalu lebih cepat; core-1 sering menang karena satu core tersisa untuk UI dan OS. Hasil **tidak diterapkan otomatis**: pengguna menekan Terapkan, lalu `hardware.threads` proyek berubah dan model dimuat ulang pada chat berikutnya. Thread engine dikembalikan ke nilai semula setelah uji.

## Uji akselerasi (CPU vs GPU/NPU)
Tombol **Uji akselerasi** memuat ulang model sekali per kandidat (CPU, lalu tiap backend GPU/NPU yang dikenali build native: Vulkan, OpenCL, Hexagon bila ada), menjalankan pp128/tg32, lalu melepas model uji. Pengaturan proyek tidak berubah sampai pengguna menekan **Terapkan**.
- GPU baru disarankan bila tg-nya lebih cepat minimal 10% dari CPU (`pickBestAccel`); selisih kecil tidak sepadan dengan panas, baterai, dan risiko driver.
- Kandidat GPU yang gagal dimuat dan jatuh ke CPU dilaporkan sebagai gagal (bukan diukur sebagai GPU), memakai `gpuLayersApplied` dari engine.
- Tiap kandidat memuat ulang model, jadi uji ini lebih lama daripada auto-tune thread. Auto-tune thread tetap dijalankan terpisah; jalankan setelah akselerasi dipilih.
- Build tanpa `-PwithOpenCL`/`-PwithVulkan` hanya punya CPU, dan tombol menjelaskan cara membangun ulang. Panduan build: [NATIVE.md](NATIVE.md) bagian 5 dan 6.

## Benchmark A/B (2 sampai 5 model)
Edit AI → LATIH & TENSOR → Benchmark → **Buka A/B**. Model diuji satu per satu (bukan bersamaan) dengan pengaturan hardware proyek yang sama, tanpa LoRA/Modelfile proyek, dan dimuat dari kondisi dingin setiap kunjungan.

| Urutan | Jadwal (2 model / 3 model) | Kapan dipakai |
|---|---|---|
| **Seimbang** (bawaan) | ABBA / ABCCBA | Perbandingan yang adil di HP yang makin panas. Sekitar 2× lebih lama. |
| **Berurutan** | AB / ABC | Uji cepat. Model yang diuji lebih awal diuji pada HP yang lebih dingin. |

**Mengapa maju-mundur.** Kunjungan belakangan cenderung lebih lambat karena panas. Pada ABBA, A berada di posisi 1 dan 4, B di posisi 2 dan 3: rata-rata posisinya sama, sehingga penurunan yang kira-kira linear terhadap waktu mengenai keduanya sama besar. Hal yang sama berlaku untuk n model (posisi `i` dan `2n+1-i`).

**Yang dilakukan dengan data dua kunjungan.** Putaran kedua kunjungan digabung lalu dihitung median dan simpangan bakunya. Sebaran akibat panas ikut masuk ke simpangan baku, sehingga aturan seri (selisih ≤5% atau ≤ jumlah simpangan baku) menjadi lebih hati-hati: hasilnya lebih sering seri, bukan lebih sering menang palsu. Waktu muat = median kunjungan, RAM = maksimum, uji kualitas hanya sekali per model. Baris "Laju generate, kunjungan terakhir vs pertama" dan kalimat di bawah tabel menunjukkan seberapa jauh HP melambat.

**Pemenang per metrik.** Yang ditandai hijau adalah model terbaik **ditambah** model lain yang tidak bisa dibedakan darinya dalam derau. Bila semua model setara, tidak ada yang ditandai. Ringkasan tidak menobatkan satu pemenang keseluruhan.

**Batas.**
- Urutan seimbang **meredam** bias panas yang linear, tidak melenyapkannya. Throttling mendadak, HP yang sudah panas sejak awal, dan efek yang tidak aditif (model besar memanaskan HP lebih banyak daripada model kecil, sehingga posisi yang sama tidak berarti suhu yang sama) tetap bisa memengaruhi angka. Untuk selisih kecil, ulangi di HP yang dingin.
- Uji yang dibatalkan sebelum semua kunjungan selesai tidak dibandingkan dan tidak disimpan, karena urutannya tidak lagi seimbang.
- Waktu uji = jumlah kunjungan × (muat + pemanasan + putaran) + jeda pendinginan 15 dtk antar kunjungan bila diaktifkan. Lima model seimbang = 10 kunjungan.
- Hasil bisa disalin sebagai Markdown atau JSON (`neuron-bench-ab/2`, memuat jadwal, kunjungan per model, dan pemenang; tanpa chat atau teks jawaban).

## Batas yang perlu diketahui
- Hasil dipengaruhi suhu HP, mode hemat daya, aplikasi lain, dan RAM bebas. Bandingkan hanya hasil dengan kondisi serupa.
- Uji kualitas memakai kata kunci, jadi jawaban benar yang diparafrasekan bisa dihitung gagal, dan jawaban salah yang kebetulan memuat kata kunci bisa lulus. Pakai untuk membandingkan model/kuantisasi/LoRA yang **sama**, bukan untuk membandingkan model berbeda secara umum.
- Perkiraan RAM kasar. Header GGUF yang tidak terbaca membuat KV cache dihitung 0.
- Tidak ada papan peringkat komunitas atau unggah hasil. Ekspor Markdown/CSV hanya disalin ke clipboard.
- Belum ada pengukuran memori puncak, suhu, atau konsumsi baterai selama uji.
- Uji akselerasi hanya mengukur generate (tg32), bukan prefill, dan belum diuji di perangkat mana pun. NPU Hexagon belum dibuild.

## Perbandingan dengan PocketPal AI (menurut pengetahuan penulis; periksa versi terbaru mereka)
PocketPal AI kuat sebagai aplikasi chat model lokal yang rapi. Yang ditambahkan NeuroN Engine di luar chat dan benchmark: edit metadata GGUF, parameter per model, privasi per model, LoRA (pasang/lepas/A-B), RAG, pelatihan remote, kuantisasi/merge lewat server, dan auto-tune thread. Kekurangan NeuroN dibanding aplikasi yang sudah matang: belum diuji di perangkat, belum ada vision lokal, dan belum ada papan peringkat komunitas. Lihat [ENGINE_GAPS.md](ENGINE_GAPS.md).

## Verifikasi
```
./gradlew :engine:testDebugUnitTest :copilot:testDebugUnitTest
cd flutter_app && flutter analyze && flutter test test/benchmark_logic_test.dart
```
Di perangkat: buka Benchmark dengan model Q4_K_M kecil, jalankan preset Cepat lalu Standar; angka harus masuk akal dibanding `llama-bench` pada perangkat yang sama. Bila `nativeBench` tidak menemukan simbol JNI, bangun ulang native (`scripts/setup_native.sh`).
