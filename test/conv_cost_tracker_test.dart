import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/pipeline/conv_cost_tracker.dart';

void main() {
  group('ConvCostTracker', () {
    test('empty tracker has no average', () {
      final t = ConvCostTracker();
      expect(t.averageMs(), isNull);
    });

    test('single conversion is its own average', () {
      final t = ConvCostTracker();
      t.add(12.5);
      expect(t.averageMs(), closeTo(12.5, 1e-9));
    });

    test('average covers the most recent [capacity] conversions', () {
      final t = ConvCostTracker(3);
      t.add(1);
      t.add(2);
      t.add(3);
      expect(t.averageMs(), closeTo(2.0, 1e-9));
      // Oldest (1) drops out once a fourth cost is recorded.
      t.add(4);
      expect(t.averageMs(), closeTo(3.0, 1e-9));
    });

    test('default capacity is 32 (window size)', () {
      final t = ConvCostTracker();
      for (var i = 1; i <= 33; i++) {
        t.add(i.toDouble());
      }
      // 1..33 with the oldest (1) dropped: (561 - 1) / 32 = 17.5.
      expect(t.averageMs(), closeTo(17.5, 1e-9));
    });

    test('reset clears the history', () {
      final t = ConvCostTracker();
      t.add(10);
      t.add(20);
      t.reset();
      expect(t.averageMs(), isNull);
      t.add(5);
      expect(t.averageMs(), closeTo(5.0, 1e-9));
    });
  });
}
