import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:onnxruntime/onnxruntime.dart';

import '../log/app_log.dart';
import 'gesture_result.dart';
import 'label_map.dart';
import 'predict.dart';

/// Loads S3D.onnx from assets and runs 32-frame gesture recognition.
///
/// Mirrors the Python reference (`easy_sign/model.py` + `utils.py`):
///  - input tensor `[1, 3, 32, 224, 224]`, float32, frames/255, channel-major
///  - softmax -> top-1 -> threshold 0.5 -> label or null
///
/// Inference runs off the UI thread via the plugin's isolate-backed
/// `OrtSession.runAsync`.
class InferenceEngine {
  /// S3D 3D-CNN trained on RSL (ai-forever/easy_sign).
  static const String modelAsset = 'assets/models/S3D.onnx';

  /// Tab-separated `idx<TAB>label` list, Cyrillic UTF-8.
  static const String labelsAsset = 'assets/models/RSL_class_list.txt';

  static const int inputWidth = 224;
  static const int inputHeight = 224;
  static const int windowSize = 32;
  static const int channels = 3;

  /// From `easy_sign/configs/config.json`.
  static const double defaultThreshold = 0.5;

  /// Acceptance threshold applied per prediction. The controller keeps this
  /// in sync with the settings slider (Task 1); the load line reports the
  /// value in effect at load time, and every window log line reports the
  /// live value.
  double threshold;

  InferenceEngine({double? threshold})
      : threshold = threshold ?? defaultThreshold;

  OrtSession? _session;
  OrtSessionOptions? _options;
  String? _inputName;
  String? _outputName;
  LabelMap _labels = LabelMap.parse('');
  bool _envReady = false;

  bool get isLoaded => _session != null;

  /// Number of labels loaded (1599 for the current model: indices 0..1598,
  /// matching the 1599-class head in S3D.onnx).
  int get labelCount => _labels.length;

  /// The input/output tensor names, read from the session at runtime
  /// (never hardcoded — see handoff risk list).
  String? get inputName => _inputName;
  String? get outputName => _outputName;

  /// Loads model + labels.
  ///
  /// [useNnapi] appends the NNAPI execution provider (Android API 26+);
  /// 3D convs may fall back to CPU per-op on some devices, so treat as an
  /// optional benchmark toggle, not a requirement.
  Future<void> load({bool useNnapi = false}) async {
    if (isLoaded) return;
    final sw = Stopwatch()..start();

    final wantNnapi = useNnapi && _isAndroid;
    if (useNnapi && !wantNnapi) {
      debugPrint('NNAPI requested but unavailable, using CPU EP');
    }

    if (!_envReady) {
      // `ptr` auto-inits the OrtEnv exactly once (init() is not idempotent).
      OrtEnv.instance.ptr;
      _envReady = true;
    }

    final options = OrtSessionOptions();
    options.setSessionGraphOptimizationLevel(
        GraphOptimizationLevel.ortEnableAll);
    if (wantNnapi) {
      options.appendNnapiProvider(NnapiFlags.useNone);
    }

    final modelData = await rootBundle.load(modelAsset);
    final modelBuffer = modelData.buffer.asUint8List(
        modelData.offsetInBytes, modelData.lengthInBytes);
    final ep = wantNnapi ? 'NNAPI' : 'CPU';
    AppLog.instance.log('Loading model ($modelAsset, '
        '${modelBuffer.lengthInBytes} bytes, $ep EP)…');

    // CreateSessionFromArray copies what it needs from the options object,
    // so options stays app-owned and must be released on a failed build.
    _options = options;
    final OrtSession session;
    try {
      session = OrtSession.fromBuffer(modelBuffer, options);
    } catch (e) {
      options.release();
      _options = null;
      rethrow;
    }

    _session = session;
    _inputName = session.inputNames.first;
    _outputName = session.outputNames.first;

    final labelText = await rootBundle.loadString(labelsAsset);
    _labels = LabelMap.parse(labelText);
    sw.stop();

    // Launch params in one line (Task 1): source + size, EP, graph-opt,
    // window size, input shape, threshold — the user's only window into
    // model state.
    AppLog.instance.log('Model loaded: source=$modelAsset '
        '(${modelBuffer.lengthInBytes} bytes), EP=$ep, '
        'graph-opt=ALL, window=$windowSize, '
        'shape=[1,$channels,$windowSize,$inputHeight,$inputWidth], '
        'threshold=${threshold.toStringAsFixed(2)}, '
        'labels=${_labels.length}, input=$_inputName, output=$_outputName, '
        'load=${sw.elapsedMilliseconds} ms');
  }

  static bool get _isAndroid {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return true;
      default:
        return false;
    }
  }

  /// Runs one 32-frame window.
  ///
  /// [frames] must contain exactly [windowSize] RGB frames of
  /// [inputWidth]x[inputHeight] (row-major, 3 bytes/pixel).
  ///
  /// Returns the raw window outcome: the best class and its confidence,
  /// with [WindowPrediction.passed] false when no class met the threshold.
  Future<WindowPrediction> predict(List<Uint8List> frames) async {
    final session = _session;
    final inputName = _inputName;
    if (session == null || inputName == null) {
      throw StateError('InferenceEngine not loaded');
    }
    if (frames.length != windowSize) {
      throw ArgumentError('expected $windowSize frames, got ${frames.length}');
    }

    final tensor = _buildInputTensor(frames);
    // RunOptions is app-owned; release it after each window (it wraps a
    // native allocation that would otherwise leak once per inference).
    final runOptions = OrtRunOptions();
    try {
      final outputs = await session.runAsync(
        runOptions,
        {inputName: tensor},
      );
      final first = outputs?[0];
      final value = first?.value;
      if (value == null) {
        // No output tensor (abnormal): treat as a below-threshold window,
        // mirroring the old null-return behavior.
        return const WindowPrediction(label: '', confidence: 0, passed: false);
      }

      // Output is a [1, numClasses] float tensor -> List<List<double>>.
      final logits = (value as List<List<double>>).first;
      final best = bestClass(logits, _labels);
      return WindowPrediction(
        label: best.label,
        confidence: best.confidence,
        // Strict `>=`: `decide` returns null only when best < threshold.
        passed: best.confidence >= threshold,
      );
    } finally {
      tensor.release();
      runOptions.release();
    }
  }

  /// Builds the channel-major float32 input tensor `[1, 3, 32, 224, 224]`.
  OrtValueTensor _buildInputTensor(List<Uint8List> frames) {
    const framePixels = inputWidth * inputHeight;
    const perChannel = framePixels * windowSize;
    final data = Float32List(3 * perChannel);
    final gOffset = perChannel;
    final bOffset = 2 * perChannel;
    for (var t = 0; t < windowSize; t++) {
      final frame = frames[t];
      final base = t * framePixels;
      for (var i = 0; i < framePixels; i++) {
        final p = i * 3;
        data[base + i] = frame[p] / 255.0;
        data[gOffset + base + i] = frame[p + 1] / 255.0;
        data[bOffset + base + i] = frame[p + 2] / 255.0;
      }
    }
    return OrtValueTensor.createTensorWithDataList(
      data,
      [1, channels, windowSize, inputHeight, inputWidth],
    );
  }

  Future<void> dispose() async {
    _session?.release();
    _session = null;
    _options?.release();
    _options = null;
    _inputName = null;
    _outputName = null;
  }
}
