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

  final double threshold;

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
    AppLog.instance.log('Loading model (${modelBuffer.lengthInBytes} bytes, '
        '${wantNnapi ? 'NNAPI' : 'CPU'} EP)…');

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

    AppLog.instance.log('InferenceEngine loaded: input=$_inputName '
        'output=$_outputName labels=${_labels.length} nnapi=$wantNnapi');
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
  /// Returns null when no gesture passed the confidence threshold.
  Future<GestureResult?> predict(List<Uint8List> frames) async {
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
      if (value == null) return null;

      // Output is a [1, numClasses] float tensor -> List<List<double>>.
      final logits = (value as List<List<double>>).first;
      return decide(logits, _labels, threshold: threshold);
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
