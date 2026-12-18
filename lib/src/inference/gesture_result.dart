/// A single model prediction that passed the confidence threshold.
class GestureResult {
  const GestureResult(this.label, this.confidence);

  /// The recognized RSL label (Cyrillic text), e.g. `"привет"`.
  ///
  /// May be the special `"no"` label produced by the model's learned
  /// no-gesture class; callers filter it before assembling text.
  final String label;

  /// Softmax confidence in `[0, 1]`.
  final double confidence;

  @override
  String toString() => 'GestureResult($label, $confidence)';
}

/// Raw outcome of one completed 32-frame window: the best class and its
/// confidence, plus whether it passed the acceptance threshold.
///
/// This is the model result *before* the `"no"`-label/dedupe filtering the
/// controller applies, so every window (OK / below-threshold) can report
/// what the model actually saw (Task 1 window log).
class WindowPrediction {
  const WindowPrediction({
    required this.label,
    required this.confidence,
    required this.passed,
    this.tensorMs,
    this.ortMs,
    this.decideMs,
  });

  /// Best class label (may be `''` or the special `"no"` label).
  final String label;

  /// Best-class softmax confidence in `[0, 1]`.
  final double confidence;

  /// True when [confidence] met the threshold (strict `>=`, mirroring
  /// `decide`'s `best < threshold -> null`).
  final bool passed;

  /// The accepted gesture, when [passed].
  GestureResult get result => GestureResult(label, confidence);

  /// Task 2 stage timings (ms), reported by the inference isolate; `null`
  /// when the window did not run to completion (error path).
  final double? tensorMs;
  final double? ortMs;
  final double? decideMs;
}
