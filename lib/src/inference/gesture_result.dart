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
