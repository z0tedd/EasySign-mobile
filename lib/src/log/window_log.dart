/// Outcome of one completed 32-frame window, as reported on its log line.
enum WindowOutcome { ok, no, error }

/// Formats the single per-window log line (Task 1).
///
/// One line per window — success, below-threshold, or error — carrying the
/// window id, the wall-clock span of its frames (first → last + ms), the
/// inference cost, the raw model result *before* dedupe filtering, and the
/// threshold in effect. Examples:
///
/// ```
/// Window #12 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) infer=1187 ms OK "привет" 97.4% (thr 0.50)
/// Window #13 frames 14:02:13.001→14:02:13.900 (899 ms, 32f) infer=1102 ms NO best="нога" 41.2% < 0.50
/// Window #14 frames … infer=23 ms ERROR OrtStatus: code=1 …
/// ```
///
/// [marker] is appended for OK windows whose label is later filtered by the
/// dedupe / `"no"` rules (e.g. `deduped`, `no-label`) so the model is seen to
/// have fired. [dumpName] (e.g. `window_0012.png`) is appended when an input
/// contact sheet was saved. [stages] (Task 2, see [formatStageBreakdown]) is
/// appended right after the `infer=` field. Keep this the single owner of
/// the format — later tasks append fields here, not at call sites.
String formatWindowLog({
  required int windowId,
  required DateTime firstFrame,
  required DateTime lastFrame,
  required int frameCount,
  required double inferenceMs,
  required double threshold,
  required WindowOutcome outcome,
  String? label,
  double? confidence,
  String? error,
  String? marker,
  String? dumpName,
  String? stages,
}) {
  final span = lastFrame.difference(firstFrame).inMilliseconds;
  var head = 'Window #$windowId frames ${_fmtTime(firstFrame)}→'
      '${_fmtTime(lastFrame)} ($span ms, ${frameCount}f) '
      'infer=${inferenceMs.round()} ms';
  if (stages != null && stages.isNotEmpty) {
    head = '$head $stages';
  }

  final String status;
  switch (outcome) {
    case WindowOutcome.ok:
      status = 'OK "${label ?? ''}" ${_pct(confidence)} '
          '(thr ${threshold.toStringAsFixed(2)})';
    case WindowOutcome.no:
      status = 'NO best="${label ?? ''}" ${_pct(confidence)} '
          '< ${threshold.toStringAsFixed(2)}';
    case WindowOutcome.error:
      status = 'ERROR ${_flatten(error)}';
  }

  var line = '$head $status';
  if (marker != null && marker.isNotEmpty) line = '$line $marker';
  if (dumpName != null && dumpName.isNotEmpty) line = '$line dump=$dumpName';
  return line;
}

/// Task 2 per-window stage breakdown, appended to the window line after the
/// `infer=` field:
///
/// ```
/// [conv=11.8 avg, tensor=47, ort=1049, decide=0.3, total=1523]
/// ```
///
/// Fields (all ms):
///  - `conv`   — YUV→RGB cost, rolling average over the last 32 frames
///               (UI isolate; ~1 decimal, `avg` marks it as an average)
///  - `tensor` — float tensor build + native `OrtValueTensor` copy
///               (inference isolate)
///  - `ort`    — the ONNX Runtime `Run` span (inference isolate)
///  - `decide` — softmax + argmax + threshold (inference isolate, ≈0)
///  - `total`  — from the first frame of the window entering the buffer to
///               the decision (includes filling the remaining 31 frames and
///               the full inference; the end-to-end number to beat the
///               >1000 ms baseline)
///
/// Null fields are omitted (e.g. an error window reports only what was
/// measured). Returns `''` when nothing was measured.
String formatStageBreakdown({
  double? convAvgMs,
  double? tensorMs,
  double? ortMs,
  double? decideMs,
  double? totalMs,
}) {
  final parts = <String>[];
  if (convAvgMs != null) {
    parts.add('conv=${convAvgMs.toStringAsFixed(1)} avg');
  }
  if (tensorMs != null) parts.add('tensor=${tensorMs.round()}');
  if (ortMs != null) parts.add('ort=${ortMs.round()}');
  if (decideMs != null) parts.add('decide=${decideMs.toStringAsFixed(1)}');
  if (totalMs != null) parts.add('total=${totalMs.round()}');
  if (parts.isEmpty) return '';
  return '[${parts.join(', ')}]';
}

/// `HH:MM:SS.mmm` local time.
String _fmtTime(DateTime t) {
  final l = t.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final ms = l.millisecond.toString().padLeft(3, '0');
  return '${two(l.hour)}:${two(l.minute)}:${two(l.second)}.$ms';
}

/// Confidence as a percent with one decimal, e.g. `97.4%`.
String _pct(double? c) => '${((c ?? 0) * 100).toStringAsFixed(1)}%';

/// Collapse whitespace/newlines so the window line stays single-line.
String _flatten(String? s) =>
    (s ?? 'unknown').trim().replaceAll(RegExp(r'\s+'), ' ');
