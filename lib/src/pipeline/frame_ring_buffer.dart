import 'dart:typed_data';

/// One buffered frame: its RGB bytes plus the wall-clock time it was added
/// to the buffer, so a completed window can report the time span of its
/// 32 frames (Task 1 window logging).
class Frame {
  const Frame(this.bytes, this.ts);

  /// RGB 224x224 row-major bytes (3 bytes per pixel).
  final Uint8List bytes;

  /// Wall-clock capture time (buffer insertion time).
  final DateTime ts;
}

/// Fixed-capacity FIFO of timestamped frames, mirroring the Python
/// reference's `deque(maxlen=window_size)`: adding to a full buffer drops
/// the oldest frame; on a successful prediction the caller clears it
/// (mirrors `input_queue.clear()`).
class FrameRingBuffer {
  FrameRingBuffer(this.capacity) : _slots = List<Frame?>.filled(capacity, null);

  final int capacity;
  final List<Frame?> _slots;
  int _head = 0; // index of the oldest frame
  int _count = 0;

  int get length => _count;
  bool get isFull => _count == capacity;
  bool get isEmpty => _count == 0;

  /// Appends [bytes] stamped with [ts] (or `DateTime.now()` when omitted),
  /// dropping the oldest frame when full.
  void add(Uint8List bytes, {DateTime? ts}) {
    final frame = Frame(bytes, ts ?? DateTime.now());
    if (_count == capacity) {
      _slots[_head] = frame;
      _head = (_head + 1) % capacity;
    } else {
      _slots[(_head + _count) % capacity] = frame;
      _count++;
    }
  }

  /// Returns all frames oldest-first without changing the buffer contents.
  List<Frame> peekAll() {
    final out = <Frame>[];
    for (var i = 0; i < _count; i++) {
      out.add(_slots[(_head + i) % capacity]!);
    }
    return out;
  }

  /// Clears the buffer (after a successful recognition).
  void clear() {
    for (var i = 0; i < capacity; i++) {
      _slots[i] = null;
    }
    _head = 0;
    _count = 0;
  }
}
