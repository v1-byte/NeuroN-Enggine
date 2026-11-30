import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/accuracy_preset.dart';

void main() {
  test('preset dikenali dari penimpas yang tersimpan', () {
    final akurat = Map<String, dynamic>.from(accuracyValues(AccuracyPreset.akurat));
    expect(detectAccuracy(akurat), AccuracyPreset.akurat);
    expect(detectAccuracy({}), AccuracyPreset.seimbang);
    expect(detectAccuracy({'temperature': 0.7}), isNull);
  });

  test('preset akurat lebih dingin dari kreatif', () {
    expect(accuracyValues(AccuracyPreset.akurat)['temperature']!,
        lessThan(accuracyValues(AccuracyPreset.kreatif)['temperature']!));
  });
}
