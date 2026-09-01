import 'dart:math' as math;

import 'gesture_result.dart';
import 'label_map.dart';

/// Stable softmax over [logits] (subtracts the max before exponentiating).
///
/// Mirrors `easy_sign/model.py::Predictor.softmax` (topk=1 path only needs
/// the full probability vector for argmax + confidence).
List<double> softmax(List<double> logits) {
  var max = logits.first;
  for (final v in logits) {
    if (v > max) max = v;
  }
  final out = List<double>.filled(logits.length, 0);
  var sum = 0.0;
  for (var i = 0; i < logits.length; i++) {
    final e = math.exp(logits[i] - max);
    out[i] = e;
    sum += e;
  }
  for (var i = 0; i < logits.length; i++) {
    out[i] /= sum;
  }
  return out;
}

/// The highest-probability class of a window: its index, label and softmax
/// confidence — computed *before* the threshold decision, so a window that
/// fails the threshold can still report its best guess (Task 1 window log).
class BestClass {
  const BestClass(this.index, this.label, this.confidence);

  final int index;

  /// Label text (may be `''` when the index is absent from [LabelMap]).
  final String label;

  /// Softmax confidence in `[0, 1]`.
  final double confidence;
}

/// Softmax argmax over [logits] with its label and probability.
BestClass bestClass(List<double> logits, LabelMap labels) {
  final probs = softmax(logits);
  var arg = 0;
  var best = -1.0;
  for (var i = 0; i < probs.length; i++) {
    if (probs[i] > best) {
      best = probs[i];
      arg = i;
    }
  }
  return BestClass(arg, labels.labelFor(arg) ?? '', best);
}

/// Mirrors the Python pipeline: softmax -> argmax (topk=1) -> threshold.
///
/// Returns null when the max confidence is below [threshold] (the model did
/// not see a gesture in this 32-frame window), matching
/// `np.max(topk_confidence) < threshold -> None` in model.py.
GestureResult? decide(
  List<double> logits,
  LabelMap labels, {
  double threshold = 0.5,
}) {
  final best = bestClass(logits, labels);
  if (best.confidence < threshold) return null;
  return GestureResult(best.label, best.confidence);
}
