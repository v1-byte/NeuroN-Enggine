import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/template_preview.dart';

void main() {
  test('showWhitespace menandai baris baru dan tab', () {
    expect(showWhitespace('a\nb\tc'), 'a⏎\nb→c');
    expect(showWhitespace(''), '');
  });

  testWidgets('panel menampilkan hasil render dan galat template', (tester) async {
    final calls = <String>[];
    Future<Map<String, dynamic>> fake(String src, String sys, String scen, bool gen) async {
      calls.add('$scen:$gen');
      return src == 'rusak' ? {'ok': false, 'error': 'sintaks salah'} : {'ok': true, 'text': 'HASIL<$sys>'};
    }

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TemplatePreviewPanel(source: 'ok', renderer: fake, debounce: Duration.zero))));
    await tester.pumpAndSettle();
    expect(find.textContaining('HASIL<Kamu asisten yang membantu.>'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TemplatePreviewPanel(source: 'rusak', renderer: fake, debounce: Duration.zero))));
    await tester.pumpAndSettle();
    expect(find.text('sintaks salah'), findsOneWidget);

    await tester.tap(find.text('Beberapa giliran'));
    await tester.pumpAndSettle();
    expect(calls.last, 'multi:true');
  });
}
