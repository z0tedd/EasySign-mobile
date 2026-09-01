import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/pipeline/frame_ring_buffer.dart';

Uint8List frame(int id) => Uint8List.fromList([id, id, id]);

/// Distinct one-second-apart timestamps so ordering is unambiguous.
DateTime ts(int i) =>
    DateTime(2026, 8, 30, 14, 2, 11).add(Duration(seconds: i));

void main() {
  group('FrameRingBuffer', () {
    test('fills oldest-first, isFull at capacity', () {
      final b = FrameRingBuffer(3);
      expect(b.isFull, isFalse);
      b.add(frame(1), ts: ts(1));
      b.add(frame(2), ts: ts(2));
      expect(b.length, 2);
      b.add(frame(3), ts: ts(3));
      expect(b.isFull, isTrue);
      expect(b.peekAll().map((f) => f.bytes).toList(),
          [frame(1), frame(2), frame(3)]);
    });

    test('drops oldest frame when adding while full', () {
      final b = FrameRingBuffer(3);
      b.add(frame(1), ts: ts(1));
      b.add(frame(2), ts: ts(2));
      b.add(frame(3), ts: ts(3));
      b.add(frame(4), ts: ts(4));
      expect(b.length, 3);
      expect(b.peekAll().map((f) => f.bytes).toList(),
          [frame(2), frame(3), frame(4)]);
    });

    test('stores per-frame timestamps, oldest-first', () {
      final b = FrameRingBuffer(3);
      b.add(frame(1), ts: ts(1));
      b.add(frame(2), ts: ts(2));
      b.add(frame(3), ts: ts(3));
      expect(b.peekAll().map((f) => f.ts).toList(), [ts(1), ts(2), ts(3)]);
    });

    test('drops the oldest timestamp too when sliding a full buffer', () {
      final b = FrameRingBuffer(2);
      b.add(frame(1), ts: ts(1));
      b.add(frame(2), ts: ts(2));
      b.add(frame(3), ts: ts(3));
      final all = b.peekAll();
      expect(all.map((f) => f.ts).toList(), [ts(2), ts(3)]);
      expect(all.map((f) => f.bytes).toList(), [frame(2), frame(3)]);
    });

    test('add stamps with now when ts is omitted', () {
      final b = FrameRingBuffer(2);
      final before = DateTime.now();
      b.add(frame(1));
      final after = DateTime.now();
      final f = b.peekAll().single;
      expect(f.ts.isBefore(before), isFalse);
      expect(f.ts.isAfter(after), isFalse);
    });

    test('clear empties the buffer', () {
      final b = FrameRingBuffer(32);
      for (var i = 0; i < 40; i++) {
        b.add(frame(i), ts: ts(i));
      }
      b.clear();
      expect(b.isEmpty, isTrue);
      expect(b.peekAll(), isEmpty);
      // Still usable after clear.
      b.add(frame(99));
      expect(b.peekAll().map((f) => f.bytes).toList(), [frame(99)]);
    });

    test('peekAll does not mutate the buffer', () {
      final b = FrameRingBuffer(2);
      b.add(frame(1), ts: ts(1));
      b.add(frame(2), ts: ts(2));
      b.peekAll();
      expect(b.isFull, isTrue);
      expect(b.peekAll().map((f) => f.bytes).toList(), [frame(1), frame(2)]);
    });
  });
}
