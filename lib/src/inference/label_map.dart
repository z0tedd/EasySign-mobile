/// Maps model output class indices to RSL labels.
///
/// Mirrors `easy_sign/model.py::Predictor.create_labels`: the label file is
/// UTF-8, tab-separated `idx<TAB>label`, one pair per line.
class LabelMap {
  LabelMap._(this.labels);

  /// Parses the label list file content.
  ///
  /// Lines are trimmed, split on the first tab; blank or malformed lines are
  /// skipped. Indices are kept as-is (the file is not guaranteed to be sorted
  /// or dense).
  factory LabelMap.parse(String content) {
    final labels = <int, String>{};
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split('\t');
      if (parts.length < 2) continue;
      final idx = int.tryParse(parts[0].trim());
      if (idx == null) continue;
      // Re-join the rest in case a label itself contains tabs.
      labels[idx] = parts.sublist(1).join('\t');
    }
    return LabelMap._(labels);
  }

  final Map<int, String> labels;

  int get length => labels.length;

  /// Returns the label for [index], or null if the model emitted an index
  /// that is not present in the label file.
  String? labelFor(int index) => labels[index];
}
