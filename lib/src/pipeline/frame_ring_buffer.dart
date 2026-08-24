import 'dart:typed_data';

/// Fixed-capacity FIFO of frames, mirroring the Python reference's
/// `deque(maxlen=window_size)`: adding to a full buffer drops the oldest
/// frame; on a successful prediction the caller clears it (mirrors
/// `input_queue.clear()`).
class FrameRingBuffer {
  FrameRingBuffer(this.capacity) : _slots = List<Uint8List?>.filled(capacity, null);

  final int capacity;
  final List<Uint8List?> _slots;
  int _head = 0; // index of the oldest frame
  int _count = 0;

  int get length => _count;
  bool get isFull => _count == capacity;
  bool get isEmpty => _count == 0;

  /// Appends [frame], dropping the oldest frame when full.
  void add(Uint8List frame) {
    if (_count == capacity) {
      _slots[_head] = frame;
      _head = (_head + 1) % capacity;
    } else {
      _slots[(_head + _count) % capacity] = frame;
      _count++;
    }
  }

  /// Returns all frames oldest-first without changing the buffer contents.
  List<Uint8List> peekAll() {
    final out = <Uint8List>[];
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
