import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/log/window_log.dart';

void main() {
  group('formatWindowLog', () {
    // 14:02:11.310 -> 14:02:12.204: an 894 ms span.
    final t1 = DateTime(2026, 8, 30, 14, 2, 11, 310);
    final t2 = DateTime(2026, 8, 30, 14, 2, 12, 204);

    test('OK window line matches the Task 1 format', () {
      expect(
        formatWindowLog(
          windowId: 12,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 1187,
          threshold: 0.5,
          outcome: WindowOutcome.ok,
          label: 'привет',
          confidence: 0.974,
        ),
        'Window #12 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=1187 ms OK "привет" 97.4% (thr 0.50)',
      );
    });

    test('below-threshold window reports the best class and the threshold',
        () {
      expect(
        formatWindowLog(
          windowId: 13,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 1102.4,
          threshold: 0.5,
          outcome: WindowOutcome.no,
          label: 'нога',
          confidence: 0.412,
        ),
        'Window #13 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=1102 ms NO best="нога" 41.2% < 0.50',
      );
    });

    test('error window carries the error text, flattened to one line', () {
      expect(
        formatWindowLog(
          windowId: 14,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 23,
          threshold: 0.5,
          outcome: WindowOutcome.error,
          error: 'OrtStatus: code=1\nsecond line',
        ),
        'Window #14 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=23 ms ERROR OrtStatus: code=1 second line',
      );
    });

    test('dedupe marker and dump name are appended after the status', () {
      expect(
        formatWindowLog(
          windowId: 15,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 10,
          threshold: 0.65,
          outcome: WindowOutcome.ok,
          label: 'no',
          confidence: 0.7,
          marker: 'no-label',
          dumpName: 'window_0015.png',
        ),
        'Window #15 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=10 ms OK "no" 70.0% (thr 0.65) '
            'no-label dump=window_0015.png',
      );
    });

    test('span is computed from the frame timestamps', () {
      expect(
        formatWindowLog(
          windowId: 1,
          firstFrame: DateTime(2026, 8, 30, 14, 2, 11),
          lastFrame: DateTime(2026, 8, 30, 14, 2, 13, 50),
          frameCount: 32,
          inferenceMs: 1,
          threshold: 0.5,
          outcome: WindowOutcome.ok,
          label: 'a',
          confidence: 0.9,
        ),
        contains('(2050 ms, 32f)'),
      );
    });

    test('frame count is reported verbatim', () {
      expect(
        formatWindowLog(
          windowId: 1,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 7,
          inferenceMs: 1,
          threshold: 0.5,
          outcome: WindowOutcome.no,
          label: 'a',
          confidence: 0.1,
        ),
        contains('(894 ms, 7f)'),
      );
    });
  });
}
