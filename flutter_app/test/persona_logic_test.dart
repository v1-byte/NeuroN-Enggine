import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/persona_logic.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('persona bawaan valid, id unik, dan hanya Asisten umum yang tidak mengubah apa pun', () {
    final ids = kBuiltinPersonas.map((p) => p.id).toSet();
    expect(ids.length, kBuiltinPersonas.length);
    for (final p in kBuiltinPersonas) {
      expect(validatePersona(p), isNull, reason: p.name);
      expect(p.builtin, isTrue);
    }
    expect(kBuiltinPersonas.first.isDefault, isTrue);
    expect(personaToChatArg(kBuiltinPersonas.first), isNull);
    expect(personaToChatArg(null), isNull);
    expect(personaToChatArg(kBuiltinPersonas.firstWhere((p) => p.id == 'coder'))!['prompt'], isNotEmpty);
  });

  test('validatePersona menolak nama kosong/panjang, instruksi terlalu panjang, dan suhu di luar 0..2', () {
    expect(validatePersona(const Persona(id: 'a', name: '  ')), isNotNull);
    expect(validatePersona(Persona(id: 'a', name: 'x' * (kPersonaNameMax + 1))), isNotNull);
    expect(validatePersona(Persona(id: 'a', name: 'ok', prompt: 'x' * (kPersonaPromptMax + 1))), isNotNull);
    expect(validatePersona(const Persona(id: 'a', name: 'ok', temperature: 2.5)), isNotNull);
    expect(validatePersona(const Persona(id: 'a', name: 'ok', temperature: -0.1)), isNotNull);
    expect(validatePersona(const Persona(id: 'a', name: 'ok', temperature: 0)), isNull);
  });

  test('personaToChatArg memangkas spasi, memuat suhu, dan membatasi panjang', () {
    final a = personaToChatArg(const Persona(id: 'a', name: 'n', prompt: '  Halo  ', temperature: 0.3))!;
    expect(a['prompt'], 'Halo');
    expect(a['temperature'], 0.3);
    final onlyTemp = personaToChatArg(const Persona(id: 'a', name: 'n', temperature: 0.9))!;
    expect(onlyTemp['prompt'], '');
    expect(personaToChatArg(const Persona(id: 'a', name: 'n', prompt: '   ')), isNull);
    final long = personaToChatArg(Persona(id: 'a', name: 'n', prompt: 'x' * 5000))!;
    expect((long['prompt'] as String).length, kPersonaPromptMax);
  });

  test('resolvePersona jatuh ke Asisten umum bila id tidak ada; persona buatan ditemukan', () {
    const mine = Persona(id: 'u1', name: 'Koki', prompt: 'p');
    expect(resolvePersona('u1', const [mine]).name, 'Koki');
    expect(resolvePersona('hilang', const [mine]).isDefault, isTrue);
    expect(resolvePersona(null, const []).isDefault, isTrue);
    expect(resolvePersona('tutor', const []).name, 'Tutor sabar');
  });

  test('ekspor/impor JSON: bulat, ID baru, dan menolak data yang salah', () {
    const src = Persona(id: 'asal', name: 'Koki', emoji: '🍳', prompt: 'Kamu koki.', temperature: 0.6);
    final json = personaToShareJson(src);
    expect(json, isNot(contains('"id"')));
    final back = personaFromShareJson(json);
    expect(back.name, 'Koki');
    expect(back.emoji, '🍳');
    expect(back.prompt, 'Kamu koki.');
    expect(back.temperature, 0.6);
    expect(back.id, isNot('asal'));
    expect(back.builtin, isFalse);

    expect(() => personaFromShareJson('bukan json'), throwsFormatException);
    expect(() => personaFromShareJson('{"name":"x"}'), throwsFormatException); // tanpa schema
    expect(() => personaFromShareJson('[1,2]'), throwsFormatException);
    expect(() => personaFromShareJson('{"schema":"neuron-persona/1","name":""}'), throwsFormatException);
    expect(() => personaFromShareJson('{"schema":"neuron-persona/1","name":"a","temperature":9}'), throwsFormatException);
  });

  test('duplicatePersona membuat salinan buatan pengguna (bukan bawaan) dengan id baru', () {
    final d = duplicatePersona(kBuiltinPersonas[1]);
    expect(d.builtin, isFalse);
    expect(d.id, isNot(kBuiltinPersonas[1].id));
    expect(d.prompt, kBuiltinPersonas[1].prompt);
    expect(validatePersona(d), isNull);
    expect(newPersonaId(), isNot(newPersonaId()));
  });

  test('upsert mengganti id yang sama, menambah yang baru, dan menolak lewat batas', () {
    const a = Persona(id: 'a', name: 'A');
    var list = upsertPersona(const [], a);
    list = upsertPersona(list, a.copyWith(name: 'A2'));
    expect(list.length, 1);
    expect(list.first.name, 'A2');
    final full = List.generate(kPersonaMax, (i) => Persona(id: 'p$i', name: 'P$i'));
    expect(() => upsertPersona(full, const Persona(id: 'baru', name: 'B')), throwsFormatException);
    expect(upsertPersona(full, full.first.copyWith(name: 'ubah')).length, kPersonaMax); // edit tetap boleh
    expect(removePersona(list, 'a'), isEmpty);
  });

  test('simpan/muat; data rusak atau entri tidak valid diabaikan tanpa melempar', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await loadCustomPersonas(), isEmpty);
    await saveCustomPersonas(const [Persona(id: 'u1', name: 'Koki', prompt: 'p', temperature: 0.5)]);
    final back = await loadCustomPersonas();
    expect(back.single.name, 'Koki');
    expect(back.single.temperature, 0.5);
    await saveActivePersonaId('u1');
    expect(await loadActivePersonaId(), 'u1');

    SharedPreferences.setMockInitialValues({'personas_v1': '{rusak'});
    expect(await loadCustomPersonas(), isEmpty);
    SharedPreferences.setMockInitialValues({'personas_v1': '[{"id":"x","name":""},{"id":"y","name":"Sah"}]'});
    final filtered = await loadCustomPersonas();
    expect(filtered.map((p) => p.name), ['Sah']);
  });
}
