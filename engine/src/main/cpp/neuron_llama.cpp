// JNI NeuroN Engine <-> llama.cpp. Ditulis terhadap API llama.cpp yang memakai llama_vocab / llama_memory.
// Belum dikompilasi/diuji: lihat docs/NATIVE.md dan llama_compat.h bila ada error API.
#include <jni.h>
#include <android/log.h>
#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cmath>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>
#include "llama.h"
#include "llama_compat.h"

#define TAG "NeuroN"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)

// Teruskan log internal llama.cpp/ggml ke logcat (tag NeuroN-llama) supaya error load terlihat di perangkat.
static void llama_log_cb(ggml_log_level level, const char* text, void*) {
    int prio = level == GGML_LOG_LEVEL_ERROR ? ANDROID_LOG_ERROR
             : level == GGML_LOG_LEVEL_WARN  ? ANDROID_LOG_WARN : ANDROID_LOG_INFO;
    __android_log_write(prio, "NeuroN-llama", text);
}

namespace {

struct Handle {
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    const llama_vocab* vocab = nullptr;
    int n_ctx = 0, n_batch = 0, threads = 4;
    std::atomic<bool> cancel{false};
    std::vector<llama_token> cached;   // token yang saat ini ada di KV cache (urut dari posisi 0)
    // Adapter LoRA yang pernah dimuat, per path: memasang ulang adapter yang sama tidak membaca berkas dan tidak menambah RAM.
    // Dimiliki model; dibebaskan bersama model (jangan dibebaskan satu per satu).
    std::unordered_map<std::string, llama_adapter_lora*> adapters;
    std::string active_lora;           // kosong = tanpa adapter
    // Metrik generate terakhir (mikrodetik / jumlah token); dibaca lewat nativeLastMetrics.
    int64_t m_prompt = 0, m_reused = 0, m_prefill_us = 0, m_first_us = 0;
    // Context embedding yang dipakai ulang antar panggilan (RAG memanggil embed ratusan kali). Dibuat ulang hanya bila teks lebih panjang dari kapasitasnya.
    llama_context* ectx = nullptr;
    int ectx_cap = 0;
};
inline int64_t now_us() {
    return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
std::once_flag g_init;

void throw_java(JNIEnv* env, const std::string& msg) {
    jclass c = env->FindClass("java/lang/RuntimeException");
    env->ThrowNew(c, msg.c_str());
}
std::string jstr(JNIEnv* env, jstring s) {
    if (!s) return {};
    const char* c = env->GetStringUTFChars(s, nullptr);
    std::string r(c);
    env->ReleaseStringUTFChars(s, c);
    return r;
}
// Teks dikirim sebagai byte UTF-8 (bukan jstring) agar emoji/karakter non-BMP aman.
std::string bytes_to_string(JNIEnv* env, jbyteArray a) {
    if (!a) return {};
    jsize n = env->GetArrayLength(a);
    std::string s(static_cast<size_t>(n), '\0');
    if (n) env->GetByteArrayRegion(a, 0, n, reinterpret_cast<jbyte*>(s.data()));
    return s;
}
jbyteArray string_to_bytes(JNIEnv* env, const char* p, int n) {
    jbyteArray a = env->NewByteArray(n);
    env->SetByteArrayRegion(a, 0, n, reinterpret_cast<const jbyte*>(p));
    return a;
}
ggml_type kv_type(const std::string& s) {
    if (s == "q8_0") return GGML_TYPE_Q8_0;
    if (s == "q4_0") return GGML_TYPE_Q4_0;
    return GGML_TYPE_F16;
}
// Pilihan backend GPU/NPU ("auto" | "cpu" | "vulkan" | "opencl" | "hexagon"), diatur Kotlin sebelum nativeLoad.
std::mutex g_pref_mu;
std::string g_backend_pref = "auto";

std::string lower_str(std::string s) {
    for (auto& c : s) c = (char)std::tolower((unsigned char)c);
    return s;
}
// Nilai dari ggml dipakai di format teks bertab/berbaris; buang pemisah dari isinya.
std::string clean_str(const char* p) {
    std::string s = p ? p : "";
    for (auto& c : s) if (c == '\t' || c == '\n' || c == '\r') c = ' ';
    return s;
}
std::string dev_reg_name(ggml_backend_dev_t d) {
    ggml_backend_reg_t r = ggml_backend_dev_backend_reg(d);
    return r ? clean_str(ggml_backend_reg_name(r)) : std::string();
}
bool pref_matches(const std::string& pref, const std::string& hay) {   // hay sudah huruf kecil
    if (pref == "vulkan") return hay.find("vulkan") != std::string::npos;
    if (pref == "opencl") return hay.find("opencl") != std::string::npos;
    if (pref == "hexagon") return hay.find("hexagon") != std::string::npos || hay.find("htp") != std::string::npos;
    return false;
}
std::vector<llama_token> tokenize(const llama_vocab* v, const std::string& s, bool add_special) {
    int n = -llama_tokenize(v, s.c_str(), (int)s.size(), nullptr, 0, add_special, true);
    std::vector<llama_token> t(std::max(n, 0));
    if (n <= 0) return t;
    int r = llama_tokenize(v, s.c_str(), (int)s.size(), t.data(), (int)t.size(), add_special, true);
    if (r < 0) t.clear(); else t.resize(r);
    return t;
}
// Cache vocab-only untuk uji tokenisasi (tab Tokenizer): hanya kosakata yang dibaca, bobot tidak dimuat, jadi cepat dan
// hemat RAM, dan tidak mengganggu model yang sedang dipakai chat. Dibebaskan saat ganti berkas atau nativeReleaseVocab.
struct VocabCache {
    std::mutex mu;
    std::string path;
    llama_model* model = nullptr;
};
VocabCache g_vocab;

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeLoad(
        JNIEnv* env, jobject, jstring jpath, jint nCtx, jint threads, jint gpuLayers, jint batch,
        jboolean flash, jstring jkv, jint ropeType, jfloat ropeScale) {
    std::call_once(g_init, [] { llama_log_set(llama_log_cb, nullptr); llama_backend_init(); });
    std::string path = jstr(env, jpath), kv = jstr(env, jkv);

    llama_model_params mp = llama_model_default_params();
#if !defined(NEURON_HAS_VULKAN) && !defined(NEURON_HAS_OPENCL)
    if (gpuLayers > 0) LOGI("numGpuLayers=%d diabaikan: library dibuild tanpa backend GPU (-PwithVulkan / -PwithOpenCL)", gpuLayers);
    gpuLayers = 0;
#endif
    std::string pref;
    { std::lock_guard<std::mutex> g(g_pref_mu); pref = g_backend_pref; }
    if (pref == "cpu") gpuLayers = 0;
    // Pilihan backend tertentu: batasi offload ke perangkat backend itu saja (daftar berakhir nullptr).
    // Tidak ketemu = pakai pemilihan otomatis llama.cpp, bukan gagal.
    std::vector<ggml_backend_dev_t> chosen;
    if (gpuLayers > 0 && pref != "auto" && pref != "cpu") {
        for (size_t i = 0; i < ggml_backend_dev_count(); i++) {
            ggml_backend_dev_t d = ggml_backend_dev_get(i);
            if (ggml_backend_dev_type(d) == GGML_BACKEND_DEVICE_TYPE_CPU) continue;
            if (pref_matches(pref, lower_str(dev_reg_name(d) + " " + clean_str(ggml_backend_dev_name(d))))) chosen.push_back(d);
        }
        if (chosen.empty()) {
            LOGI("backend '%s' tidak ditemukan di build ini; memakai pemilihan otomatis", pref.c_str());
        } else {
            chosen.push_back(nullptr);
            mp.devices = chosen.data();
        }
    }
    mp.n_gpu_layers = gpuLayers;
    llama_model* model = llama_model_load_from_file(path.c_str(), mp);
    if (!model) { throw_java(env, "[MODEL] llama.cpp menolak model (arsitektur/kuantisasi tidak didukung versi llama.cpp ini, file rusak, atau RAM habis saat memuat; detail di logcat NeuroN-llama): " + path); return 0; }

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = nCtx;
    cp.n_batch = batch;
    cp.n_ubatch = std::min<int>(batch, 512);
    cp.n_threads = threads;
    cp.n_threads_batch = threads;
    neuron_set_flash_attn(cp, flash);
    cp.type_k = kv_type(kv);
    cp.type_v = kv_type(kv);
    if (ropeType == 1) cp.rope_scaling_type = LLAMA_ROPE_SCALING_TYPE_LINEAR;
    else if (ropeType == 2) cp.rope_scaling_type = LLAMA_ROPE_SCALING_TYPE_YARN;
    if (ropeType != 0 && ropeScale > 0.f) cp.rope_freq_scale = ropeScale;

    llama_context* ctx = llama_init_from_model(model, cp);
    if (!ctx) {
        llama_model_free(model);
        throw_java(env, "[RAM] Gagal membuat context: alokasi KV cache gagal. Turunkan contextLength / kvCacheType atau pakai model lebih kecil");
        return 0;
    }
    auto* H = new Handle();
    H->model = model; H->ctx = ctx; H->vocab = llama_model_get_vocab(model);
    H->n_ctx = nCtx; H->n_batch = batch; H->threads = threads;
    LOGI("model dimuat: ctx=%d batch=%d threads=%d", nCtx, batch, threads);
    return reinterpret_cast<jlong>(H);
}

// Ganti seluruh adapter aktif dengan satu adapter. Adapter dimuat dulu (gagal = keadaan lama tidak berubah);
// baru setelah itu adapter lama dilepas dari context. KV cache dibuang karena bobot efektif berubah.
JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeLoadLora(
        JNIEnv* env, jobject, jlong h, jstring jpath, jfloat scale) {
    auto* H = reinterpret_cast<Handle*>(h);
    if (!H) { throw_java(env, "[MODEL] Model belum dimuat"); return; }
    std::string path = jstr(env, jpath);
    llama_adapter_lora* ad = nullptr;
    auto it = H->adapters.find(path);
    if (it != H->adapters.end()) {
        ad = it->second;
    } else {
        ad = llama_adapter_lora_init(H->model, path.c_str());
        if (!ad) {
            throw_java(env, "[MODEL] llama.cpp menolak adapter LoRA: bentuk tensor tidak cocok dengan model aktif (ukuran/varian berbeda) atau berkas rusak. Detail di logcat NeuroN-llama: " + path);
            return;
        }
        H->adapters[path] = ad;
    }
    std::string err;
    if (!neuron_lora_set_only(H->ctx, ad, scale, err)) {
        H->active_lora.clear();
        neuron_clear_kv(H->ctx); H->cached.clear();
        throw_java(env, "[MODEL] " + err);
        return;
    }
    H->active_lora = path;
    neuron_clear_kv(H->ctx); H->cached.clear();
    LOGI("LoRA aktif: %s (skala %.2f)", path.c_str(), (double)scale);
}

JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeClearLora(JNIEnv* env, jobject, jlong h) {
    auto* H = reinterpret_cast<Handle*>(h);
    if (!H) { throw_java(env, "[MODEL] Model belum dimuat"); return; }
    neuron_lora_clear(H->ctx);
    H->active_lora.clear();
    neuron_clear_kv(H->ctx); H->cached.clear();
    LOGI("LoRA dilepas");
}

JNIEXPORT jbyteArray JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeApplyTemplate(
        JNIEnv* env, jobject, jlong h, jobjectArray roles, jobjectArray contents, jbyteArray jtmpl, jboolean addAss) {
    auto* H = reinterpret_cast<Handle*>(h);
    jsize n = env->GetArrayLength(roles);
    std::vector<std::string> r(n), c(n);
    std::vector<llama_chat_message> msgs(n);
    size_t total = 1024;
    for (jsize i = 0; i < n; i++) {
        auto ra = (jbyteArray)env->GetObjectArrayElement(roles, i);
        auto ca = (jbyteArray)env->GetObjectArrayElement(contents, i);
        r[i] = bytes_to_string(env, ra); c[i] = bytes_to_string(env, ca);
        env->DeleteLocalRef(ra); env->DeleteLocalRef(ca);
        msgs[i] = {r[i].c_str(), c[i].c_str()};
        total += (r[i].size() + c[i].size()) * 2 + 64;
    }
    std::string t = bytes_to_string(env, jtmpl);
    // Catatan: hanya template yang dikenali llama.cpp (ChatML, Llama, Gemma, dll). Jinja bebas tidak didukung.
    const char* tp = t.empty() ? llama_model_chat_template(H->model, nullptr) : t.c_str();
    if (!tp) return nullptr;
    std::vector<char> buf(total);
    int out = llama_chat_apply_template(tp, msgs.data(), msgs.size(), addAss, buf.data(), (int)buf.size());
    if (out > (int)buf.size()) {
        buf.resize(out);
        out = llama_chat_apply_template(tp, msgs.data(), msgs.size(), addAss, buf.data(), (int)buf.size());
    }
    if (out < 0) return nullptr;
    return string_to_bytes(env, buf.data(), out);
}

JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeGenerate(
        JNIEnv* env, jobject, jlong h, jbyteArray jprompt, jfloat temp, jfloat topP, jint topK, jfloat minP,
        jfloat repeat, jfloat presence, jfloat freq, jint maxTokens, jlong seed,
        jfloat typicalP, jint mirostat, jfloat mirostatTau, jfloat mirostatEta, jint penaltyLastN, jbyteArray jgrammar,
        jintArray biasIds, jfloatArray biasVals, jobject cb) {
    auto* H = reinterpret_cast<Handle*>(h);
    H->cancel = false;
    H->m_prompt = H->m_reused = H->m_prefill_us = H->m_first_us = 0;
    const int64_t t_start = now_us();
    std::string prompt = bytes_to_string(env, jprompt);

    // Tokenisasi: template chat sudah memuat token khusus; tambahkan BOS hanya jika model butuh & belum ada.
    std::vector<llama_token> toks = tokenize(H->vocab, prompt, false);
    if (llama_vocab_get_add_bos(H->vocab) && (toks.empty() || toks[0] != llama_vocab_bos(H->vocab)))
        toks.insert(toks.begin(), llama_vocab_bos(H->vocab));
    if (toks.empty()) { throw_java(env, "[MODEL] Prompt kosong / gagal tokenisasi (vocab model bermasalah)"); return; }
    // Prompt terlalu panjang: pertahankan awal (system prompt) + ekor (pesan terbaru), buang bagian tengah.
    const int n_keep = std::min(128, H->n_ctx / 4);
    {
        const int reserve = std::max(16, std::min((int)maxTokens, H->n_ctx / 4));
        const int budget = H->n_ctx - 1 - reserve;
        if ((int)toks.size() > budget) {
            if (budget <= n_keep) { throw_java(env, "[CONTEXT] contextLength terlalu kecil untuk prompt ini"); return; }
            int tail = budget - n_keep;
            LOGI("prompt %zu token > batas %d: bagian tengah dibuang", toks.size(), budget);
            toks.erase(toks.begin() + n_keep, toks.end() - tail);
        }
    }

    // Sampler: logit_bias -> grammar -> penalties -> top_k -> typical -> top_p -> min_p -> temp -> (mirostat | dist(seed))
    // Grammar ditaruh paling awal: token yang melanggar grammar bernilai -inf sebelum top_k/top_p memangkas kandidat.
    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> smpl(
        llama_sampler_chain_init(llama_sampler_chain_default_params()), &llama_sampler_free);
    jsize nb = biasIds ? env->GetArrayLength(biasIds) : 0;
    if (nb > 0) {
        std::vector<jint> ids(nb); std::vector<jfloat> vals(nb);
        env->GetIntArrayRegion(biasIds, 0, nb, ids.data());
        env->GetFloatArrayRegion(biasVals, 0, nb, vals.data());
        std::vector<llama_logit_bias> bias(nb);
        for (jsize i = 0; i < nb; i++) bias[i] = {ids[i], vals[i]};
        llama_sampler_chain_add(smpl.get(), llama_sampler_init_logit_bias(llama_vocab_n_tokens(H->vocab), nb, bias.data()));
    }
    const std::string grammar = jgrammar ? bytes_to_string(env, jgrammar) : std::string();
    if (!grammar.empty()) {
        llama_sampler* g = llama_sampler_init_grammar(H->vocab, grammar.c_str(), "root");
        if (!g) { throw_java(env, "[GRAMMAR] Grammar GBNF ditolak llama.cpp (sintaks salah atau tidak ada aturan 'root'). Periksa grammar di Parameter Chat."); return; }
        llama_sampler_chain_add(smpl.get(), g);
    }
    // penaltyLastN: 0 = matikan penalti, -1 = seluruh konteks.
    const int pen_window = penaltyLastN < 0 ? H->n_ctx : (int)penaltyLastN;
    llama_sampler* pen = nullptr;   // pointer mentah: dimiliki chain, dipakai untuk memberi tahu ekor prompt
    if (pen_window > 0 && (repeat != 1.f || freq != 0.f || presence != 0.f)) {
        pen = neuron_sampler_penalties(llama_vocab_n_tokens(H->vocab), pen_window, repeat, freq, presence);
        llama_sampler_chain_add(smpl.get(), pen);
    }
    const uint32_t rng_seed = seed < 0 ? LLAMA_DEFAULT_SEED : (uint32_t)seed;
    if (temp <= 0.f) {
        llama_sampler_chain_add(smpl.get(), llama_sampler_init_greedy());
    } else if (mirostat == 1 || mirostat == 2) {
        // Mirostat memilih token sendiri dari distribusi bersuhu; top_k/top_p/min_p sengaja tidak dipasang.
        llama_sampler_chain_add(smpl.get(), llama_sampler_init_temp(temp));
        llama_sampler_chain_add(smpl.get(), mirostat == 1
            ? neuron_sampler_mirostat(llama_vocab_n_tokens(H->vocab), rng_seed, mirostatTau, mirostatEta)
            : llama_sampler_init_mirostat_v2(rng_seed, mirostatTau, mirostatEta));
    } else {
        if (topK > 0) llama_sampler_chain_add(smpl.get(), llama_sampler_init_top_k(topK));
        if (typicalP > 0.f && typicalP < 1.f) llama_sampler_chain_add(smpl.get(), llama_sampler_init_typical(typicalP, 1));
        if (topP < 1.f) llama_sampler_chain_add(smpl.get(), llama_sampler_init_top_p(topP, 1));
        if (minP > 0.f) llama_sampler_chain_add(smpl.get(), llama_sampler_init_min_p(minP, 1));
        llama_sampler_chain_add(smpl.get(), llama_sampler_init_temp(temp));
        llama_sampler_chain_add(smpl.get(), llama_sampler_init_dist(rng_seed));
    }

    // Penalti repetisi juga harus "melihat" ekor prompt (bukan hanya token yang dihasilkan).
    // Hanya sampler penalti yang diberi tahu: memberi tahu chain utuh akan merusak state grammar.
    if (pen) {
        int from = std::max(0, (int)toks.size() - pen_window);
        for (int i = from; i < (int)toks.size(); i++) llama_sampler_accept(pen, toks[i]);
    }

    // Prefix cache: pakai ulang KV untuk awalan prompt yang sama dengan permintaan sebelumnya.
    size_t common = 0;
    while (common < H->cached.size() && common < toks.size() && H->cached[common] == toks[common]) common++;
    if (common >= toks.size()) common = toks.size() - 1;   // sisakan 1 token agar ada logits untuk sampling
    if (common == 0 || !neuron_kv_trim(H->ctx, (int)common)) {
        neuron_clear_kv(H->ctx);
        common = 0;
    }
    H->cached.resize(common);
    LOGI("prefill: %zu token, dipakai ulang dari cache: %zu", toks.size(), common);
    H->m_prompt = (int64_t)toks.size(); H->m_reused = (int64_t)common;
    const int64_t t_prefill0 = now_us();

    const int nbatch = std::max(1, H->n_batch);
    for (int i = (int)common; i < (int)toks.size(); i += nbatch) {
        int n = std::min(nbatch, (int)toks.size() - i);
        if (H->cancel) return;   // cached hanya berisi token yang sudah ter-decode: tetap konsisten
        if (llama_decode(H->ctx, llama_batch_get_one(toks.data() + i, n)) != 0) {
            neuron_clear_kv(H->ctx); H->cached.clear();
            throw_java(env, "[CONTEXT] llama_decode gagal saat memproses prompt (konteks/batch tidak cukup atau memori habis)"); return;
        }
        H->cached.insert(H->cached.end(), toks.begin() + i, toks.begin() + i + n);
    }

    H->m_prefill_us = now_us() - t_prefill0;
    jclass cls = env->GetObjectClass(cb);
    jmethodID mid = env->GetMethodID(cls, "onToken", "([B)Z");
    if (!mid) { env->ExceptionClear(); throw_java(env, "[NATIVE] Callback onToken tidak ditemukan (versi JNI tidak cocok dengan aplikasi)"); return; }
    int n_past = (int)toks.size();
    for (int i = 0; i < maxTokens && !H->cancel; i++) {
        if (n_past >= H->n_ctx - 1) {   // context penuh: geser (buang setengah riwayat setelah n_keep) atau berhenti
            if (!neuron_kv_can_shift(H->ctx) || n_past - n_keep < 2) break;
            int discard = (n_past - n_keep) / 2;
            neuron_kv_shift(H->ctx, n_keep, discard);
            if ((int)H->cached.size() >= n_keep + discard)
                H->cached.erase(H->cached.begin() + n_keep, H->cached.begin() + n_keep + discard);
            n_past -= discard;
            LOGI("context shift: buang %d token", discard);
        }
        llama_token t = llama_sampler_sample(smpl.get(), H->ctx, -1);   // sample() sudah memanggil accept()
        if (H->m_first_us == 0) H->m_first_us = now_us() - t_start;     // waktu sampai token pertama (TTFT)
        if (llama_vocab_is_eog(H->vocab, t)) break;

        std::string piece(256, '\0');
        int len = neuron_piece(H->vocab, t, piece.data(), (int)piece.size());
        if (len < 0) { piece.resize(-len); len = neuron_piece(H->vocab, t, piece.data(), (int)piece.size()); }
        piece.resize(std::max(len, 0));

        jbyteArray arr = string_to_bytes(env, piece.data(), (int)piece.size());
        jboolean cont = env->CallBooleanMethod(cb, mid, arr);
        env->DeleteLocalRef(arr);
        if (env->ExceptionCheck() || !cont) break;

        if (llama_decode(H->ctx, llama_batch_get_one(&t, 1)) != 0) {
            neuron_clear_kv(H->ctx); H->cached.clear();
            throw_java(env, "[CONTEXT] llama_decode gagal saat generate (konteks penuh atau memori habis)"); return;
        }
        H->cached.push_back(t);
        n_past++;
    }
}

// Metrik generate terakhir: [n_prompt, n_reused, prefill_us, ttft_us].
JNIEXPORT jlongArray JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeLastMetrics(JNIEnv* env, jobject, jlong h) {
    auto* H = reinterpret_cast<Handle*>(h);
    jlong v[4] = {0, 0, 0, 0};
    if (H) { v[0] = H->m_prompt; v[1] = H->m_reused; v[2] = H->m_prefill_us; v[3] = H->m_first_us; }
    jlongArray a = env->NewLongArray(4);
    env->SetLongArrayRegion(a, 0, 4, v);
    return a;
}

// Ganti jumlah thread tanpa memuat ulang model (dipakai auto-tune).
JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeSetThreads(JNIEnv* env, jobject, jlong h, jint n) {
    auto* H = reinterpret_cast<Handle*>(h);
    if (!H) { throw_java(env, "[MODEL] Model belum dimuat"); return; }
    H->threads = std::max(1, (int)n);
    llama_set_n_threads(H->ctx, H->threads, H->threads);
}

// Uji kecepatan ala llama-bench: proses [pp] token prompt lalu hasilkan [tg] token (greedy, tidak berhenti di EOS).
// Mengembalikan [pp_ms, tg_ms, pp_token, tg_token]. KV cache dibersihkan sebelum dan sesudahnya.
JNIEXPORT jdoubleArray JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeBench(JNIEnv* env, jobject, jlong h, jint pp, jint tg) {
    auto* H = reinterpret_cast<Handle*>(h);
    if (!H) { throw_java(env, "[MODEL] Model belum dimuat"); return nullptr; }
    H->cancel = false;
    const int n_tg = std::max(0, (int)tg);
    const int n_pp = std::max(1, std::min((int)pp, H->n_ctx - n_tg - 8));
    if (n_pp < 1) { throw_java(env, "[CONTEXT] contextLength terlalu kecil untuk uji ini"); return nullptr; }
    std::vector<llama_token> seed = tokenize(H->vocab, "The quick brown fox jumps over the lazy dog. Rubah coklat cepat melompati anjing malas. ", false);
    if (seed.empty()) { throw_java(env, "[MODEL] Gagal tokenisasi teks uji"); return nullptr; }
    std::vector<llama_token> toks((size_t)n_pp);
    for (int i = 0; i < n_pp; i++) toks[(size_t)i] = seed[(size_t)i % seed.size()];

    neuron_clear_kv(H->ctx); H->cached.clear();
    const int nbatch = std::max(1, H->n_batch);
    int done_pp = 0;
    const int64_t t0 = now_us();
    for (int i = 0; i < n_pp && !H->cancel; i += nbatch) {
        int n = std::min(nbatch, n_pp - i);
        if (llama_decode(H->ctx, llama_batch_get_one(toks.data() + i, n)) != 0) {
            neuron_clear_kv(H->ctx);
            throw_java(env, "[CONTEXT] llama_decode gagal saat uji prefill (memori habis?)"); return nullptr;
        }
        done_pp += n;
    }
    const int64_t t1 = now_us();

    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> smpl(
        llama_sampler_chain_init(llama_sampler_chain_default_params()), &llama_sampler_free);
    llama_sampler_chain_add(smpl.get(), llama_sampler_init_greedy());
    int done_tg = 0;
    for (int i = 0; i < n_tg && !H->cancel; i++) {
        llama_token t = llama_sampler_sample(smpl.get(), H->ctx, -1);
        if (llama_decode(H->ctx, llama_batch_get_one(&t, 1)) != 0) {
            neuron_clear_kv(H->ctx);
            throw_java(env, "[CONTEXT] llama_decode gagal saat uji generate (memori habis?)"); return nullptr;
        }
        done_tg++;
    }
    const int64_t t2 = now_us();
    neuron_clear_kv(H->ctx); H->cached.clear();   // jangan sisakan token uji sebagai prefix cache chat

    jdouble r[4] = {(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (jdouble)done_pp, (jdouble)done_tg};
    jdoubleArray a = env->NewDoubleArray(4);
    env->SetDoubleArrayRegion(a, 0, 4, r);
    return a;
}

JNIEXPORT jfloatArray JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeEmbed(
        JNIEnv* env, jobject, jlong h, jbyteArray jtext) {
    auto* H = reinterpret_cast<Handle*>(h);
    std::vector<llama_token> toks = tokenize(H->vocab, bytes_to_string(env, jtext), true);
    if (toks.empty()) { throw_java(env, "Teks kosong"); return nullptr; }
    if ((int)toks.size() > H->n_ctx) toks.resize(H->n_ctx);

    const int need = (int)toks.size();
    if (!H->ectx || H->ectx_cap < need) {
        if (H->ectx) { llama_free(H->ectx); H->ectx = nullptr; H->ectx_cap = 0; }
        const int cap = std::min(H->n_ctx, std::max(need, 512));   // kapasitas lebih besar dari teks pertama agar jarang dibuat ulang
        llama_context_params cp = llama_context_default_params();
        cp.n_ctx = (uint32_t)cap + 8;
        cp.n_batch = cp.n_ubatch = (uint32_t)cap;   // model embedding non-kausal: seluruh teks harus 1 ubatch
        cp.n_threads = cp.n_threads_batch = H->threads;
        cp.embeddings = true;
        H->ectx = llama_init_from_model(H->model, cp);
        if (!H->ectx) { throw_java(env, "[RAM] Gagal membuat context embedding"); return nullptr; }
        H->ectx_cap = cap;
    } else {
        llama_set_n_threads(H->ectx, H->threads, H->threads);
#ifdef NEURON_OLD_KV_API
        llama_kv_cache_clear(H->ectx);
#else
        if (auto* mem = llama_get_memory(H->ectx)) llama_memory_clear(mem, true);   // model tanpa KV: memori bisa null
#endif
    }
    llama_context* ectx = H->ectx;

    jfloatArray result = nullptr;
    if (llama_decode(ectx, llama_batch_get_one(toks.data(), (int)toks.size())) == 0) {
        const float* e = llama_get_embeddings_seq(ectx, 0);
        if (!e) e = llama_get_embeddings_ith(ectx, -1);   // model tanpa pooling: pakai token terakhir
        int d = llama_model_n_embd(H->model);
        if (e) {
            std::vector<float> v(e, e + d);
            double s = 0; for (float x : v) s += (double)x * x;
            float inv = s > 0 ? (float)(1.0 / std::sqrt(s)) : 1.f;
            for (float& x : v) x *= inv;
            result = env->NewFloatArray(d);
            env->SetFloatArrayRegion(result, 0, d, v.data());
        }
    }
    if (!result) throw_java(env, "[MODEL] Embedding gagal (model ini mungkin tidak mendukung embedding)");
    return result;
}

JNIEXPORT jstring JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeSystemInfo(JNIEnv* env, jobject) {
    std::call_once(g_init, [] { llama_log_set(llama_log_cb, nullptr); llama_backend_init(); });
    std::string s = llama_print_system_info();
#ifdef NEURON_HAS_VULKAN
    s += " | VULKAN=on";
#else
    s += " | VULKAN=off";
#endif
#ifdef NEURON_HAS_OPENCL
    s += " | OPENCL=on";
#else
    s += " | OPENCL=off";
#endif
    return env->NewStringUTF(s.c_str());
}

// Atur backend GPU/NPU untuk pemuatan model berikutnya. Nilai tak dikenal diperlakukan sebagai "auto".
JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeSetBackend(JNIEnv* env, jobject, jstring jpref) {
    std::string p = lower_str(jstr(env, jpref));
    if (p != "cpu" && p != "vulkan" && p != "opencl" && p != "hexagon") p = "auto";
    std::lock_guard<std::mutex> g(g_pref_mu);
    g_backend_pref = p;
}

// Daftar perangkat komputasi yang dikenali ggml di build ini: satu baris per perangkat,
// kolom dipisah tab: backend, nama, deskripsi, tipe (0 = CPU), memori bebas, memori total (byte).
JNIEXPORT jstring JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeBackendInfo(JNIEnv* env, jobject) {
    std::call_once(g_init, [] { llama_log_set(llama_log_cb, nullptr); llama_backend_init(); });
    std::string out;
    for (size_t i = 0; i < ggml_backend_dev_count(); i++) {
        ggml_backend_dev_t d = ggml_backend_dev_get(i);
        size_t freeB = 0, totalB = 0;
        ggml_backend_dev_memory(d, &freeB, &totalB);
        if (!out.empty()) out += '\n';
        out += dev_reg_name(d) + '\t' + clean_str(ggml_backend_dev_name(d)) + '\t' + clean_str(ggml_backend_dev_description(d)) + '\t'
             + std::to_string((int)ggml_backend_dev_type(d)) + '\t' + std::to_string(freeB) + '\t' + std::to_string(totalB);
    }
    return env->NewStringUTF(out.c_str());
}

// Tokenisasi teks bebas terhadap kosakata berkas GGUF (tanpa memuat bobot).
// ids: buffer (kapasitas+1). Diisi id token sebanyak min(total, kapasitas); elemen terakhir = total token sebenarnya.
// Mengembalikan byte potongan teks tiap token (bisa potongan UTF-8 parsial untuk token byte-fallback).
JNIEXPORT jobjectArray JNICALL Java_com_neuron_engine_NativeTokenizer_nativeTokenizeFile(
        JNIEnv* env, jobject, jstring jpath, jbyteArray jtext, jboolean addSpecial, jboolean parseSpecial, jintArray jids) {
    std::call_once(g_init, [] { llama_log_set(llama_log_cb, nullptr); llama_backend_init(); });
    if (!jids || env->GetArrayLength(jids) < 2) { throw_java(env, "Buffer ID token terlalu kecil"); return nullptr; }
    const jsize cap = env->GetArrayLength(jids) - 1;
    std::string path = jstr(env, jpath);
    std::string text = bytes_to_string(env, jtext);

    std::lock_guard<std::mutex> g(g_vocab.mu);
    if (!g_vocab.model || g_vocab.path != path) {
        if (g_vocab.model) { llama_model_free(g_vocab.model); g_vocab.model = nullptr; g_vocab.path.clear(); }
        llama_model_params mp = llama_model_default_params();
        mp.vocab_only = true;
        mp.n_gpu_layers = 0;
        llama_model* m = llama_model_load_from_file(path.c_str(), mp);
        if (!m) { throw_java(env, "[MODEL] Kosakata model tidak bisa dibaca (arsitektur tidak didukung versi llama.cpp ini atau file rusak): " + path); return nullptr; }
        g_vocab.model = m;
        g_vocab.path = path;
    }
    const llama_vocab* v = llama_model_get_vocab(g_vocab.model);
    std::vector<llama_token> toks = [&] {
        int n = -llama_tokenize(v, text.c_str(), (int)text.size(), nullptr, 0, addSpecial, parseSpecial);
        std::vector<llama_token> t(std::max(n, 0));
        if (n <= 0) return t;
        int r = llama_tokenize(v, text.c_str(), (int)text.size(), t.data(), (int)t.size(), addSpecial, parseSpecial);
        if (r < 0) t.clear(); else t.resize(r);
        return t;
    }();

    const int total = (int)toks.size();
    const int shown = std::min<int>(total, cap);
    std::vector<jint> idbuf((size_t)cap + 1, 0);
    jclass byteArr = env->FindClass("[B");
    jobjectArray out = env->NewObjectArray(shown, byteArr, nullptr);
    for (int i = 0; i < shown; i++) {
        idbuf[i] = (jint)toks[i];
        char buf[128];
        int len = neuron_piece(v, toks[i], buf, (int)sizeof(buf));
        jbyteArray piece;
        if (len >= 0) {
            piece = string_to_bytes(env, buf, len);
        } else {
            std::string big((size_t)(-len), '\0');
            int len2 = neuron_piece(v, toks[i], big.data(), (int)big.size());
            piece = string_to_bytes(env, big.data(), std::max(len2, 0));
        }
        env->SetObjectArrayElement(out, i, piece);
        env->DeleteLocalRef(piece);
    }
    idbuf[cap] = total;
    env->SetIntArrayRegion(jids, 0, cap + 1, idbuf.data());
    return out;
}

JNIEXPORT void JNICALL Java_com_neuron_engine_NativeTokenizer_nativeReleaseVocab(JNIEnv*, jobject) {
    std::lock_guard<std::mutex> g(g_vocab.mu);
    if (g_vocab.model) { llama_model_free(g_vocab.model); g_vocab.model = nullptr; }
    g_vocab.path.clear();
}

JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeCancel(JNIEnv*, jobject, jlong h) {
    if (h) reinterpret_cast<Handle*>(h)->cancel = true;
}

JNIEXPORT void JNICALL Java_com_neuron_engine_LlamaCppEngine_nativeFree(JNIEnv*, jobject, jlong h) {
    auto* H = reinterpret_cast<Handle*>(h);
    if (!H) return;
    if (H->ectx) llama_free(H->ectx);
    llama_free(H->ctx);
    llama_model_free(H->model);
    delete H;
}

}  // extern "C"
