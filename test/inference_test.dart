import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/inference/label_map.dart';
import 'package:rsl_sign/src/inference/predict.dart';

void main() {
  group('LabelMap', () {
    test('parses tab-separated idx/label lines', () {
      final map = LabelMap.parse('0\t1\n1\t10\n3\t2 часа\n5\tno\n');
      expect(map.length, 4);
      expect(map.labelFor(0), '1');
      expect(map.labelFor(1), '10');
      expect(map.labelFor(3), '2 часа');
      expect(map.labelFor(5), 'no');
    });

    test('skips blank and malformed lines, trims whitespace', () {
      // Line-level trimming matches the Python reference (model.py strips
      // each line, splits on tab; the label itself is kept as-is).
      final map = LabelMap.parse('\n0\ta\n  1 \t b \nnotanumber\tc\n2');
      expect(map.labelFor(0), 'a');
      expect(map.labelFor(1), ' b');
      expect(map.labelFor(2), isNull);
      expect(map.length, 2);
    });

    test('unknown index returns null', () {
      final map = LabelMap.parse('0\tx\n');
      expect(map.labelFor(42), isNull);
    });
  });

  group('softmax', () {
    test('sums to 1 and preserves order', () {
      final p = softmax([1.0, 2.0, 3.0]);
      expect(p.reduce((a, b) => a + b), closeTo(1.0, 1e-9));
      expect(p[0] < p[1] && p[1] < p[2], isTrue);
    });

    test('is numerically stable for large logits', () {
      final p = softmax([1000.0, 1001.0, 1002.0]);
      // e^-2, e^-1, e^0 normalized -> p[2] = 1 / (1 + e^-1 + e^-2).
      expect(p[2], closeTo(1 / (1 + math.exp(-1) + math.exp(-2)), 1e-9));
      expect(p.reduce((a, b) => a + b), closeTo(1.0, 1e-9));
    });

    test('uniform logits give uniform probabilities', () {
      final p = softmax([5.0, 5.0, 5.0, 5.0]);
      for (final v in p) {
        expect(v, closeTo(0.25, 1e-12));
      }
    });
  });

  group('decide', () {
    final labels = LabelMap.parse('0\ta\n1\tb\n2\tc\n');

    test('returns argmax label with confidence above threshold', () {
      final r = decide([0.1, 3.0, 0.2], labels);
      expect(r, isNotNull);
      expect(r!.label, 'b');
      expect(r.confidence, greaterThan(0.5));
    });

    test('returns null when max confidence below 0.5 (no gesture)', () {
      // Near-uniform: each prob ~0.33 < 0.5.
      final r = decide([1.0, 1.05, 1.0], labels);
      expect(r, isNull);
    });

    test('boundary: exactly 0.5 confidence passes (strict < like Python)', () {
      // Two classes with equal logits -> 0.5 each; Python keeps pred when
      // max >= threshold (returns None only when strictly below).
      final r = decide([0.0, 0.0], labels);
      expect(r, isNotNull);
      expect(r!.confidence, closeTo(0.5, 1e-12));
    });

    test('respects custom threshold', () {
      final r = decide([0.1, 1.0, 0.2], labels, threshold: 0.99);
      expect(r, isNull);
    });

    test('missing label index maps to empty string', () {
      // Argmax lands on index 1, which is absent from the label map.
      final r = decide([0.0, 10.0, 0.0], LabelMap.parse('0\ta\n'));
      expect(r, isNotNull);
      expect(r!.label, '');
    });
  });

  group('bestClass', () {
    final labels = LabelMap.parse('0\ta\n1\tb\n2\tc\n');

    test('returns argmax index, label and probability', () {
      final best = bestClass([0.1, 3.0, 0.2], labels);
      expect(best.index, 1);
      expect(best.label, 'b');
      expect(best.confidence, greaterThan(0.5));
    });

    test('returns the below-threshold best for near-uniform logits', () {
      final best = bestClass([1.0, 1.05, 1.0], labels);
      expect(best.label, 'b');
      expect(best.confidence, greaterThan(0.3));
      expect(best.confidence, lessThan(0.5));
    });

    test('missing label index maps to empty string', () {
      final best = bestClass([0.0, 10.0, 0.0], LabelMap.parse('0\ta\n'));
      expect(best.label, '');
      expect(best.index, 1);
    });

    test('decide and bestClass agree at the threshold boundary', () {
      // Two equal logits -> 0.5 confidence, which passes (strict <).
      final logits = [0.0, 0.0];
      final r = decide(logits, labels);
      final best = bestClass(logits, labels);
      expect(r, isNotNull);
      expect(r!.confidence, closeTo(best.confidence, 1e-12));
      expect(r.label, best.label);
    });
  });
}
