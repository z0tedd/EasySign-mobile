import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/pipeline/frame_ring_buffer.dart';

Uint8List frame(int id) => Uint8List.fromList([id, id, id]);

void main() {
  group('FrameRingBuffer', () {
    test('fills oldest-first, isFull at capacity', () {
      final b = FrameRingBuffer(3);
      expect(b.isFull, isFalse);
      b.add(frame(1));
      b.add(frame(2));
      expect(b.length, 2);
      b.add(frame(3));
      expect(b.isFull, isTrue);
      expect(b.peekAll(), [frame(1), frame(2), frame(3)]);
    });

    test('drops oldest frame when adding while full', () {
      final b = FrameRingBuffer(3);
      b.add(frame(1));
      b.add(frame(2));
      b.add(frame(3));
      b.add(frame(4));
      expect(b.length, 3);
      expect(b.peekAll(), [frame(2), frame(3), frame(4)]);
    });

    test('clear empties the buffer', () {
      final b = FrameRingBuffer(32);
      for (var i = 0; i < 40; i++) {
        b.add(frame(i));
      }
      b.clear();
      expect(b.isEmpty, isTrue);
      expect(b.peekAll(), isEmpty);
      // Still usable after clear.
      b.add(frame(99));
      expect(b.peekAll(), [frame(99)]);
    });

    test('peekAll does not mutate the buffer', () {
      final b = FrameRingBuffer(2);
      b.add(frame(1));
      b.add(frame(2));
      b.peekAll();
      expect(b.isFull, isTrue);
      expect(b.peekAll(), [frame(1), frame(2)]);
    });
  });
}
