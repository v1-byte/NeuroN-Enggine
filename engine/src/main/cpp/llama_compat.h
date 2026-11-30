#pragma once
// Semua bagian yang berubah antar versi llama.cpp dikumpulkan di sini.
// Jika build gagal setelah update llama.cpp, biasanya cukup memperbaiki file ini.
// Default = API baru (flash_attn_type + llama_memory_*). Untuk llama.cpp lama definisikan NEURON_OLD_LLAMA_API.
// Untuk API LoRA baru (llama_set_adapters_lora) definisikan NEURON_NEW_LORA_API.
#include <string>
#include "llama.h"

// Biasanya dideteksi otomatis oleh CMakeLists.txt. NEURON_OLD_LLAMA_API = kompatibilitas lama (keduanya).
#ifdef NEURON_OLD_LLAMA_API
#  ifndef NEURON_OLD_FLASH_API
#    define NEURON_OLD_FLASH_API
#  endif
#  ifndef NEURON_OLD_KV_API
#    define NEURON_OLD_KV_API
#  endif
#endif

inline void neuron_set_flash_attn(llama_context_params& p, bool on) {
#ifdef NEURON_OLD_FLASH_API
    p.flash_attn = on;
#else
    p.flash_attn_type = on ? LLAMA_FLASH_ATTN_TYPE_ENABLED : LLAMA_FLASH_ATTN_TYPE_DISABLED;
#endif
}

inline void neuron_clear_kv(llama_context* ctx) {
#ifdef NEURON_OLD_KV_API
    llama_kv_cache_clear(ctx);
#else
    llama_memory_clear(llama_get_memory(ctx), true);
#endif
}

// Hapus entri KV dari posisi `from` sampai akhir (sequence 0). false = tidak didukung (mis. model recurrent/SWA).
inline bool neuron_kv_trim(llama_context* ctx, int from) {
#ifdef NEURON_OLD_KV_API
    return llama_kv_cache_seq_rm(ctx, 0, from, -1);
#else
    return llama_memory_seq_rm(llama_get_memory(ctx), 0, from, -1);
#endif
}

// Context shift: buang n_discard token setelah n_keep, geser sisanya ke kiri. false = model tidak mendukung.
inline bool neuron_kv_can_shift(llama_context* ctx) {
#ifdef NEURON_OLD_KV_API
    return llama_kv_cache_can_shift(ctx);
#else
    return llama_memory_can_shift(llama_get_memory(ctx));
#endif
}
inline void neuron_kv_shift(llama_context* ctx, int n_keep, int n_discard) {
#ifdef NEURON_OLD_KV_API
    llama_kv_cache_seq_rm(ctx, 0, n_keep, n_keep + n_discard);
    llama_kv_cache_seq_add(ctx, 0, n_keep + n_discard, -1, -n_discard);
#else
    llama_memory_t m = llama_get_memory(ctx);
    llama_memory_seq_rm(m, 0, n_keep, n_keep + n_discard);
    llama_memory_seq_add(m, 0, n_keep + n_discard, -1, -n_discard);
#endif
}

inline int neuron_piece(const llama_vocab* v, llama_token t, char* buf, int n) {
    return llama_token_to_piece(v, t, buf, n, /*lstrip*/ 0, /*special*/ true);
}

// Lepas SEMUA adapter LoRA dari context. API lama (llama_set_adapter_lora) bersifat aditif: tanpa ini,
// memasang adapter kedua akan menumpuk di atas yang pertama, bukan menggantikannya.
inline void neuron_lora_clear(llama_context* ctx) {
#ifdef NEURON_NEW_LORA_API
    llama_set_adapters_lora(ctx, nullptr, 0, nullptr);
#else
    llama_clear_adapter_lora(ctx);
#endif
}

// Jadikan [ad] SATU-SATUNYA adapter aktif dengan skala [scale]. Gagal = tidak ada adapter aktif (bukan tumpukan sebagian).
inline bool neuron_lora_set_only(llama_context* ctx, llama_adapter_lora* ad, float scale, std::string& err) {
    neuron_lora_clear(ctx);
#ifdef NEURON_NEW_LORA_API
    llama_adapter_lora* arr[1] = {ad};
    float sc[1] = {scale};
    llama_set_adapters_lora(ctx, arr, 1, sc);
#else
    if (llama_set_adapter_lora(ctx, ad, scale) != 0) { err = "Gagal mengaktifkan LoRA"; return false; }
#endif
    return true;   // adapter dibebaskan otomatis bersama model
}

// Penalti repetisi: API lama memakai (n_vocab, last_n, ...); API baru membuang n_vocab. Dideteksi di CMakeLists.txt.
inline llama_sampler* neuron_sampler_penalties(int32_t n_vocab, int32_t last_n, float repeat, float freq, float presence) {
#ifdef NEURON_SAMPLER_NVOCAB
    return llama_sampler_init_penalties(n_vocab, last_n, repeat, freq, presence);
#else
    (void)n_vocab;
    return llama_sampler_init_penalties(last_n, repeat, freq, presence);
#endif
}

// Mirostat v1 (butuh n_vocab di API lama; m = 100 sesuai bawaan llama.cpp).
inline llama_sampler* neuron_sampler_mirostat(int32_t n_vocab, uint32_t seed, float tau, float eta) {
#ifdef NEURON_MIROSTAT_NVOCAB
    return llama_sampler_init_mirostat(n_vocab, seed, tau, eta, 100);
#else
    (void)n_vocab;
    return llama_sampler_init_mirostat(seed, tau, eta, 100);
#endif
}
