# Changelog

Format mengikuti [Keep a Changelog](https://keepachangelog.com/). Versi di `flutter_app/pubspec.yaml` dan
`flutter_app/lib/app_info.dart` harus sama dengan entri teratas; CI memeriksanya.

## [Unreleased]

## [0.3.15] - 2026-12-01

### Ditambahkan
- **Animasi pembuka "Frostbyte Tech" + tombol Panduan penggunaan** (BELUM dikompilasi atau dijalankan, Flutter tidak tersedia saat penulisan):
  - **Animasi pembuka** (`splash.dart`, `SplashGate` dipasang sebagai `home` di `main.dart`): logo salju berputar dengan cahaya berdenyut, tulisan **Frostbyte Tech** muncul huruf demi huruf lalu disapu kilau, garis progres, dan tagline. Sekitar 2,6 detik; ketuk layar untuk melewati. Bila Android mengaktifkan "hapus animasi", tampil singkat tanpa gerak. `NeuraHome` baru dibangun sesudah animasi, jadi boot dan onboarding berjalan setelahnya.
  - **Panduan penggunaan fitur** (`panduan_page.dart`): halaman berisi topik per fitur (langkah, tips, kolom cari) dengan tombol yang langsung membuka fiturnya. Dibuka dari ikon tanda tanya di header Beranda dan Chat, **Bantuan → Panduan penggunaan** (Edit AI), dan palet perintah. Tutorial singkat mendapat halaman penutup yang menunjuk ke panduan ini.
  - Tes baru (BELUM dijalankan): `splash_test.dart`, `panduan_page_test.dart`.
- **Copilot dilengkapi: diff berwarna, eval sebelum/sesudah, tolak, dan undo bertingkat** (Edit AI → AI & DATA → Copilot; BELUM dikompilasi atau dijalankan, belum diuji dengan model nyata): layar Copilot ditulis ulang (`copilot_page.dart`) dan keluar dari `feature_workspace.dart`.
  - **Diff berwarna** (`copilot_diff_view.dart`, `numberDiff` di `copilot_logic.dart`): hijau tambah, merah hapus, nomor baris lama/baru, +N −M, baris sama dipangkas dengan penanda, segmen Diff/Sebelum/Usulan, tombol Tampilkan semua baris, baris panjang bisa digeser mendatar, dibatasi 300 baris tergambar.
  - **Uji usulan** (`copilotEval` di `ProjectBridge.kt`): menjalankan `eval/cases.json` pada project tersimpan (dasar "sebelum") lalu pada salinan yang ditambal di memori lewat `CopilotAgent.applyChange` ("sesudah"), tanpa menyimpan apa pun. Perbandingan per kasus (membaik/memburuk/tetap lulus/tetap gagal) dan ringkasan jujur: eval hanya memeriksa kata, dan peringatan "petunjuk, bukan bukti" muncul bila kasus < 5. Bila patch mengubah hardware/template/konteks, model dimuat ulang untuk eval itu.
  - **Terima/tolak**: Tolak per berkas, **Tolak semua**, **Terapkan yang ditinjau (n)**, dan konfirmasi tambahan bila eval menunjukkan kasus memburuk. Checkbox tinjau tetap wajib.
  - **Undo bertingkat** (`copilotUndo`, `CopilotAgent.undoChange`): Riwayat patch LIFO dengan diff tiap patch; **Batalkan terakhir**, **Batalkan semua**, **Lepas dari riwayat**. Undo ditolak bila berkas sudah diedit lagi sejak patch diterima. `copilotApply` kini mengembalikan `appliedText` (isi yang benar-benar tersimpan, dapat berbeda format dari usulan) supaya undo akurat. **Eval sesudah penerapan** membandingkan dengan eval terakhir sebelum patch pertama. Riwayat hanya hidup selama aplikasi berjalan.
  - **Fokus berkas editor**: **AI → Minta Copilot periksa berkas ini** sebelumnya hanya mengirim isi berkas sebagai contoh; kini path-nya juga dikirim sebagai `focus` (parameter yang sudah didukung `CopilotAgent` tetapi tidak pernah diisi dari Flutter), dengan chip Fokus yang bisa dilepas.
  - Tes baru (BELUM dijalankan): `copilot_logic_test.dart`, `copilot_page_test.dart`, `CopilotUndoTest.kt`. Dokumen diperbarui: COPILOT, STATUS, FEATURE_MATRIX, MIGRASI_FLUTTER, UI_REFRESH, VERIFICATION_CHECKLIST.
  - Belum ada: review diff inline di dalam tab editor kode (review dilakukan di layar Copilot) dan riwayat undo yang bertahan setelah aplikasi ditutup.
- **Editor disederhanakan: satu bar aksi + pohon file dari samping** (Workspace; BELUM dikompilasi atau dijalankan): header, menu bar, strip alur 4 langkah, toolbar, dan breadcrumb yang bertumpuk di atas editor diganti satu bar (☰ pohon file · nama file · **AI** · **Simpan** hanya saat ada perubahan · ⋮). Pohon file (`editor_sidebar.dart`) meluncur dari kiri di atas editor di layar sempit (bisa juga digeser dari tepi kiri), dan menempel di samping editor di layar ≥720 dp seperti VS Code. Semua aksi AI dijadikan satu tombol **AI**; semua menu lain (Berkas, Edit, Tampilan, Buka, Bantuan) di satu tombol ⋮ berupa lembar dari bawah. Tombol ganda dibuang (Undo/Redo, Cari, Masalah, Palet, Isi dari model, Rapikan, Simpan ×3, pemilih file ×3). Mode Kode/Inspektur kini lewat ⋮ → Tampilan. Tes baru: `editor_sidebar_test.dart`.
- **Unduhan model Hugging Face lebih cepat** (BELUM dikompilasi atau dijalankan): berkas ≥16 MB kini diunduh lewat hingga **16 koneksi paralel** (`ParallelFetch.kt`, `HfClient.downloadFast`), masing-masing mengambil satu rentang byte (Range). Klien unduhan khusus memakai HTTP/1.1 agar tiap segmen punya koneksi TCP sendiri (di HTTP/2 semuanya dimultipleks ke satu koneksi dan tidak menambah laju). Buffer baca 64 KB → 256 KB, dan pemeriksaan SHA-256 memakai buffer 1 MB. Berkas kecil, server tanpa Range, dan sisa `.part` skema lama tetap memakai satu aliran.
  - Resume tetap aman: data ke `<berkas>.part.segs` (ukuran penuh, sparse) dengan kemajuan per segmen di `.segs.meta` (ditulis setelah flush ke disk; revision/ukuran/jumlah segmen harus cocok, kalau tidak mulai dari nol). `.part` baru muncul lewat rename atomik setelah semua segmen lengkap, jadi `fetchVerified` tidak pernah melihat berkas berlubang. Tiap segmen mencoba ulang hingga 4 kali (lanjut dari byte terakhir); pembatalan memutus koneksi yang sedang menunggu.
  - Batas nyata: laju akhir ditentukan bandwidth jaringan dan CDN Hugging Face. Paralelisme membantu bila satu koneksi lebih lambat dari jalur Anda; bila jalur sudah penuh, hasilnya hampir sama. Tidak ada jaminan 20 kali.
  - Tes baru (BELUM dijalankan): `ParallelFetchTest`.
- **Edit AI membaca model lokal lebih dalam** (BELUM dikompilasi atau dijalankan; tampilan UI tidak diubah): `localModelProfile` (`ProjectBridge.kt`) kini membaca juga RoPE, dimensi key/value, RMS eps, jendela geser, MoE, info umum (penulis, lisensi, model dasar), tokenizer (id dan teks BOS/EOS/PAD/UNK, `add_bos/add_eos`), ringkasan tensor (parameter, ukuran per tipe) dan masalah integritas. **AI → Isi dari model lokal** kini juga bisa mengisi `model/generation_config.json` dan `tokenizer/tokenizer.json`, dan `model/config.json` memuat field tambahan. Item menu baru **AI → Baca model lokal (rinci)** (dan di palet perintah) membuka dialog rincian. File: `model_profile_fill.dart` (`describeProfile`), `main.dart`. Tes baru: grup "pembacaan mendalam" di `model_profile_fill_test.dart`.
  - **Copilot ikut membaca lebih dalam**: prompt kini memuat "fakta model lokal aktif" dari header GGUF (`modelFacts`). Batas atas contoh output dan berkas yang dibuka dinaikkan jadi **20.000 karakter** (`CopilotAgent.MAX_CONTEXT_CHARS`; sebelumnya 600 dan 900); sisi Flutter mengirim hingga 20.000 karakter berkas aktif. Pesan harus muat di konteks yang dimuat, jadi jatah dikecilkan otomatis (x0,8) bila `contextLength` kurang; bawaan 4096 token hanya muat sekitar 6 sampai 7 ribu karakter, naikkan ke 8192 atau lebih di `chat/params.json` untuk jatah penuh (RAM bertambah). Potongan diberi penanda `[dipotong, N karakter]`.
- **Sampler lanjutan + mode JSON/GBNF** (BELUM dikompilasi atau dijalankan): `ChatParams` kini punya `typicalP`, `mirostat` (0/1/2) + `mirostatTau`/`mirostatEta`, `penaltyLastN` (jendela penalti, sebelumnya hardcode 64; 0 = mati, -1 = seluruh konteks), `jsonMode` (grammar JSON bawaan) dan `grammar` (GBNF khusus, menang atas `jsonMode`). Semuanya opsional dengan bawaan yang sama dengan perilaku lama.
  - Native (`neuron_llama.cpp`): grammar dipasang paling awal di rantai sampler; mirostat menggantikan top-k/top-p/min-p; ekor prompt untuk penalti kini hanya diberikan ke sampler penalti (sebelumnya ke seluruh rantai, yang akan merusak state grammar). Tanda tangan `llama_sampler_init_penalties`/`_mirostat` berbeda antar versi llama.cpp: dibungkus `neuron_sampler_penalties`/`neuron_sampler_mirostat` di `llama_compat.h`, dideteksi otomatis di `CMakeLists.txt` (`NEURON_SAMPLER_NVOCAB`, `NEURON_MIROSTAT_NVOCAB`). Panggilan penalti lama (dengan `n_vocab`) tidak akan terkompilasi pada llama.cpp terbaru; ini memperbaikinya.
  - Kotlin: `Gbnf.kt` (modul `model`): grammar JSON, `validate` (pemeriksaan ringan sebelum ke native), `fromSchema`/`schemaGrammar` (JSON Schema → GBNF), `resolve`. Jenis error baru `ENGINE_GRAMMAR` (Kotlin dan `errors.dart`). `ChatParams.validate()`, `ModelParamOverride` (termasuk `jsonMode`), dan Modelfile (`mirostat`, `mirostat_tau`, `mirostat_eta`, `typical_p`, `repeat_last_n`) ikut diperluas.
  - Flutter: lima kolom baru di Parameter per model (`typicalP`, `mirostat`, `mirostatTau`, `mirostatEta`, `penaltyLastN`); `jsonMode` dan `grammar` diatur lewat `chat/params.json` (autocomplete ikut diperbarui). Tes baru: `GbnfTest`, tambahan di `ModelDefaultsTest`, `ModelParamOverrideTest`, `EngineErrorsTest`, `model_params_logic_test`, `errors_test`.
- **Tool calling format OpenAI** (BELUM dikompilasi atau dijalankan): `OpenAiTools.kt` + `OpenAiToolCalling`. Menerima `tools`, `tool_choice` (`auto`/`none`/`required`/tool tertentu), riwayat dengan `assistant.tool_calls` dan pesan role `tool`; mengembalikan `chat.completion` dengan `tool_calls` (argumen berupa string JSON) dan `finish_reason: "tool_calls"`. Untuk `required`/tool tertentu keluaran DIPAKSA oleh grammar GBNF yang dibangun dari JSON Schema tiap tool (nama tool dan argumen dijamin sah). Mode `auto` tidak dipaksa; keluaran yang salah format/tool tak dikenal dikembalikan sebagai teks biasa. Tool tidak dieksekusi di lapisan ini (semantik OpenAI); `ToolEngine` lama tetap untuk eksekusi otomatis di aplikasi. `ChatMessage` mendapat `toolCalls` dan `toolCallId` (opsional). `EngineFactory.wrap(autoTools = false)`.
  - Flutter: MethodChannel `neuron/tools` (`complete`), lihat dokumentasi `NeuronBridge`. Belum ada layar Flutter yang memakainya. Tes baru: `OpenAiToolsTest`. Panduan: [docs/SAMPLER_TOOLS.md](docs/SAMPLER_TOOLS.md).
- **Edit AI lebih profesional dan alurnya jelas** (Workspace; BELUM dikompilasi atau dijalankan): strip alur 4 langkah *Pilih → Edit → Periksa → Simpan* dengan petunjuk dan satu tombol aksi sesuai langkah aktif; header berisi nama file, label EDIT AI dan status Tersimpan/Belum disimpan; breadcrumb path di bawah tab; ikon per jenis file di tab; tombol Masalah dengan lencana jumlah; daftar file dikelompokkan per folder dengan penanda belum disimpan; halaman awal dengan Buka cepat; status bar ala VS Code (galat/peringatan, Ln/Kol, jumlah baris, bahasa, UTF-8, status simpan).
  - File: `editor_flow.dart` (baru: `editorFlowStep`, `EditorFlowBar`, `breadcrumbParts`, `fileIconFor`, `languageLabel`), `main.dart`. Tes baru: `editor_flow_test.dart`.
- **Benchmark A/B** (Benchmark → Bandingkan dua model; BELUM dikompilasi atau dijalankan): pilih dua model GGUF terpasang, jalankan berurutan dengan pengaturan hardware yang sama. Mengukur generate/prefill tok/s (median, simpangan baku), **waktu muat dari kondisi dingin**, **RAM** (puncak bila `VmHWM` bisa direset lewat `/proc/self/clear_refs`, selain itu RSS dan diberi label "perkiraan"), ukuran berkas, dan opsional uji kualitas 12 kasus. Jeda pendinginan 15 dtk antar model, tombol Tukar A↔B untuk menguji bias urutan, salin Markdown. Pemenang per metrik dihitung di atas derau (seri bila selisih ≤5% atau ≤ jumlah simpangan baku; kualitas seri bila selisih ≤1 kasus). Ringkasan sengaja tidak menobatkan satu pemenang keseluruhan. Kedua model memakai template bawaan GGUF tanpa LoRA/Modelfile proyek; proyek tersimpan tidak diubah (`abTrial`), dan model dilepas di akhir (`accelRestore`).
  - File: `benchmark_ab_page.dart`, `benchmark_logic.dart` (`AbSide`, `compareAb`, `abSummary`, `abToMarkdown`), `BenchBridge.kt` (`abPrepare`, `abRun`, `abQuality`). Tes baru: grup A/B di `benchmark_logic_test`.
  - **Riwayat A/B** (20 terakhir, SharedPreferences `bench_ab_history_v1`; ketuk entri untuk menampilkannya lagi, tombol Hapus dengan konfirmasi) dan **Salin JSON** (`abToShareJson`, skema `neuron-bench-ab/1`: angka uji, spesifikasi perangkat, dan pemenang per metrik; tanpa chat dan tanpa teks jawaban model; tidak ada unggahan otomatis). Tes baru: grup "Riwayat dan ekspor A/B".
  - **A/B 2 sampai 5 model dan urutan seimbang** (BELUM dikompilasi atau dijalankan): tombol Tambah model (maks 5) dan pilihan urutan uji. **Seimbang** (bawaan) mengunjungi tiap model dua kali, maju lalu mundur (ABBA untuk dua model, ABCCBA untuk tiga), memuat ulang dari kondisi dingin tiap kunjungan, lalu menggabungkan putaran kedua kunjungan. Posisi rata-rata tiap model sama, jadi penurunan laju akibat panas yang kira-kira linear terbagi rata dan saling meniadakan dalam perbandingan; throttling yang tidak linear hanya teredam. Sebaran antar kunjungan masuk ke simpangan baku, jadi aturan seri menjadi lebih hati-hati (bukan kemenangan palsu). Hasil menampilkan laju kunjungan terakhir vs pertama per model dan kalimat tentang pengaruh panas. **Berurutan** (A B C) tetap ada. Uji kualitas dijalankan sekali per model. Uji yang dibatalkan sebelum semua kunjungan selesai tidak dibandingkan dan tidak disimpan (urutan tidak lagi seimbang). Tombol Tukar A↔B diganti **Balik urutan**.
  - Logika murni di `benchmark_logic.dart`: `AbOrder`, `abSchedule`, `AbVisit`, `mergeAbVisits`, `abDriftPercent`/`abDriftSummary`, `compareAbMulti` (pemimpin = terbaik + yang tak terbedakan darinya dalam derau; untuk dua model hasilnya sama dengan `compareAb`), `abMultiSummary`, `abMultiToMarkdown`, `abMultiToShareJson` (skema `neuron-bench-ab/2`). `AbRun` kini memegang `sides` + `order`; riwayat lama (kunci `a`/`b`) tetap terbaca. Tidak ada perubahan di native. Tes baru: grup "A/B banyak model dan urutan seimbang".
  - Belum ada: pemilihan jumlah kunjungan sendiri (mis. ABBA diulang), uji signifikansi statistik formal, dan suhu/throttling yang diukur langsung (hanya disimpulkan dari selisih laju).
- **Persona** (mirip Pals di PocketPal; BELUM dikompilasi atau dijalankan): tombol emoji di header Chat membuka daftar persona. Lima bawaan (Asisten umum, Tutor sabar, Teman ngoding, Penerjemah ID↔EN, Editor tulisan) dan persona buatan sendiri (nama, emoji, instruksi, suhu opsional; maks 30). Bisa edit, duplikat, hapus, **salin/impor JSON** (skema `neuron-persona/1`). Disimpan di SharedPreferences (`personas_v1`, `persona_active_v1`), dikirim per permintaan lewat `Bridge.chat(persona:)`; di native `ChatResponsePrompt.withPersona` menggantikan system prompt proyek dan menimpa suhu bila diatur, lalu aturan akurasi dan guardrail tetap dipasang. Tanpa persona (atau Asisten umum) perilaku sama seperti sebelumnya. File: `persona_logic.dart`, `persona_picker.dart`, `ChatPersona` di `ChatResponsePrompt.kt`. Tes baru: `persona_logic_test`, tambahan di `ChatResponsePromptTest`. Belum ada: PalsHub/marketplace, persona per model, persona tersimpan per percakapan.
- **Benchmark: RAM puncak + ekspor JSON** (BELUM dikompilasi atau dijalankan): `BenchBridge.run` kini mengirim RSS proses dan puncaknya (`VmHWM` dari `/proc/self/status`); `BenchRecord.peakRamBytes` (riwayat lama tetap terbaca), baris di Markdown, kolom `ram_puncak_mb` di CSV, dan tombol **Salin JSON** (`toShareJson`, skema `neuron-bench/1`, tanpa data chat, tidak ada unggahan otomatis). Tes baru di `benchmark_logic_test`. Catatan: VmHWM adalah puncak sejak proses mulai, termasuk saat model dimuat.
- **Akselerasi GPU** (BELUM dikompilasi atau dijalankan):
  - Backend **OpenCL untuk GPU Adreno** sebagai opsi build (`-PwithOpenCL`, `scripts/setup_native.sh --opencl`, `NEURON_OPENCL` di CMake). `libOpenCL.so` hanya untuk link dan tidak dipaket; manifest mendeklarasikan `uses-native-library libOpenCL.so` (`required=false`) untuk Android 12+.
  - `hardware.gpuBackend` (`auto` | `cpu` | `vulkan` | `opencl` | `hexagon`) memilih backend offload. `nativeSetBackend` dan `nativeBackendInfo` (daftar perangkat ggml) di JNI.
  - **Fallback otomatis ke CPU** bila memuat model dengan GPU gagal; peringatan dikirim ke UI lewat `EngineWarnings`. `LlamaCppEngine.gpuLayersApplied` melaporkan layer yang benar-benar di-offload.
  - Benchmark → **Uji akselerasi**: bandingkan CPU vs GPU yang terdeteksi (pp128/tg32), GPU disarankan hanya bila ≥10% lebih cepat, dengan tombol Terapkan. Logika di `AccelAdvisor.kt` dan `benchmark_logic.dart` (`pickBestAccel`, `AccelResult`).
- Tes baru (BELUM dijalankan): `AccelAdvisorTest`, tambahan di `benchmark_logic_test`.
- NPU Hexagon **belum** ada: hanya disiapkan di `gpuBackend` dan daftar kandidat; butuh Hexagon SDK dan build terpisah.

### Diubah
- **Edit AI jadi satu workspace gaya VS Code** (BELUM dikompilasi atau dijalankan; `flutter analyze` dan tes belum dijalankan): semua alat AI (Latih, Adapter LoRA, Bobot & tensor, Tokenizer, Parameter model, Metadata GGUF, Privasi, Edit model, Model Saya, Model Hub, Hugging Face, Model lokal, Impor model, Benchmark, Copilot, RAG, Hardware) kini node di pohon file yang sama dengan file project (`tool_registry.dart`, `editor_sidebar.dart`) dan terbuka sebagai TAB di editor yang sama, bukan halaman atau tombol terpisah. Navigasi bawah hanya Beranda, Chat, **Edit AI**; Library, Import, Activity, Pengaturan engine, Fitur & guardrail, dan Tema juga jadi tab di pohon (kelompok PENGATURAN, `settings_tabs.dart`), dan header aplikasi disembunyikan di Edit AI. Tombol AI di bar aksi dan tombol Model Saya di activity bar dilebur ke satu menu ⋮ dan pohon file. Halaman Lainnya tidak lagi di navigasi (Tutorial dan Tentang ada di menu Bantuan). Benchmark A/B juga tab (bukan layar terpisah).
- `backendLabel` mengenali OpenCL selain Vulkan; `nativeSystemInfo` menambahkan `OPENCL=on/off`.
- `HardwareConfig` mendapat field `gpuBackend` (bawaan `auto`, kompatibel dengan proyek lama).

## [0.3.14] - 2026-11-29

### Ditambahkan
- **Benchmark** (Edit AI → LATIH & TENSOR → Benchmark, `benchmark_page.dart`, `benchmark_logic.dart`, `BenchBridge.kt`):
  - Uji kecepatan ala llama-bench di native (`nativeBench`): **prefill** (pp) dan **generate** (tg) dalam token/detik, median beberapa putaran + simpangan baku, pemanasan, tombol Berhenti. Tiga preset: Cepat, Standar (pp512/tg128 ×3), Berat.
  - **Auto-tune thread**: mencoba beberapa jumlah thread tanpa memuat ulang model (`nativeSetThreads`), memilih yang tercepat (bila selisih ≤3%, yang lebih sedikit), dan menerapkannya hanya atas persetujuan pengguna.
  - **Uji kualitas mini** (`QualitySuite`, 12 kasus: matematika, pengetahuan, instruksi, bahasa, terjemahan, penalaran, kode, konteks) dengan skor per kategori. Berguna untuk membandingkan kuantisasi/LoRA pada model yang sama; bukan pengganti benchmark akademik.
  - **Perkiraan muat di RAM** (`FitEstimator`): bobot + KV cache (dari header GGUF) + overhead dibanding RAM bebas.
  - Riwayat 50 hasil terakhir di perangkat, perbandingan dengan hasil sebelumnya, salin Markdown/CSV.
- Statistik generate engine kini mengisi `promptTokens`, `reusedTokens`, `prefillMillis`, dan `firstTokenMillis` (TTFT) dari native (`nativeLastMetrics`); menutup celah #4 di `docs/ENGINE_GAPS.md`.
- Tes baru (BELUM dijalankan): `BenchSupportTest`, `QualitySuiteTest`, `benchmark_logic_test`.

### Diubah
- **Embedding lokal (RAG)** memakai ulang satu context per model (`Handle.ectx`) alih-alih membuat dan membuang context di setiap panggilan; dibuat ulang hanya bila teks lebih panjang dari kapasitas (minimal 512 token). Batch beberapa teks per panggilan belum ada. BELUM dikompilasi; periksa hasil embedding identik dengan versi lama.
- Menu **Lainnya**: tambah tile Benchmark dan Edit model (delapan akses cepat).

## [0.3.13] - 2026-11-28

### Ditambahkan
- **Gaya jawaban** di Chat (`accuracy_preset.dart`): *Akurat* (temperature 0,3, top-p 0,9, top-k 30, repeat penalty 1,05, maks 1024 token), *Bawaan*, atau *Kreatif*. Disimpan sebagai penimpas parameter per model.
- Instruksi akurasi di system prompt untuk kedua mode balasan (`ChatResponsePrompt.ACCURACY`): akui bila tidak tahu, jangan mengarang, balas dalam bahasa pengguna, periksa ulang hitungan/kode.
- Tes baru (BELUM dijalankan): `accuracy_preset_test`, tambahan di `ChatResponsePromptTest`.

## [0.3.12] - 2026-11-28

### Ditambahkan
- **Model Saya** (`model_library_page.dart`): semua model GGUF terpasang dalam satu layar, dengan tombol **Gunakan di Chat** (aktifkan lalu langsung buka Chat), ukuran, kuantisasi, dan status aktif. Bisa dibuka dari selector di Chat (**Kelola model & privasi**) atau menu Lainnya.
- **Privasi per model** dengan tiga mode (`model_privacy_logic.dart`): *Ketat*, *Kustom* (editor daftar/JSON penuh), dan *Terbuka penuh* (kosongkan semua kata terlarang dan regex, `responseMode: open`). Mode disimpan per model (SharedPreferences); saat model dipilih untuk Chat, guardrail mengikuti privasi model itu. Model tanpa mode tersimpan tidak berubah.

### Diubah
- Menu **Lainnya** dirombak: kartu model aktif, enam akses cepat (Model Saya, Privasi, Model Hub, Latih, Tema, Pengaturan), dan bagian Lanjutan yang bisa dilipat.
- Tes baru (BELUM dijalankan): `model_privacy_logic_test`, `model_library_page_test`.

## [0.3.11] - 2026-11-28

### Ditambahkan
- Selector model langsung di halaman Chat untuk melihat semua model GGUF terpasang, model aktif, ukuran, dan status pemakaian.
- Model yang dipilih dimuat sebelum pesan Chat berikutnya dikirim; pergantian model dikunci saat jawaban sedang streaming.

### Diperbaiki
- Streaming jawaban Chat sekarang membatalkan subscription lama dengan aman dan membatasi rebuild UI agar token cepat terasa lebih lancar.
- Ditambahkan widget test untuk dua model, penandaan model aktif, pemilihan model, dan penguncian selector saat streaming.

## [0.3.10] - 2026-11-27

### Ditambahkan
- Editor JSON tervalidasi untuk `features/features.json` di pengaturan Fitur; `responseMode` (`private`/`open`) tersimpan pada proyek dan diterapkan ke system prompt setiap chat lokal. Guardrail tetap aktif di kedua mode.
- Peringatan editor membedakan field yang aktif di runtime Flutter dari field vision/audio yang saat ini hanya tersimpan.
- Edit model, tab **Tokenizer** (`tokenizer_tab.dart`, `tokenizer_logic.dart`): ringkasan key `tokenizer.*`, pemeriksaan kewajaran (ID di luar vocab, EOS hilang, BPE tanpa merges), teks token khusus, dan penjelajah daftar token per halaman (hanya baca). Pencarian hanya mencakup halaman yang sedang dibuka.
- Editor kode: **lipat blok** JSON (selama ada blok terlipat tampilan hanya-baca; teks tidak pernah diubah) dan **autocomplete** (kunci `ChatParams`, kata kunci Modelfile/Jinja, kata dari isi berkas). Logika di `editor_assist.dart`.
- **Tab berkas bertahan** setelah aplikasi ditutup (`tab_session.dart`, SharedPreferences). `engine/api.json` tidak pernah dipulihkan otomatis.
- Edit model, tab **Parameter model**: parameter generate per model (temperature, top-p, top-k, min-p, repeat penalty, max tokens, seed, panjang konteks) plus **uji cepat** pada model aktif. Kotlin: `ModelParamOverride`, `ModelDefaults.perModel`/`base`, `ModelParamsBridge`; disimpan di SharedPreferences dengan kunci nama berkas GGUF (ganti nama model memutus penimpasnya).
- Tes baru (BELUM dijalankan): `tokenizer_logic_test`, `editor_assist_test`, `tab_session_test`, `model_params_logic_test`, tambahan di `model_editor_page_test`, dan `ModelParamOverrideTest` (JUnit).

- `LICENSE` (Apache License 2.0, teks resmi tanpa perubahan) dan `NOTICE` (hak cipta Frostbyte Technologies, 2026).
- `docs/PRIVACY.md`: alur, skema yang didokumentasikan, status skema (belum dikunci), dan cara mengunci dengan fixture asli.
- Tes: `PrivacyPolicyTest` (+7 kasus: skema terdokumentasi, kunci dokumentasi, nilai non-string, skema tak dikenal, array akar, entri terlalu panjang, input kosong/besar) dan `flutter_app/test/privacy_dialog_test.dart`. Belum dijalankan.

### Diubah
- `scripts/setup_native.sh` ditulis ulang: idempoten, memakai `.gitmodules`, menambah submodule bila belum terdaftar, meng-clone langsung bila bukan repo git (zip tanpa `.git`), opsi `--tag` dan `--vulkan`.
- `engine/build.gradle.kts`: build `-PwithNative` gagal lebih awal dengan pesan jelas bila source llama.cpp belum ada.
- `PrivacyPolicy`: kunci dokumentasi (`description`, `comment`, `example`, `note`, `metadata`, `schema`, `changelog`) tidak lagi dibaca sebagai aturan.
- Dokumentasi disinkronkan: README (versi 0.3.9, tabel status fitur, bagian lisensi/batasan), `FEATURE_MATRIX.md`, `STATUS.md`, `NATIVE.md`, `flutter_app/README.md`; `ENGINE_GAPS.md` ditulis ulang karena merujuk modul yang sudah dihapus.

### Diperbaiki
- Rujukan ke berkas yang tidak ada (`docs/SERVER.md`, `app/proguard-rules.pro`) dihapus atau diberi catatan.

## [0.3.9] - 2026-11-26

### Ditambahkan
- **Baca model total** di Editor GGUF: selain metadata, kini terbaca seluruh tabel tensor (nama, bentuk, tipe kuantisasi, ukuran), jumlah parameter, ukuran per tipe kuantisasi, nama kuantisasi dari `general.file_type` (mis. Q4_K_M), dan isi array metadata (daftar token dsb.) per halaman. Pemeriksaan integritas memastikan semua data tensor ada di berkas, sejajar, tidak tumpang tindih, dan jumlah blok cocok dengan header; model terpotong (unduhan belum lengkap, mis. Froged N1 yang dijeda) dilaporkan jelas dan tidak bisa disalin saat simpan. Logika di `engine/GgufMeta.kt` (`GgufReader.readTensors/analyze/readArray`, `GgmlTypes`), bridge `ggufInspect`/`ggufTensors`/`ggufArray`.
- Editor GGUF (Lainnya → Tools): baca dan ubah metadata model lokal langsung di HP tanpa server (nama, `tokenizer.chat_template`, ID token khusus, tambah/hapus key). Hasil disimpan sebagai salinan baru `<nama>-edited-<waktu>.gguf`; bobot disalin utuh dan diverifikasi, model asli tidak diubah. Key yang menentukan arsitektur/bentuk tensor dan array (daftar token) dikunci. Logika di `engine/GgufMeta.kt` (+ `GgufMetaTest`).
- Editor project memberi catatan pada berkas yang tidak mengubah model yang berjalan (`model/config.json`, `tokenizer/vocab.json`, `tokenizer/tokenizer.json`, `model/ops.json`).
- Pencarian Hugging Face kini menampilkan model GGUF lokal yang cocok berdasarkan nama file atau repo sumber; layar Model lokal tetap menyediakan rename, verifikasi, dan hapus dengan konfirmasi.
- Model unduhan dari Model Hub menyimpan repo sumber, revision commit Hugging Face, dan SHA-256 dalam sidecar privat per file.
- Model terhubung kini memeriksa revision HEAD Hugging Face dan menampilkan peringatan bila ada pembaruan. File terpasang tidak ditimpa otomatis; pengguna dapat meninjau repo dan memilih unduhan secara sadar.
- Penghapusan model ikut menghapus metadata sumber dan rename menjaga metadata tetap terpasang.
- Halaman Model lokal menyediakan kuantisasi GGUF melalui server ModelOps HTTPS: pengguna memilih model/format, menyetujui upload, lalu hasil diunduh sebagai file baru dan divalidasi header GGUF-nya.
- Layar **Ubah bobot** (Lainnya → Tools, `weight_ops_page.dart`) menggantikan kartu kuantisasi lama dan memuat tiga operasi server, semuanya menghasilkan model GGUF baru di HP tanpa mengubah model sumber:
  - **Kuantisasi**: tipe sumber dibaca dari `general.file_type`. Sumber yang sudah terkuantisasi baru bisa diproses setelah pengguna menyalakan "Izinkan kuantisasi ulang" (server memakai `llama-quantize --allow-requantize`; kualitas turun).
  - **Tanam adapter LoRA**: model dasar GGUF + adapter GGUF dari layar LoRA menjadi satu model (op server baru `MERGE_LORA_GGUF`, `llama-export-lora`, skala 0-2).
  - **Gabung model**: rata-rata berbobot 2-6 model bobot penuh (id repo HF atau folder di server) -> GGUF F16 -> kuantisasi opsional -> unduh (`runModelPipeline`). Folder HF dan GGUF F16 antara dihapus dari server setelahnya; bila unduhan gagal, hasil akhir tetap di server dan namanya disebut di pesan error.

- Layar **LoRA** (Lainnya → Tools): impor adapter `.gguf`, periksa kecocokan dengan model aktif (arsitektur dari header; nama model dasar sebagai peringatan), pasang/lepas, atur skala 0–2, dan **uji A/B** (prompt yang sama tanpa vs dengan adapter, greedy, tampil berdampingan beserta token/detik). Pergantian adapter berlaku langsung pada model yang sudah dimuat tanpa memuat ulang model (`EngineHub.applyLora`, `LoraCapable.setLora`). Logika pemeriksaan di `engine/LoraAdapter.kt` (+ `LoraAdapterTest`), sisi Android di `LoraBridge.kt`.

### Diperbaiki
- **Unduhan model aman dari berkas setengah jadi**: data ditulis ke `<file>.part` dan baru diberi nama akhir setelah SHA-256 dari Hub cocok (`hf/HfFiles.kt`, + `HfFilesTest`). Unduhan yang dijeda atau gagal tidak lagi muncul sebagai model terpasang. Sisa `.part` dari revision lain yang gagal checksum dibuang dan diulang sekali dari awal. File lama yang terpotong di nama akhir (skema sebelumnya) diganti dengan unduhan baru.
- **Revision terkunci**: `hfStartDownload`/`hfStartModelDownload` menerima `revision`; file dan checksum diambil dari commit yang sama (bukan lagi `resolve/main`), sehingga revision yang dicatat di sidecar sama dengan file yang benar-benar terunduh. Tanpa revision, dipakai HEAD saat unduhan dimulai. Jeda/lanjut mempertahankan revision.
- Editor GGUF lambat dibuka: daftar model sebelumnya menghitung SHA-256 seluruh model (±490 MB untuk Froged N1) setiap kali dibuka, diimpor, atau disimpan. Hash kini di-cache per (path, ukuran, waktu ubah) dan Editor GGUF tidak memintanya (`localModels(hash: false)`).
- Editor GGUF: model awal (`initialPath`) yang sudah tidak ada kini diberi pesan, bukan diam; membuka model lain saat yang sebelumnya masih dibaca tidak lagi menimpa tampilan dengan hasil yang basi.
- Operasi model: pesan gagal kini memuat kode keluar dan enam baris log terakhir server (sebelumnya hanya "[error]"). Server dan klien menunggu bila job sebelumnya belum benar-benar keluar (503) alih-alih gagal. `QUANTIZE`/`MERGE_LORA_GGUF` menolak sumber yang bukan `.gguf` di server dan output yang sama dengan sumber; tipe kuantisasi, `outtype`, skala LoRA, dan bobot merge divalidasi (400) sebelum proses dijalankan.
- Merge model/LoRA berformat folder HF tidak lagi gagal di langkah unduh ("Output harus berakhiran .gguf" setelah operasi selesai); hanya hasil GGUF yang diunduh.
- Kuantisasi model yang sudah terkuantisasi (mis. Q4_K_M ke Q5_K_M) sebelumnya selalu ditolak `llama-quantize` tanpa penjelasan; kini ada saklar eksplisit.
- Adapter LoRA hasil unduhan trainer tersimpan di folder model dasar sehingga muncul di daftar model dan bisa diaktifkan sebagai model dasar. Kini disimpan di `models/loras/`; adapter lama yang nyasar dipindahkan otomatis, dan adapter tidak bisa lagi dipilih/diimpor sebagai model dasar (diperiksa juga di preflight engine).
- Adapter hasil unduhan tidak lagi dipasang membabi buta: dipasang hanya bila cocok dengan model aktif, bila tidak berkas tetap tersimpan dan alasannya ditampilkan.
- Adapter yang gagal dimuat (mis. model dasar diganti) tidak lagi mematikan seluruh chat: model jalan tanpa adapter dan pengguna diberi peringatan.
- Native: API LoRA lama bersifat aditif, sehingga memasang adapter kedua menumpuk di atas yang pertama. Kini adapter aktif selalu digantikan, adapter di-cache per path (tidak membaca ulang berkas), dan kegagalan memuat tidak mengubah adapter aktif. Jumlah adapter berbeda per sesi model dibatasi 4 karena RAM-nya baru bebas bersama model.
- `EngineFactory.key` tidak lagi memuat path/skala adapter: mengganti adapter tidak memicu muat ulang model.
- `model/lora.json` menolak skala di luar 0–4.

### Batasan
- Satu adapter aktif pada satu waktu (belum ada penumpukan beberapa adapter).
- Kode LoRA baru belum dikompilasi/dijalankan di perangkat: JNI memakai `llama_clear_adapter_lora` (API lama) / `llama_set_adapters_lora(ctx, nullptr, 0, nullptr)` (API baru); bila build gagal, perbaiki di `llama_compat.h`.
- Model lokal yang diimpor dari berkas tanpa informasi asal tidak dapat diperiksa untuk pembaruan HF sampai repo sumbernya ditautkan.
- Kuantisasi dan operasi perubahan bobot memerlukan server ModelOps HTTPS yang sudah disiapkan pada halaman Latih; operasi berjalan remote, bukan di ponsel. Tidak ada editor byte-level atau training bobot penuh di perangkat.

## [0.3.8] - 2026-11-25

### Ditambahkan
- Release APK memakai jalur OTA GitHub Releases: aplikasi memeriksa versi terbaru saat dibuka, mengunduh APK baru, dan meneruskannya ke installer Android tanpa menghapus aplikasi atau data pengguna.
- Model **Froged N1** tetap dikirim di luar APK melalui Hugging Face Model Hub; perubahan ukuran/revisi model tidak lagi mengubah ukuran APK.
- Metadata model dilacak melalui revision, ukuran, dan SHA-256 sehingga model baru dapat diverifikasi sebelum dipakai.

## [0.3.7] - 2026-11-25

### Ditambahkan
- Menambahkan model **Froged N1 (Qwen2.5 0.5B)** ke katalog Model Hub.
- Menambahkan tautan repository Hugging Face dan unduhan langsung file GGUF Q4_K_M.

## [0.3.6] - 2026-11-25

### Diperbaiki
- Mengembalikan izin executable pada Gradle wrapper root dan Android agar perintah build/test CI tidak gagal dengan `Permission denied`.
- Mengembalikan gitlink submodule `llama.cpp` yang hilang, sehingga checkout CI memperoleh source native yang dibutuhkan CMake dan APK.
- Unduhan model Hugging Face kini memakai aliran HTTP Range berurutan untuk semua ukuran file. Ini mempertahankan berkas parsial yang kontigu sehingga jeda/resume tidak menganggap file prealokasi berisi segmen lengkap.
- Memperjelas nama konstanta namespace SharedPreferences arsip percakapan agar secret scanner tidak menganggapnya kredensial; aturan pemindaian tetap aktif.
- Mendeklarasikan tipe `dataSync` untuk service foreground WorkManager di manifest modul Hugging Face agar lulus Android lint.

## [0.3.5] - 2026-11-25

### Ditambahkan
- **Validasi native sebelum model dimuat** (`NativeCheck`, `EnginePreflight`): APK diperiksa apakah memuat `libneuron_llama.so` dan untuk ABI apa, dicocokkan dengan ABI perangkat dan proses (32/64-bit), header ELF berkas hasil ekstraksi dicek, dan sambungan JNI diuji lewat `nativeSystemInfo()`. Berkas model dicek (ada, `.gguf`, tidak terpotong, header `GGUF`) dan perkiraan RAM (model + KV cache) dibandingkan dengan `MemAvailable`.
- **Error dibedakan per jenis**: `ENGINE_NATIVE`, `ENGINE_MODEL`, `ENGINE_RAM`, `ENGINE_CONTEXT`, `ENGINE_CANCELLED` (kode PlatformException dari Kotlin, pesan native diberi tag `[MODEL]`/`[RAM]`/`[CONTEXT]`/`[NATIVE]`). `friendlyError` menampilkan kategori berbeda untuk tiap kode. Generate yang terhenti karena model dilepas kini dilaporkan sebagai `ENGINE_CANCELLED`, bukan tampak sebagai jawaban selesai.
- **Pembatas riwayat chat** (`HistoryLimiter`): jumlah pesan (maks 16) dan perkiraan token terhadap `contextLength` yang dimuat; pesan terlama dibuang lebih dulu, pemangkasan dilaporkan ke UI, pesan tunggal yang terlalu panjang ditolak dengan error konteks. Riwayat di memori Flutter juga dibatasi (40 pesan).
- **Peringatan di UI chat** (event `notice` pada `neuron/chat`): RAG dimatikan, template ChatML dipakai sebagai cadangan, riwayat dipangkas. Peringatan template juga muncul saat model dijalankan dari Model Hub.
- **Notifikasi konfigurasi API lama**: `engine.mode "API"`, `baseUrl`, `apiKey`, `model` di `project.json`, atau kunci API tersimpan, ditemukan dan dibuang dengan pemberitahuan sekali; menyimpan `engine/api.json` berisi konfigurasi API memunculkan peringatan bahwa isinya diabaikan.

### Diubah
- **RAG di chat mati secara bawaan** (pengujian awal). Dokumen dan indeks tidak dihapus; nyalakan lewat Pengaturan → "RAG di chat".
- Fallback ChatML tetap ada, tetapi selalu disertai peringatan (sebelumnya hanya `Log.w`).

### Diperbaiki
- Handle native tidak lagi bocor bila memuat LoRA gagal setelah model termuat; `nativeLoad() == 0` divalidasi eksplisit.
- `unload()` yang menyela di antara pembacaan handle dan lock generate tidak lagi bisa memakai memori yang sudah dibebaskan; `embed()` menolak model yang belum dimuat alih-alih memanggil native dengan handle kosong.
- Komentar/jembatan yang masih menyiratkan permintaan HTTP/API dibersihkan.

## [0.3.4] - 2026-11-24

### Diperbaiki
- Menyertakan submodule `ggml-org/llama.cpp` agar library native tersedia saat build APK release.

## [0.3.3] - 2026-11-24

### Diperbaiki
- Menambahkan pemeriksaan lifecycle sebelum dialog pengaturan model dibuka.

## [0.3.2] - 2026-11-24

### Diperbaiki
- Menuntaskan lint Flutter yang menghalangi verifikasi dan build APK release.

## [0.3.1] - 2026-11-24

### Diperbaiki
- Memperbaiki lint Flutter dan pemeriksaan async context agar workflow verifikasi serta build release APK dapat berjalan.

## [0.3.0] - 2026-11-24

### Ditambahkan
- **Alur kerja 4 langkah** (Pilih model → Unduh → Jalankan → Chat & edit): indikator status di Model Hub yang mengikuti kondisi model secara langsung, ditampilkan juga di tampilan kosong Chat beserta contoh perintah cepat (Ringkas teks, Jelaskan sederhana, Bantu kode). Logika langkah diuji di `flow_stepper_test.dart`.
- **Model Hub**: katalog model GGUF kurasi, pemilihan file otomatis, unduh → aktif → chat dalam satu alur.
- **Jalankan/Hentikan model** (muat ke memori atau lepas), peringatan RAM rendah, dan **Pengaturan model**
  (prompt sistem dengan preset, temperature, maks token, panjang konteks). Ganti nama model terpasang.
- **Onboarding** pertama kali: cek perangkat, rekomendasi model sesuai RAM, unduh otomatis.
- Chat: render format ringan dan **blok kode dengan tombol Salin**, kecepatan jawaban (token/dtk), **Edit** pesan,
  **Ulangi** jawaban, **Salin**, dan **Perbaiki** (membuka Copilot dengan jawaban itu).
- **Riwayat percakapan** dengan judul otomatis; percakapan lama diarsipkan saat memulai yang baru.
- Pemulihan status unduhan model saat halaman Model Hub dibuka kembali.
- Pesan error yang bisa ditindaklanjuti (jaringan, penyimpanan, memori, akses, library native).
- Halaman **Tentang** dengan versi dan identitas pembuat.

### Dihapus
- **Mode API / model online.** Chat kini hanya memakai model GGUF lokal (llama.cpp). `RemoteApiEngine`, kolom Base URL,
  model, dan API key di dialog Pengaturan, serta `saveEngine`/`setEngineMode` di bridge sudah dihapus.
  `project.json` lama bernilai `"API"` tetap terbaca dan dianggap `LOCAL`; kunci API lama di penyimpanan
  terenkripsi dibuang saat aplikasi dibuka. Dialog Pengaturan menampilkan model aktif dan status runtime native.
- Sisa kode/teks mode API dibersihkan: `ProjectBridge.indexKnowledge` tidak lagi memakai `engine.apiKey` (penyebab error kompilasi), pesan error/Copilot tidak lagi menyarankan "mode API", dokumentasi dan README hanya menyebut engine lokal.
- **Server lokal OpenAI-compatible** (modul `:server`, halaman Server, `LocalServerService`, izin FGS specialUse) dihapus. Aplikasi tidak lagi membuka endpoint API apa pun; alurnya: unduh GGUF (Model Hub / Hugging Face) → pilih → chat / Copilot / edit.
- Indeks RAG lama mungkin dibangun ulang sekali karena label mesin tidak lagi memuat nama model API.

### Diubah
- Copilot mengulang satu kali bila model lokal membalas JSON rusak, dan membuang blok `<think>`.
- `EditHistory` dipindah dari `main.dart` ke `edit_history.dart`.

### Catatan
- Perubahan ini belum diverifikasi di perangkat. Jalankan CI dan checklist di `docs/VERIFICATION_CHECKLIST.md`
  (bagian "Model Hub, chat, dan onboarding") sebelum rilis stabil.

## [0.2.8] - sebelumnya
- Lihat `docs/STATUS.md` dan `docs/RELEASE.md`.

## Unreleased
- Tokenizer: bagian **Uji tokenisasi** di tab Tokenizer. Teks bebas dipecah memakai kosakata GGUF yang dibuka (vocab-only, bobot
  tidak dimuat, tidak mengganggu model chat), menampilkan token berwarna dengan ID-nya, jumlah token/karakter/byte, rasio
  karakter per token, saklar "Tambah BOS/EOS" dan "Kenali token khusus", dan hex untuk token byte-fallback parsial. Batas 32 KB
  teks dan 4000 token ditampilkan (total tetap dihitung). Kode: JNI `NativeTokenizer_nativeTokenizeFile` (`neuron_llama.cpp`),
  `engine/NativeTokenizer.kt`, bridge `tokenizeText`/`tokenizeRelease`, `tokenizer_tab.dart`. Tes: `NativeTokenizerTest`,
  `tokenize_probe_test.dart`. JNI dan UI belum dikompilasi/diuji di perangkat.
- Edit AI: tab `model/chat_template.jinja` kini punya panel Pratinjau Template di bawah editor. Template dirender langsung dengan
  mesin Jinja yang sama dengan chat (percakapan contoh satu atau beberapa giliran, system prompt contoh, saklar
  `add_generation_prompt`, penanda baris baru), dan galat sintaks tampil sebelum disimpan. Kode: `engine/TemplatePreview.kt`,
  bridge `templatePreview`, `flutter_app/lib/template_preview.dart`. Tes: `TemplatePreviewTest`, `template_preview_test.dart`.
- Chat AI: tombol **Lanjutkan** pada jawaban terakhir yang dihentikan atau terpotong batas token (jumlah token dibandingkan
  dengan `maxTokens` di `chat/params.json`). Sambungan digabung ke gelembung yang sama; giliran bantu tidak tampil. Galat saat
  menyambung tidak menghapus jawaban lama. Tes: `chat_continue_test.dart`. Belum dikompilasi/dijalankan.
- Perbaikan celah yang tercatat di STATUS: (1) `HfClient.fileChecksums/fileSizes` kini membaca SEMUA halaman tree API
  (header `Link rel="next"`, hanya host huggingface.co, batas 200 halaman) sehingga repo besar tidak lagi terpotong;
  tes `TreePaginationTest`. (2) Inspektur `chat/params.json` dan validasi Masalah memakai kunci camelCase
  (`topP`, `topK`, `maxTokens`) sesuai `ChatParams`; kunci snake_case lama dibaca, diganti saat disimpan, dan diberi
  peringatan di panel Masalah. Belum dikompilasi/dijalankan.
- Privasi per model: dialog Fitur punya tombol "Edit privasi model". Alurnya: pilih model lokal yang terpasang, kartu info menampilkan file yang diedit (`<model>.gguf.privacy.json`, di samping model), status model (aktif atau belum), dan repo asal unduhan; ambil `privacy.json` dari repo asal (bawaan `bytecode66/Froged_N1`), edit, lalu "Simpan saja" atau "Simpan & pakai" (guardrail digabung tanpa duplikat; hanya untuk model aktif). Berkas privasi ikut terhapus saat model dihapus. Parser (`PrivacyPolicy`) toleran terhadap skema; belum diuji build/perangkat.
