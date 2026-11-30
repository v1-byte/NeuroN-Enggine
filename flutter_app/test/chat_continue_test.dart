import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/chat_pane.dart';

void main() {
  group('joinContinuation', () {
    test('akhir kalimat bertemu huruf diberi spasi', () {
      expect(joinContinuation('Halo.', 'Apa kabar'), 'Halo. Apa kabar');
    });
    test('tengah kata dirapatkan', () {
      expect(joinContinuation('Pemrogra', 'man itu'), 'Pemrograman itu');
    });
    test('spasi yang sudah ada tidak digandakan', () {
      expect(joinContinuation('Halo ', 'dunia'), 'Halo dunia');
      expect(joinContinuation('Halo', ' dunia'), 'Halo dunia');
      expect(joinContinuation('Baris\n', 'berikut'), 'Baris\nberikut');
    });
    test('kosong tidak mengubah apa pun', () {
      expect(joinContinuation('', 'abc'), 'abc');
      expect(joinContinuation('abc', ''), 'abc');
    });
  });

  group('canContinueLine', () {
    test('jawaban dihentikan atau terpotong bisa disambung', () {
      expect(canContinueLine(const ChatLine('assistant', 'teks\n\n[dihentikan]')), isTrue);
      expect(canContinueLine(const ChatLine('assistant', 'teks', cut: true)), isTrue);
    });
    test('jawaban tuntas, kosong, atau bukan asisten tidak bisa', () {
      expect(canContinueLine(const ChatLine('assistant', 'teks')), isFalse);
      expect(canContinueLine(const ChatLine('assistant', '  ', cut: true)), isFalse);
      expect(canContinueLine(const ChatLine('user', 'x', cut: true)), isFalse);
    });
    test('stripStopMarker hanya membuang penanda di ujung', () {
      expect(stripStopMarker('abc$kStoppedMarker'), 'abc');
      expect(stripStopMarker('abc'), 'abc');
    });
  });

  testWidgets('tombol Lanjutkan hanya pada jawaban terakhir yang terpotong', (tester) async {
    int? tapped;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatPane(
          lines: const [ChatLine('user', 'tanya'), ChatLine('assistant', 'jawaban panjang', cut: true)],
          streaming: false,
          input: TextEditingController(),
          onSend: () {},
          onStop: () {},
          hint: 'hint',
          onContinue: (i) => tapped = i,
        ),
      ),
    ));
    expect(find.text('Lanjutkan'), findsOneWidget);
    await tester.tap(find.text('Lanjutkan'));
    expect(tapped, 1);
  });

  testWidgets('tanpa penanda terpotong, Lanjutkan tidak tampil', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatPane(
          lines: const [ChatLine('user', 'tanya'), ChatLine('assistant', 'selesai')],
          streaming: false,
          input: TextEditingController(),
          onSend: () {},
          onStop: () {},
          hint: 'hint',
          onContinue: (_) {},
        ),
      ),
    ));
    expect(find.text('Lanjutkan'), findsNothing);
  });
}
