import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/bridge.dart';
import 'package:neuron_engine/copilot_logic.dart';
import 'package:neuron_engine/copilot_page.dart';
import 'package:neuron_engine/theme.dart';

const _path = 'chat/params.json';
const _old = '{\n  "maxTokens": 512\n}';
const _new = '{\n  "maxTokens": 128\n}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('neuron/project');
  final calls = <MethodCall>[];
  var baselinePassed = <bool>[false, true];
  var afterPassed = <bool>[true, true];
  var undoFails = false;
  var projectChanged = 0;

  List<Map<String, dynamic>> cases(List<bool> passed) => [
        for (var i = 0; i < passed.length; i++)
          {'name': i == 0 ? 'singkat' : 'sapa', 'output': 'jawaban $i', 'passed': passed[i], 'missing': <String>[], 'forbidden': <String>[]},
      ];

  setUp(() {
    calls.clear();
    baselinePassed = [false, true];
    afterPassed = [true, true];
    undoFails = false;
    projectChanged = 0;
    CopilotSession.history.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final a = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : <String, dynamic>{};
      switch (call.method) {
        case 'copilotSuggest':
          return {
            'reason': 'Jawaban terlalu panjang',
            'changes': [
              {'path': _path, 'oldText': _old, 'newText': _new, 'error': null, 'reason': 'perpendek jawaban'},
              {'path': 'eval/cases.json', 'oldText': '{}', 'newText': null, 'error': 'file ini tidak boleh diubah Copilot', 'reason': ''},
            ],
          };
        case 'copilotEval':
          final preview = (a['path'] as String? ?? '').isNotEmpty && a['newText'] != null;
          return {'preview': preview, 'ms': 0, 'cases': cases(preview ? afterPassed : baselinePassed)};
        case 'copilotApply':
          return {'ok': true, 'path': a['path'], 'appliedText': a['newText']};
        case 'copilotUndo':
          if (undoFails) {
            throw PlatformException(code: 'PROJECT_ERROR', message: 'file $_path sudah diubah lagi setelah patch diterima; batalkan manual di editor');
          }
          return {'ok': true, 'path': a['path'], 'restoredText': a['restoreText']};
        default:
          throw MissingPluginException('Unexpected method ${call.method}');
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('bridge meneruskan argumen apply, undo, dan eval', () async {
    final applied = await Bridge.copilotApply(_path, _old, _new);
    expect(applied['appliedText'], _new);
    await Bridge.copilotUndo(_path, _new, _old);
    final undo = Map<String, dynamic>.from(calls.last.arguments as Map);
    expect(calls.last.method, 'copilotUndo');
    expect(undo['appliedText'], _new);
    expect(undo['restoreText'], _old);
    await Bridge.copilotEval();
    expect(calls.last.method, 'copilotEval');
    expect((calls.last.arguments as Map)['newText'], isNull);
    await Bridge.copilotEval(path: _path, oldText: _old, newText: _new);
    expect((calls.last.arguments as Map)['newText'], _new);
  });

  Future<void> pump(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(800, 4000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      theme: neuronTheme(),
      home: Scaffold(body: SingleChildScrollView(child: CopilotPage(onLog: (_, __) {}, onProjectChanged: () => projectChanged++))),
    ));
    await t.pumpAndSettle();
  }

  Future<void> suggest(WidgetTester t) async {
    await t.enterText(find.byType(TextField).first, 'Jawaban terlalu panjang');
    await t.tap(find.byKey(const ValueKey('copilot-suggest')));
    await t.pumpAndSettle();
  }

  Future<void> review(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('copilot-review-$_path')));
    await t.pumpAndSettle();
  }

  VoidCallback? onPressed(WidgetTester t, String key) {
    final w = t.widget(find.byKey(ValueKey(key)));
    if (w is FilledButton) return w.onPressed;
    if (w is OutlinedButton) return w.onPressed;
    if (w is TextButton) return w.onPressed;
    fail('Bukan tombol: $key');
  }

  testWidgets('saran tampil sebagai diff berwarna; patch terlarang tidak punya tombol terapkan', (t) async {
    await pump(t);
    await suggest(t);
    expect(find.text(_path), findsOneWidget);
    expect(find.text('Alasan: perpendek jawaban'), findsOneWidget);
    expect(find.text('+1'), findsWidgets);
    expect(find.text('\u22121'), findsWidgets);
    expect(find.byKey(const ValueKey('diff-row-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('diff-row-del')), findsOneWidget);
    expect(find.text('file ini tidak boleh diubah Copilot'), findsOneWidget);
    expect(find.byKey(const ValueKey('copilot-apply-eval/cases.json')), findsNothing);
  });

  testWidgets('Terapkan terkunci sampai diff ditinjau', (t) async {
    await pump(t);
    await suggest(t);
    expect(onPressed(t, 'copilot-apply-$_path'), isNull);
    expect(onPressed(t, 'copilot-apply-reviewed'), isNull);
    await review(t);
    expect(onPressed(t, 'copilot-apply-$_path'), isNotNull);
    expect(onPressed(t, 'copilot-apply-reviewed'), isNotNull);
    expect(find.text('Terapkan yang ditinjau (1)'), findsOneWidget);
  });

  testWidgets('Uji usulan menjalankan eval sebelum lalu sesudah tanpa menyimpan, dan menampilkan perbandingan', (t) async {
    await pump(t);
    await suggest(t);
    await t.tap(find.byKey(const ValueKey('copilot-test-$_path')));
    await t.pumpAndSettle();
    final evals = calls.where((c) => c.method == 'copilotEval').toList();
    expect(evals.length, 2);
    expect((evals[0].arguments as Map)['newText'], isNull);
    expect((evals[1].arguments as Map)['path'], _path);
    expect((evals[1].arguments as Map)['newText'], _new);
    expect(calls.any((c) => c.method == 'copilotApply'), isFalse);
    expect(find.text('1 membaik · 1 tetap lulus (dari 2 kasus)'), findsOneWidget);
    expect(find.textContaining('Lulus 1 dari 2 kasus'), findsOneWidget);
  });

  testWidgets('menerapkan patch mencatat riwayat, memanggil callback, lalu bisa dibatalkan', (t) async {
    await pump(t);
    await suggest(t);
    await review(t);
    await t.tap(find.byKey(const ValueKey('copilot-apply-$_path')));
    await t.pumpAndSettle();
    final apply = calls.singleWhere((c) => c.method == 'copilotApply').arguments as Map;
    expect(apply['path'], _path);
    expect(apply['oldText'], _old);
    expect(apply['newText'], _new);
    expect(projectChanged, 1);
    expect(CopilotSession.history.length, 1);
    expect(CopilotSession.history.last!.appliedText, _new);
    expect(find.byKey(const ValueKey('copilot-change-$_path')), findsNothing);
    expect(find.text('Riwayat patch (batalkan)'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('copilot-undo-last')));
    await t.pumpAndSettle();
    final undo = calls.singleWhere((c) => c.method == 'copilotUndo').arguments as Map;
    expect(undo['path'], _path);
    expect(undo['appliedText'], _new);
    expect(undo['restoreText'], _old);
    expect(CopilotSession.history.canUndo, isFalse);
    expect(projectChanged, 2);
    expect(find.text('Riwayat patch (batalkan)'), findsNothing);
  });

  testWidgets('eval memburuk meminta konfirmasi; Batal tidak menerapkan', (t) async {
    afterPassed = [false, false];
    await pump(t);
    await suggest(t);
    await t.tap(find.byKey(const ValueKey('copilot-test-$_path')));
    await t.pumpAndSettle();
    expect(find.textContaining('1 memburuk'), findsWidgets);
    await review(t);
    await t.tap(find.byKey(const ValueKey('copilot-apply-$_path')));
    await t.pumpAndSettle();
    expect(find.text('Ada 1 kasus yang memburuk'), findsOneWidget);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(calls.any((c) => c.method == 'copilotApply'), isFalse);
    expect(find.byKey(const ValueKey('copilot-change-$_path')), findsOneWidget);
  });

  testWidgets('Tolak membuang usulan tanpa menyentuh berkas', (t) async {
    await pump(t);
    await suggest(t);
    await t.tap(find.byKey(const ValueKey('copilot-reject-$_path')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('copilot-change-$_path')), findsNothing);
    expect(calls.any((c) => c.method == 'copilotApply'), isFalse);
    expect(find.textContaining('Usulan untuk $_path ditolak.'), findsOneWidget);
  });

  testWidgets('undo ditolak saat berkas diubah lagi; riwayat tetap, bisa dilepas manual', (t) async {
    await pump(t);
    await suggest(t);
    await review(t);
    await t.tap(find.byKey(const ValueKey('copilot-apply-$_path')));
    await t.pumpAndSettle();

    undoFails = true;
    await t.tap(find.byKey(const ValueKey('copilot-undo-last')));
    await t.pumpAndSettle();
    expect(find.textContaining('sudah diubah lagi'), findsOneWidget);
    expect(CopilotSession.history.length, 1);

    await t.tap(find.byKey(const ValueKey('copilot-drop-last')));
    await t.pumpAndSettle();
    await t.tap(find.text('Lepas'));
    await t.pumpAndSettle();
    expect(CopilotSession.history.canUndo, isFalse);
  });

  testWidgets('eval tanpa kasus uji menampilkan pesan galat yang bisa ditindaklanjuti', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'PROJECT_ERROR', message: 'Belum ada kasus uji. Isi eval/cases.json di editor');
    });
    await pump(t);
    await t.tap(find.byKey(const ValueKey('copilot-eval-baseline')));
    await t.pumpAndSettle();
    expect(find.textContaining('Belum ada kasus uji'), findsOneWidget);
  });
}
