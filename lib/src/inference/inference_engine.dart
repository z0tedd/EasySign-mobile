import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:onnxruntime/onnxruntime.dart';

import '../log/app_log.dart';
import 'gesture_result.dart';
import 'inference_isolate.dart';
import 'label_map.dart';

/// Loads S3D.onnx from assets and runs 32-frame gesture recognition.
///
/// Mirrors the Python reference (`easy_sign/model.py` + `utils.py`):
///  - input tensor `[1, 3, 32, 224, 224]`, float32, frames/255, channel-major
///  - softmax -> top-1 -> threshold 0.5 -> label or null
///
/// Task 2: the native session is still created here (asset loading is
/// UI-isolate-only), but the per-window hot path — tensor build, ORT Run,
/// decision — runs in a dedicated inference isolate
/// ([IsolatedInference]), so the UI isolate no longer allocates the 19.6 MB
/// float tensor or blocks on the Run.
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

  // -------------------------------------------------------------------------
  // Task 2: ORT session tuning (named constants — benchmark on device).
  //
  // The pre-Task-2 baseline was >1000 ms per 32-frame window on CPU
  // (user measurement). These knobs target the `ort=` stage of the window
  // log line; flip one at a time, rebuild, and read the window lines
  // (Settings → Logs) on each test device, then record the winner below and
  // in README.md (the spec: "record the measured ms/window per device").
  //
  //   intraOpThreads   0 = ORT default (= core count); also benchmark 1/2/4/8.
  //                    S3D has 78 convs, so intra-op threading inside a conv
  //                    is the relevant axis (there is no inter-op parallelism
  //                    to expose here). On big.LITTLE phones ORT has no
  //                    affinity API through this plugin — if all-cores
  //                    schedules badly, the only lever is a lower number.
  //   cpuUseArena      ORT CPU arena allocator (frees conv temporaries per
  //                    Run instead of per-op; standard mobile setting).
  //   useXnnpack       The XNNPACK EP is compiled into the plugin's
  //                    libonnxruntime.so (ORT 1.15.1; `onnxruntime::xnnpack`
  //                    symbols present). XNNPACK is tried *in addition to*
  //                    the CPU EP: ops it supports go to XNNPACK, the rest
  //                    (e.g. the 3D convs it may not cover) fall back to CPU
  //                    per-op. If the EP turns out missing at runtime the
  //                    load logs it and continues CPU-only.
  //
  // Measured ms/window (fill after the device re-test pass):
  //   Pixel 8 Pro   xnnpack+arena intra=0:  ____ ms/window
  //   OPPO A5 2020  xnnpack+arena intra=0:  ____ ms/window
  // -------------------------------------------------------------------------
  static const int intraOpThreads = 0;
  static const bool cpuUseArena = true;
  static const bool useXnnpack = true;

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

  /// The dedicated inference isolate (Task 2). Owns the per-window hot path.
  final IsolatedInference _isolated = IsolatedInference();

  bool get isLoaded => _session != null;

  /// Number of labels loaded (1599 for the current model: indices 0..1598,
  /// matching the 1599-class head in S3D.onnx).
  int get labelCount => _labels.length;

  /// The input/output tensor names, read from the session at runtime
  /// (never hardcoded — see handoff risk list).
  String? get inputName => _inputName;
  String? get outputName => _outputName;

  /// Loads model + labels and starts the inference isolate.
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
    if (intraOpThreads > 0) {
      options.setIntraOpNumThreads(intraOpThreads);
    }
    options.appendCPUProvider(
        cpuUseArena ? CPUFlags.useArena : CPUFlags.useNone);
    var xnnpack = false;
    if (useXnnpack) {
      try {
        options.appendXnnpackProvider();
        xnnpack = true;
      } catch (e) {
        // Not fatal: the CPU EP (appended above) covers the graph.
        AppLog.instance.log('XNNPACK EP unavailable in this ORT build, '
            'using CPU: $e');
      }
    }

    final modelData = await rootBundle.load(modelAsset);
    final modelBuffer = modelData.buffer.asUint8List(
        modelData.offsetInBytes, modelData.lengthInBytes);
    final labelText = await rootBundle.loadString(labelsAsset);
    final ep = wantNnapi
        ? 'NNAPI'
        : (xnnpack ? 'XNNPACK+CPU' : 'CPU');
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
    _labels = LabelMap.parse(labelText);

    // Hand the session's native address to the inference isolate (it
    // re-attaches via OrtSession.fromAddress — see its docs on ownership).
    // On failure the UI-side wrapper below still owns the native session,
    // so releasing it here keeps the load failure clean.
    try {
      await _isolated.attach(
        sessionAddress: session.address,
        inputName: _inputName!,
        labelsText: labelText,
        width: inputWidth,
        height: inputHeight,
        windowSize: windowSize,
      );
    } catch (e) {
      session.release();
      _session = null;
      _inputName = null;
      _outputName = null;
      rethrow;
    }

    sw.stop();

    // Launch params in one line (Task 1 + Task 2 knobs): source + size, EP,
    // graph-opt, threading/arena/XNNPACK, window size, input shape,
    // threshold — the user's only window into model state.
    AppLog.instance.log('Model loaded: source=$modelAsset '
        '(${modelBuffer.lengthInBytes} bytes), EP=$ep, '
        'graph-opt=ALL, '
        'intra=${intraOpThreads > 0 ? intraOpThreads : 'default'}, '
        'cpu-arena=${cpuUseArena ? 'on' : 'off'}, '
        'xnnpack=${xnnpack ? 'on' : 'off'}, '
        'window=$windowSize, '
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

  /// Runs one 32-frame window in the inference isolate.
  ///
  /// [frames] must contain exactly [windowSize] RGB frames of
  /// [inputWidth]x[inputHeight] (row-major, 3 bytes/pixel).
  ///
  /// Returns the raw window outcome: the best class and its confidence,
  /// with [WindowPrediction.passed] false when no class met the threshold,
  /// plus the isolate's stage timings (Task 2 window-line breakdown).
  /// Throws when the isolate reports an error (the controller turns it into
  /// a window ERROR line).
  Future<WindowPrediction> predict(List<Uint8List> frames) async {
    final session = _session;
    if (session == null || _inputName == null) {
      throw StateError('InferenceEngine not loaded');
    }
    if (frames.length != windowSize) {
      throw ArgumentError('expected $windowSize frames, got ${frames.length}');
    }

    final outcome = await _isolated.predict(frames, threshold);
    final error = outcome.error;
    if (error != null) {
      throw StateError('inference isolate: $error');
    }
    return WindowPrediction(
      label: outcome.label ?? '',
      confidence: outcome.confidence ?? 0,
      // Strict `>=`: `decide` returns null only when best < threshold.
      passed: outcome.passed ?? false,
      tensorMs: outcome.tensorMs,
      ortMs: outcome.ortMs,
      decideMs: outcome.decideMs,
    );
  }

  Future<void> dispose() async {
    // Stop the isolate first: it must not touch the native session after
    // (or while) the UI-side wrapper releases it.
    await _isolated.dispose();
    _session?.release();
    _session = null;
    _options?.release();
    _options = null;
    _inputName = null;
    _outputName = null;
  }
}
