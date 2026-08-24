import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../inference/gesture_result.dart';
import '../inference/inference_engine.dart';
import '../pipeline/frame_converter.dart';
import '../pipeline/frame_ring_buffer.dart';

/// Orchestrates camera, frame pipeline, inference engine and recognition
/// state; the single source of truth exposed to the UI via `provider`.
///
/// Pipeline (mirrors `easy_sign/utils.py` + `app.py`):
///  onImage -> YUV->RGB 224x224 -> ring buffer (32 frames)
///  when full and no inference in flight -> predict (isolate)
///    success (confidence >= 0.5) -> clear buffer + accept gesture
///    failure                       -> haptic feedback (recognition failed)
///
/// Dedupe (mirrors app.py): consecutive identical gestures are not appended
/// twice; the special `"no"` label and empty labels are ignored.
class RecognitionController extends ChangeNotifier {
  RecognitionController({InferenceEngine? engine})
      : _engine = engine ?? InferenceEngine();

  static const int _maxRecent = 5;

  final InferenceEngine _engine;
  final FrameRingBuffer _buffer = FrameRingBuffer(InferenceEngine.windowSize);

  CameraController? _camera;
  bool _cameraBusy = false;
  bool _recognitionActive = false;
  bool _inferenceInFlight = false;
  CameraLensDirection _lensDirection = CameraLensDirection.front;

  // Model state.
  bool _modelLoading = false;
  String? _modelError;
  bool _nnapi = false;

  // Recognition state.
  GestureResult? _lastPrediction;
  bool _lastWindowFailed = false;
  double? _lastInferenceMs;
  final List<String> _recent = <String>[];
  String _transcript = '';

  // ---------------------------------------------------------------- getters
  bool get modelLoading => _modelLoading;
  bool get modelReady => _engine.isLoaded && _modelError == null;
  String? get modelError => _modelError;
  int get labelCount => _engine.labelCount;
  bool get nnapi => _nnapi;

  bool get cameraBusy => _cameraBusy;
  bool get cameraReady => _camera?.value.isInitialized ?? false;
  CameraController? get camera => _camera;
  bool get recognitionActive => _recognitionActive;
  CameraLensDirection get lensDirection => _lensDirection;

  /// The most recent model output (may be null before the first window).
  GestureResult? get lastPrediction => _lastPrediction;

  /// True when the last completed 32-frame window failed the threshold —
  /// drives the red "not recognized" indicator.
  bool get lastWindowFailed => _lastWindowFailed;

  /// Wall-clock ms of the last inference, for the perf readout.
  double? get lastInferenceMs => _lastInferenceMs;

  /// Deduped, most-recent-5 accepted gestures (newest last).
  List<String> get recentGestures => List.unmodifiable(_recent);

  /// Full accepted-gesture text (deduped), space-joined.
  String get transcript => _transcript;

  // ------------------------------------------------------------------ model
  Future<void> loadModel({bool useNnapi = false}) async {
    if (_modelLoading || _engine.isLoaded) return;
    _modelLoading = true;
    _modelError = null;
    notifyListeners();
    try {
      await _engine.load(useNnapi: useNnapi);
      _nnapi = useNnapi;
    } catch (e) {
      _modelError = '$e';
      debugPrint('Model load failed: $e');
    } finally {
      _modelLoading = false;
      notifyListeners();
    }
  }

  /// Reloads the engine with the opposite execution provider (benchmark).
  Future<void> toggleNnapi() async {
    await disposeModel();
    await loadModel(useNnapi: !_nnapi);
  }

  Future<void> disposeModel() async {
    await _engine.dispose();
    _nnapi = false;
    _modelError = null;
    notifyListeners();
  }

  // ------------------------------------------------------------------ camera
  Future<void> startCamera() async {
    if (_cameraBusy) return;
    _cameraBusy = true;
    notifyListeners();
    try {
      await _camera?.dispose();
      _camera = null;

      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _modelError = 'No cameras found';
        return;
      }
      final description = cameras.firstWhere(
        (c) => c.lensDirection == _lensDirection,
        orElse: () => cameras.first,
      );

      // 720p-class input: close to the webcam resolution the model was
      // trained on, and cheap to downsample in the conversion pass.
      final controller = CameraController(
        description,
        ResolutionPreset.medium,
        imageFormatGroup: ImageFormatGroup.yuv420,
        enableAudio: false,
      );
      _camera = controller;
      await controller.initialize();
      if (_recognitionActive) {
        await _startImageStream();
      }
    } catch (e) {
      debugPrint('Camera init failed: $e');
    } finally {
      _cameraBusy = false;
      notifyListeners();
    }
  }

  Future<void> switchCamera() async {
    _lensDirection = _lensDirection == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    await startCamera();
  }

  Future<void> _startImageStream() async {
    final controller = _camera;
    if (controller == null) return;
    await controller.startImageStream(_onImageAvailable);
  }

  // ------------------------------------------------------------- recognition
  /// Starts/stops feeding the recognition pipeline.
  Future<void> toggleRecognition() async {
    final controller = _camera;
    if (controller == null) return;
    _recognitionActive = !_recognitionActive;
    if (_recognitionActive) {
      _buffer.clear();
      await _startImageStream();
    } else {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      _inferenceInFlight = false;
    }
    notifyListeners();
  }

  void _onImageAvailable(CameraImage image) {
    if (!_recognitionActive) return;
    Uint8List frame;
    try {
      frame = FrameConverter.yuv420ToRgb(image);
    } catch (e) {
      debugPrint('Frame conversion failed: $e');
      return;
    }
    _buffer.add(frame);
    if (_buffer.isFull && !_inferenceInFlight) {
      unawaited(_runInference());
    }
  }

  Future<void> _runInference() async {
    _inferenceInFlight = true;
    final frames = _buffer.peekAll();
    final sw = Stopwatch()..start();
    GestureResult? result;
    String? error;
    try {
      result = await _engine.predict(frames);
    } catch (e) {
      error = '$e';
      debugPrint('Inference failed: $e');
    }
    sw.stop();
    _inferenceInFlight = false;
    _lastInferenceMs = sw.elapsedMicroseconds / 1000.0;

    if (error != null) {
      _modelError = error;
      _lastWindowFailed = true;
    } else if (result != null) {
      // Success: clear the window (mirrors input_queue.clear()).
      _buffer.clear();
      _lastWindowFailed = false;
      _lastPrediction = result;
      _acceptGesture(result);
    } else {
      // Window completed below threshold: failed recognition.
      // The buffer is intentionally NOT cleared (mirrors the Python
      // reference, which only clears the queue on success); the next
      // incoming frame slides the oldest one out and re-triggers.
      _lastWindowFailed = true;
      _lastPrediction = null;
      HapticFeedback.mediumImpact();
    }
    notifyListeners();
  }

  /// Python `app.py` dedupe: ignore `"no"`/empty, skip consecutive repeats,
  /// keep the last 5, and grow the transcript.
  void _acceptGesture(GestureResult result) {
    final label = result.label;
    if (label.isEmpty || label == 'no') return;
    if (_recent.isNotEmpty && _recent.last == label) return;
    _recent.add(label);
    if (_recent.length > _maxRecent) _recent.removeAt(0);
    _transcript =
        _transcript.isEmpty ? label : '$_transcript $label';
  }

  /// Clears transcript + recent gestures (keeps the camera running).
  void clearTranscript() {
    _transcript = '';
    _recent.clear();
    notifyListeners();
  }

  // ----------------------------------------------------------------- dispose
  @override
  Future<void> dispose() async {
    final controller = _camera;
    if (controller != null) {
      try {
        if (controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
        await controller.dispose();
      } catch (e) {
        debugPrint('Camera dispose failed: $e');
      }
    }
    await _engine.dispose();
    super.dispose();
  }
}
