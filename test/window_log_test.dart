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

  group('formatStageBreakdown (Task 2)', () {
    test('full breakdown is formatted with one-decimal and integer ms', () {
      expect(
        formatStageBreakdown(
          convAvgMs: 11.76,
          tensorMs: 47.2,
          ortMs: 1049.4,
          decideMs: 0.34,
          totalMs: 1522.9,
        ),
        '[conv=11.8 avg, tensor=47, ort=1049, decide=0.3, total=1523]',
      );
    });

    test('null fields are omitted', () {
      expect(
        formatStageBreakdown(convAvgMs: 1.0, totalMs: 500.4),
        '[conv=1.0 avg, total=500]',
      );
      expect(formatStageBreakdown(ortMs: 12.3), '[ort=12]');
    });

    test('nothing measured -> empty string', () {
      expect(formatStageBreakdown(), '');
    });
  });

  group('window line with stages (Task 2)', () {
    // 14:02:11.310 -> 14:02:12.204: an 894 ms span.
    final t1 = DateTime(2026, 8, 30, 14, 2, 11, 310);
    final t2 = DateTime(2026, 8, 30, 14, 2, 12, 204);

    test('stages are appended after infer= and before the status', () {
      expect(
        formatWindowLog(
          windowId: 15,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 1102.4,
          threshold: 0.5,
          outcome: WindowOutcome.ok,
          label: 'привет',
          confidence: 0.974,
          stages: formatStageBreakdown(
            convAvgMs: 11.76,
            tensorMs: 47.2,
            ortMs: 1049.4,
            decideMs: 0.34,
            totalMs: 1522.9,
          ),
        ),
        'Window #15 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=1102 ms '
            '[conv=11.8 avg, tensor=47, ort=1049, decide=0.3, total=1523] '
            'OK "привет" 97.4% (thr 0.50)',
      );
    });

    test('stages coexist with marker and dump name', () {
      expect(
        formatWindowLog(
          windowId: 16,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 900,
          threshold: 0.5,
          outcome: WindowOutcome.no,
          label: 'нога',
          confidence: 0.31,
          stages: formatStageBreakdown(
            convAvgMs: 9.2,
            tensorMs: 41.0,
            ortMs: 850.0,
            decideMs: 0.2,
            totalMs: 1300.0,
          ),
          dumpName: 'window_0016.png',
        ),
        'Window #16 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=900 ms '
            '[conv=9.2 avg, tensor=41, ort=850, decide=0.2, total=1300] '
            'NO best="нога" 31.0% < 0.50 dump=window_0016.png',
      );
    });

    test('error window reports only the measured stages', () {
      expect(
        formatWindowLog(
          windowId: 17,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 23,
          threshold: 0.5,
          outcome: WindowOutcome.error,
          error: 'OrtStatus: code=1',
          stages: formatStageBreakdown(convAvgMs: 11.0, totalMs: 800.0),
        ),
        'Window #17 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=23 ms [conv=11.0 avg, total=800] '
            'ERROR OrtStatus: code=1',
      );
    });

    test('line without stages is unchanged (Task 1 format)', () {
      expect(
        formatWindowLog(
          windowId: 18,
          firstFrame: t1,
          lastFrame: t2,
          frameCount: 32,
          inferenceMs: 10,
          threshold: 0.5,
          outcome: WindowOutcome.ok,
          label: 'a',
          confidence: 0.9,
        ),
        'Window #18 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) '
            'infer=10 ms OK "a" 90.0% (thr 0.50)',
      );
    });
  });
}
