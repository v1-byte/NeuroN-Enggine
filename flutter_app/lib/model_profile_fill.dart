import 'dart:convert';

import 'weight_ops_page.dart' show ggufFileTypeName;

/// Berkas Workspace yang bisa diisi dari header model GGUF lokal yang aktif.
/// Berkas lain tidak punya padanan di header GGUF, jadi tombol "Isi dari model lokal" nonaktif di sana.
const fillableFromModel = <String>{
  'model/config.json',
  'model/chat_template.jinja',
  'model/quantization.json',
  'model/generation_config.json',
  'tokenizer/tokenizer.json',
  'chat/params.json',
};

bool canFillFromModel(String? path) => path != null && fillableFromModel.contains(path);

/// [text] null = tidak ada perubahan; [message] selalu berisi penjelasan singkat untuk pengguna.
class FillResult {
  const FillResult(this.text, this.message);
  final String? text;
  final String message;
}

const _indent = JsonEncoder.withIndent('    ');

int? _asInt(dynamic v) => v is num ? v.toInt() : null;

double? _asDouble(dynamic v) => v is num ? v.toDouble() : null;

String? _asText(dynamic v) => v is String && v.isNotEmpty ? v : null;

/// Isi [path] dari [profile] (hasil `Bridge.localModelProfile`). [current] = teks berkas sekarang di editor.
/// Hanya field yang benar-benar ada di header GGUF yang ditulis; field lain di berkas tetap utuh.
FillResult fillFromProfile(String path, String current, Map<String, dynamic> profile) {
  final name = '${profile['name'] ?? 'model'}';
  switch (path) {
    case 'model/chat_template.jinja': {
      final template = profile['chatTemplate'];
      if (template is! String || template.trim().isEmpty) {
        return FillResult(null, '$name tidak punya tokenizer.chat_template di headernya.');
      }
      if (template == current) return const FillResult(null, 'Template chat sudah sama dengan model.');
      return FillResult(template, 'Template chat diisi dari $name. Tekan Simpan untuk menyimpan.');
    }

    case 'model/config.json': {
      final base = _decodeObject(current);
      if (base == null) return const FillResult(null, 'config.json sekarang bukan JSON objek yang valid. Rapikan atau kosongkan dulu.');
      final fields = <String, dynamic>{
        'model_type': profile['architecture'],
        'max_position_embeddings': _asInt(profile['contextLength']),
        'hidden_size': _asInt(profile['embeddingLength']),
        'num_hidden_layers': _asInt(profile['blockCount']),
        'intermediate_size': _asInt(profile['feedForwardLength']),
        'num_attention_heads': _asInt(profile['headCount']),
        'num_key_value_heads': _asInt(profile['headCountKv']),
        'vocab_size': _asInt(profile['vocabSize']),
        'head_dim': _asInt(profile['keyLength']),
        'rms_norm_eps': _asDouble(profile['rmsNormEps']),
        'rope_theta': _asDouble(profile['ropeFreqBase']),
        'sliding_window': _asInt(profile['slidingWindow']),
        'num_local_experts': _asInt(profile['expertCount']),
        'num_experts_per_tok': _asInt(profile['expertUsedCount']),
        'bos_token_id': _asInt(profile['bosTokenId']),
        'eos_token_id': _asInt(profile['eosTokenId']),
        'pad_token_id': _asInt(profile['padTokenId']),
      }..removeWhere((_, v) => v == null || (v is String && v.isEmpty));
      if (fields.isEmpty) return FillResult(null, 'Header $name tidak memuat dimensi model yang dikenali.');
      final next = {...base, ...fields};
      final text = '${_indent.convert(next)}\n';
      if (_sameJson(base, next)) return const FillResult(null, 'config.json sudah sesuai dengan model.');
      return FillResult(text, 'config.json diisi dari $name (${fields.length} field). Tekan Simpan untuk menyimpan.');
    }

    case 'model/quantization.json': {
      final base = _decodeObject(current);
      if (base == null) return const FillResult(null, 'quantization.json sekarang bukan JSON objek yang valid. Rapikan atau kosongkan dulu.');
      final quant = ggufFileTypeName(_asInt(profile['fileType']));
      final next = <String, dynamic>{
        ...base,
        'modelPath': profile['path'],
        'format': base['format'] ?? 'GGUF',
        if (quant != null && !quant.startsWith('tipe ')) 'quantization': quant,
      };
      if (_sameJson(base, next)) return const FillResult(null, 'quantization.json sudah sesuai dengan model.');
      return FillResult('${_indent.convert(next)}\n', 'quantization.json diisi dari $name${quant == null ? '' : ' ($quant)'}. Tekan Simpan untuk menyimpan.');
    }

    case 'model/generation_config.json': {
      final base = _decodeObject(current);
      if (base == null) return const FillResult(null, 'generation_config.json sekarang bukan JSON objek yang valid. Rapikan atau kosongkan dulu.');
      final fields = <String, dynamic>{
        'bos_token_id': _asInt(profile['bosTokenId']),
        'eos_token_id': _asInt(profile['eosTokenId']),
        'pad_token_id': _asInt(profile['padTokenId']),
      }..removeWhere((_, v) => v == null);
      if (fields.isEmpty) return FillResult(null, 'Header $name tidak memuat id token BOS/EOS/PAD.');
      final next = {...base, ...fields};
      if (_sameJson(base, next)) return const FillResult(null, 'generation_config.json sudah sesuai dengan model.');
      return FillResult('${_indent.convert(next)}\n', 'generation_config.json diisi dari $name (${fields.length} field). Tekan Simpan untuk menyimpan.');
    }

    case 'tokenizer/tokenizer.json': {
      final base = _decodeObject(current);
      if (base == null) return const FillResult(null, 'tokenizer.json sekarang bukan JSON objek yang valid. Rapikan atau kosongkan dulu.');
      final tokens = <String, String>{
        if (_asText(profile['bosToken']) != null) 'bos': profile['bosToken'] as String,
        if (_asText(profile['eosToken']) != null) 'eos': profile['eosToken'] as String,
        if (_asText(profile['padToken']) != null) 'pad': profile['padToken'] as String,
        if (_asText(profile['unkToken']) != null) 'unk': profile['unkToken'] as String,
      };
      if (tokens.isEmpty) return FillResult(null, 'Header $name tidak memuat token khusus yang bisa dibaca.');
      final oldSpecial = base['special'] is Map ? Map<String, dynamic>.from(base['special'] as Map) : <String, dynamic>{};
      final next = {...base, 'special': {...oldSpecial, ...tokens}};
      if (_sameJson(base, next)) return const FillResult(null, 'tokenizer.json sudah sesuai dengan model.');
      return FillResult('${_indent.convert(next)}\n', 'Token khusus (${tokens.keys.join(', ')}) diisi dari $name. Tekan Simpan untuk menyimpan.');
    }

    case 'chat/params.json': {
      final base = _decodeObject(current);
      if (base == null) return const FillResult(null, 'params.json sekarang bukan JSON objek yang valid. Rapikan atau kosongkan dulu.');
      final modelCtx = _asInt(profile['contextLength']);
      if (modelCtx == null || modelCtx < 128) return FillResult(null, 'Header $name tidak memuat panjang konteks yang bisa dipakai.');
      final currentCtx = _asInt(base['contextLength']);
      if (currentCtx != null && currentCtx <= modelCtx) {
        return FillResult(null, 'contextLength ($currentCtx) sudah dalam batas konteks model ($modelCtx).');
      }
      final next = {...base, 'contextLength': modelCtx};
      return FillResult('${_indent.convert(next)}\n', 'contextLength diturunkan ke $modelCtx, batas konteks $name. Tekan Simpan untuk menyimpan.');
    }
  }
  return const FillResult(null, 'Berkas ini tidak bisa diisi dari model lokal.');
}

Map<String, dynamic>? _decodeObject(String text) {
  try {
    final decoded = jsonDecode(text.trim().isEmpty ? '{}' : text);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

bool _sameJson(Map<String, dynamic> a, Map<String, dynamic> b) => jsonEncode(a) == jsonEncode(b);

/// Baris ringkas untuk dialog "Baca model lokal (rinci)": pasangan (label, nilai). Hanya field yang benar-benar
/// ada di [profile] yang ditampilkan; tidak ada nilai tebakan.
List<(String, String)> describeProfile(Map<String, dynamic> profile) {
  final rows = <(String, String)>[];
  void add(String label, Object? value, {String suffix = ''}) {
    if (value == null) return;
    final text = '$value'.trim();
    if (text.isEmpty) return;
    rows.add((label, '$text$suffix'));
  }

  String fmt(num n) {
    final s = n.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
      b.write(s[i]);
    }
    return b.toString();
  }

  String bytes(num n) => n >= 1e9 ? '${(n / 1e9).toStringAsFixed(2)} GB' : '${(n / 1e6).toStringAsFixed(0)} MB';
  String token(String idKey, String textKey) {
    final id = _asInt(profile[idKey]);
    final t = _asText(profile[textKey]);
    if (id == null && t == null) return '';
    return [if (t != null) t, if (id != null) '(id $id)'].join(' ');
  }

  add('File', profile['name']);
  final size = _asInt(profile['size']);
  if (size != null) add('Ukuran berkas', bytes(size));
  add('Nama model', profile['modelName']);
  add('Arsitektur', profile['architecture']);
  add('Ukuran', profile['sizeLabel']);
  add('Model dasar', profile['baseModel']);
  add('Fine-tune', profile['finetune']);
  add('Penulis', profile['author']);
  add('Lisensi', profile['license']);
  add('Dikuantisasi oleh', profile['quantizedBy']);
  add('Kuantisasi', profile['fileTypeName']);
  final params = _asInt(profile['params']);
  if (params != null) add('Parameter', fmt(params));
  add('Layer', profile['blockCount']);
  add('Panjang konteks', _asInt(profile['contextLength']) == null ? null : fmt(_asInt(profile['contextLength'])!));
  add('Dimensi embedding', profile['embeddingLength']);
  add('Feed-forward', profile['feedForwardLength']);
  add('Head attention', profile['headCount']);
  add('Head KV', profile['headCountKv']);
  add('Dimensi key/value', profile['keyLength']);
  add('Jendela geser', profile['slidingWindow']);
  add('RoPE dimensi', profile['ropeDimensionCount']);
  add('RoPE freq base', profile['ropeFreqBase']);
  add('RoPE scaling', [
    if (_asText(profile['ropeScalingType']) != null) profile['ropeScalingType'],
    if (_asDouble(profile['ropeScalingFactor']) != null) 'x${profile['ropeScalingFactor']}',
  ].join(' '));
  add('RMS norm eps', profile['rmsNormEps']);
  if (_asInt(profile['expertCount']) != null) {
    add('Expert (MoE)', '${profile['expertCount']}${_asInt(profile['expertUsedCount']) == null ? '' : ', aktif ${profile['expertUsedCount']}'}');
  }
  final vocab = _asInt(profile['vocabSize']);
  if (vocab != null) add('Ukuran vocab', fmt(vocab));
  add('Tokenizer', [
    if (_asText(profile['tokenizerModel']) != null) profile['tokenizerModel'],
    if (_asText(profile['tokenizerPre']) != null) '/ ${profile['tokenizerPre']}',
  ].join(' '));
  add('BOS', token('bosTokenId', 'bosToken'));
  add('EOS', token('eosTokenId', 'eosToken'));
  add('PAD', token('padTokenId', 'padToken'));
  add('UNK', token('unkTokenId', 'unkToken'));
  if (profile['addBos'] is bool) add('Tambah BOS otomatis', profile['addBos'] == true ? 'ya' : 'tidak');
  if (profile['addEos'] is bool) add('Tambah EOS otomatis', profile['addEos'] == true ? 'ya' : 'tidak');
  final template = _asText(profile['chatTemplate']);
  add('Template chat', template == null ? 'tidak ada di header' : '${template.length} karakter');
  add('Tensor', profile['tensorCount']);
  add('Key metadata', profile['metadataKeys']);
  final byType = profile['byType'];
  if (byType is List && byType.isNotEmpty) {
    add('Tipe tensor', byType.whereType<Map>().map((t) => '${t['type']} ×${t['count']}').join(', '));
  }
  final issues = profile['issues'];
  if (issues is List && issues.isNotEmpty) {
    add('Masalah integritas', issues.join('; '));
  } else if (profile['tensorCount'] != null) {
    add('Integritas', 'tabel tensor dan data lengkap');
  }
  return rows;
}
