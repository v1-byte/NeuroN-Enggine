package com.neuron.model
import kotlinx.serialization.Serializable

/** 1. Parameter Chat -> file virtual: chat/params.json */
@Serializable
data class ChatParams(
    val systemPrompt: String = "You are a helpful assistant.",
    val temperature: Float = 0.8f,
    val topP: Float = 0.95f,
    val topK: Int = 40,
    val minP: Float = 0.05f,
    val repeatPenalty: Float = 1.1f,
    val presencePenalty: Float = 0f,
    val frequencyPenalty: Float = 0f,
    val maxTokens: Int = 512,
    val seed: Long = -1,
    val stopSequences: List<String> = emptyList(),
    val contextLength: Int = 4096,
    /** Typical sampling (1 = nonaktif). */
    val typicalP: Float = 1f,
    /** Mirostat: 0 = mati, 1 = v1, 2 = v2. Bila aktif, topK/topP/minP diabaikan (mirostat memilih token sendiri). */
    val mirostat: Int = 0,
    val mirostatTau: Float = 5f,
    val mirostatEta: Float = 0.1f,
    /** Jendela penalti repetisi dalam token: 0 = matikan penalti, -1 = seluruh konteks. */
    val penaltyLastN: Int = 64,
    /** Paksa keluaran berupa JSON valid (grammar JSON bawaan). Diabaikan bila [grammar] terisi. */
    val jsonMode: Boolean = false,
    /** Grammar GBNF khusus (aturan awal harus bernama `root`). Kosong = tanpa grammar. Menang atas [jsonMode]. */
    val grammar: String = "",
)
