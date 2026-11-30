# Sampler lanjutan, mode JSON/GBNF, dan tool calling OpenAI

Status: **BELUM dikompilasi atau dijalankan** (tanpa Kotlin/Gradle/NDK/Flutter di lingkungan penulisan). Teks grammar yang dihasilkan
generator sudah diperiksa dengan prototipe terpisah (semua aturan terdefinisi, tanda kurung/kutip seimbang), tetapi parser asli
llama.cpp belum pernah menerimanya. Jalankan tes di bagian akhir sebelum mempercayai fitur ini.

## 1. Parameter sampler (`chat/params.json`, Modelfile, atau Parameter per model)

| Kunci `ChatParams` | Arti | Bawaan | Modelfile |
|---|---|---|---|
| `typicalP` | typical sampling, 1 = nonaktif | 1 | `typical_p` |
| `mirostat` | 0 mati, 1 = v1, 2 = v2. Bila aktif, top-k/top-p/min-p **tidak dipakai** | 0 | `mirostat` |
| `mirostatTau` / `mirostatEta` | target entropi / laju belajar | 5 / 0,1 | `mirostat_tau` / `mirostat_eta` |
| `penaltyLastN` | jendela penalti repetisi; 0 = penalti mati, -1 = seluruh konteks | 64 | `repeat_last_n` |
| `jsonMode` | paksa keluaran JSON valid (grammar JSON bawaan) | false | (tidak ada) |
| `grammar` | GBNF khusus, aturan awal harus `root`; menang atas `jsonMode` | "" | (tidak ada) |

Urutan rantai di native: `logit_bias → grammar → penalti → top-k → typical → top-p → min-p → temp → dist`
(dengan mirostat: `... → temp → mirostat`). `temperature = 0` tetap greedy dan mengabaikan mirostat; grammar tetap berlaku.

Catatan perilaku:
- Grammar membatasi token, bukan panjang. Bila `maxTokens` habis sebelum JSON selesai, hasilnya JSON terpotong. Naikkan `maxTokens`.
- Grammar ditolak dua kali: pemeriksaan ringan di Kotlin (`Gbnf.validate`, pesan Indonesia) lalu parser llama.cpp (`ENGINE_GRAMMAR`).
- Prefix cache tetap bekerja; state grammar dibuat baru tiap generate.

## 2. Tool calling format OpenAI

Dua jalur, sengaja terpisah:

| | `ToolEngine` (lama) | `OpenAiToolCalling` (baru) |
|---|---|---|
| Eksekusi tool | otomatis di aplikasi (maks 4 langkah) | **tidak**: panggilan dikembalikan ke pemanggil |
| Format | `<tool_call>` di dalam teks | `tools` / `tool_choice` / `tool_calls` OpenAI |
| Sumber tool | `features/features.json` | argumen panggilan (`OpenAiTool.from(ToolDef)` untuk memakai features.json) |

Alur: pemanggil mengirim `messages` + `tools` (+ `tool_choice`) → mendapat `chat.completion`. Bila `finish_reason == "tool_calls"`,
pemanggil menjalankan tool, menambahkan pesan assistant (dengan `tool_calls`) dan pesan `{"role":"tool","tool_call_id":...,"content":...}`,
lalu memanggil lagi. Di model, riwayat itu diterjemahkan ke `<tool_call>...</tool_call>` dan `<tool_response>...</tool_response>`.

`tool_choice`:
- `auto` (bawaan): model bebas; keluaran **tidak dipaksa**. Format salah atau tool tak dikenal dikembalikan sebagai teks biasa.
- `none`: tool dimatikan.
- `required` / `{"type":"function","function":{"name":"x"}}`: keluaran dipaksa grammar `<tool_call>{"name":<tool>,"arguments":<sesuai skema>}</tool_call>`.
  Grammar ini menimpa `grammar`/`jsonMode` pengguna untuk giliran itu.
- `parallel = true`: boleh beberapa blok `<tool_call>` dalam satu jawaban (stop sequence penutup dilepas).

JSON Schema yang didukung untuk memaksa argumen: `type` (object, array, string, number, integer, boolean, null, atau daftar type),
`properties` + `required` (objek tertutup, urutan kunci mengikuti skema, properti opsional mengikuti yang wajib), `enum`, `const`,
`items` + `minItems` (0/1), `anyOf`/`oneOf`. Yang lain (`$ref`, `pattern`, `minimum`, `maxItems`, `additionalProperties`) diabaikan
dan jatuh ke JSON bebas, jadi **argumen sah secara sintaks tetapi belum tentu memenuhi batasan itu**; validasi tetap di sisi tool.

### Dari Flutter
MethodChannel `neuron/tools`, method `complete`, argumen `messages` (String JSON), `tools`, `toolChoice`, `parallel`; hasil String JSON
`chat.completion`. Contoh Dart:

```dart
const ch = MethodChannel('neuron/tools');
final json = await ch.invokeMethod<String>('complete', {
  'messages': jsonEncode([{'role': 'user', 'content': 'Berapa 17*23?'}]),
  'tools': jsonEncode([{'type': 'function', 'function': {'name': 'calculate', 'description': 'Hitung ekspresi',
    'parameters': {'type': 'object', 'properties': {'expression': {'type': 'string'}}, 'required': ['expression']}}}]),
  'toolChoice': 'required',
});
```

## 3. Verifikasi (urut)
```
./scripts/setup_native.sh --tag <tag>
./gradlew :engine:testDebugUnitTest          # GbnfTest, OpenAiToolsTest, ModelDefaultsTest, ModelParamOverrideTest, EngineErrorsTest
./gradlew :engine:assembleDebug -PwithNative # periksa log CMake: "NeuroN API defs: ..." (NEURON_SAMPLER_NVOCAB muncul hanya di llama.cpp lama)
cd flutter_app && flutter test test/model_params_logic_test.dart test/errors_test.dart
```
Uji perangkat: (1) `jsonMode=true` dengan prompt "daftar 3 buah dalam JSON" → keluaran harus parse sebagai JSON; (2) grammar `root ::= "ya" | "tidak"`;
(3) `mirostat=2` dengan temperature 0,8; (4) `tool_choice=required` dengan tool `calculate`; (5) grammar rusak → pesan "Grammar / mode JSON ditolak".
Bila ada tes gagal karena salah hitung ekspektasi (bukan salah kode), perbaiki ekspektasinya.
