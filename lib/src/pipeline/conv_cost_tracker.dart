/// Rolling average of the most recent YUV→RGB conversion costs (Task 2,
/// the `conv=` field of the per-window log line).
///
/// The UI isolate converts one frame at a time and never logs per frame
/// (spec: "do NOT log per frame"); instead the last [capacity] conversion
/// costs are averaged, and the current average is attached to the next
/// completed window's log line. A conversion-failed frame is simply not
/// recorded, so the average tracks the cost of the last 32 *successful*
/// conversions — an approximation of the cost of the frames in the window.
class ConvCostTracker {
  ConvCostTracker([this.capacity = 32]);

  /// How many of the most recent conversions the average covers.
  final int capacity;

  final List<double> _costs = <double>[];

  /// Average cost in ms of the recorded conversions, or `null` before the
  /// first conversion is recorded.
  double? averageMs() {
    if (_costs.isEmpty) return null;
    var sum = 0.0;
    for (final c in _costs) {
      sum += c;
    }
    return sum / _costs.length;
  }

  /// Records one conversion cost in ms, dropping the oldest once more than
  /// [capacity] costs are kept.
  void add(double ms) {
    _costs.add(ms);
    if (_costs.length > capacity) _costs.removeAt(0);
  }

  /// Drops all recorded costs (e.g. when a recognition session restarts).
  void reset() => _costs.clear();
}
