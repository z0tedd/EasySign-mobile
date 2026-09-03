import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:onnxruntime/onnxruntime.dart';

import 'input_tensor.dart';
import 'label_map.dart';
import 'predict.dart';

/// Task 2, option (a): a long-lived inference isolate that owns the whole
/// per-window hot path — the 19.6 MB float32 tensor build, the native
/// tensor copy, the synchronous ORT `Run`, and the softmax/argmax decision —
/// so the UI isolate only does YUV→RGB + ring-buffer work between frames.
///
/// Why the session is re-attached instead of created here: the model comes
/// from `rootBundle` (asset loading is only possible on the UI isolate), so
/// the native session is created there via `OrtSession.fromBuffer` and its
/// address is sent here. ORT FFI is process-wide, and the plugin's own
/// `runAsync` re-attaches in a spawned isolate via `OrtSession.fromAddress`
/// — the same mechanism. The wrapper held in this isolate is therefore
/// *borrowed*: dispose drops it without calling `release()` (the native
/// session is released by the UI-side `InferenceEngine` wrapper; releasing
/// from both would be a double free).
///
/// `AppLog` is deliberately not used in the isolate: its singleton is
/// per-isolate, so a line logged here would never reach the in-app log
/// window. Attach results come back over the protocol instead; per-window
/// errors ride the `PredictOutcome` onto the window log line.
///
/// Protocol (one in-flight prediction at a time — the controller guarantees
/// it with `_inferenceInFlight`):
///  UI → isolate:   `_AttachMessage` (once) / `_PredictMessage` /
///                  `_DisposeMessage`
///  isolate → UI:   `_AttachReply` (once) / `PredictOutcome` (always, even
///                  on error — the UI never hangs)
class IsolatedInference {
  Isolate? _isolate;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _subscription;
  SendPort? _isolateSendPort;
  Completer<PredictOutcome>? _pending;
  int _seq = 0;

  bool get isAttached => _isolate != null;

  /// Spawns the isolate, waits for the handshake, and hands over the native
  /// session [sessionAddress] (created on the UI isolate), the input tensor
  /// geometry and the label list text. Throws on spawn/attach failure; the
  /// caller releases the session then.
  Future<void> attach({
    required int sessionAddress,
    required String inputName,
    required String labelsText,
    required int width,
    required int height,
    required int windowSize,
  }) async {
    if (_isolate != null) {
      throw StateError('inference isolate already attached');
    }
    final receivePort = ReceivePort();
    final ready = Completer<void>();
    final subscription = receivePort.listen((message) {
      if (message is SendPort && !ready.isCompleted) {
        _isolateSendPort = message;
        ready.complete();
      } else if (message is _AttachReply) {
        final reply = _attachReply;
        if (reply != null && !reply.isCompleted) {
          if (message.ok) {
            reply.complete();
          } else {
            reply.completeError(
                StateError('inference isolate attach failed: ${message.error}'));
          }
        }
      } else if (message is PredictOutcome) {
        final pending = _pending;
        if (pending != null && !pending.isCompleted) {
          pending.complete(message);
        }
      }
    });
    _receivePort = receivePort;
    _subscription = subscription;

    Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        inferenceIsolateMain,
        receivePort.sendPort,
        debugName: 'RslInferenceIsolate',
      );
    } catch (e) {
      await _teardown();
      rethrow;
    }
    _isolate = isolate;

    try {
      await ready.future.timeout(const Duration(seconds: 10));
    } catch (e) {
      await _teardown();
      rethrow;
    }

    // Hand over the borrowed session handle + labels, and wait for the
    // attach result (fromAddress / label parse can fail in the isolate).
    final attachReply = Completer<void>();
    // Route the one-shot attach reply through the shared listener.
    _attachReply = attachReply;
    _isolateSendPort!.send(_AttachMessage(
      sessionAddress: sessionAddress,
      inputName: inputName,
      labelsText: labelsText,
      width: width,
      height: height,
      windowSize: windowSize,
    ));
    try {
      await attachReply.future.timeout(const Duration(seconds: 10));
    } catch (e) {
      await _teardown();
      rethrow;
    }
  }

  Completer<void>? _attachReply;

  /// Runs one 32-frame window in the isolate. [threshold] is the live
  /// acceptance threshold (UI-side slider, Task 1); the decision is made in
  /// the isolate so the UI never touches the output tensor.
  ///
  /// [timeout] guards against a wedged isolate: a window whose run does not
  /// finish in time surfaces as a window ERROR line instead of a frozen
  /// pipeline.
  Future<PredictOutcome> predict(
    List<Uint8List> frames,
    double threshold, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final sendPort = _isolateSendPort;
    if (sendPort == null) {
      throw StateError('inference isolate not attached');
    }
    final seq = ++_seq;
    final completer = Completer<PredictOutcome>();
    _pending = completer;
    sendPort.send(_PredictMessage(
      seq: seq,
      frames: frames,
      threshold: threshold,
    ));
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      if (identical(_pending, completer)) _pending = null;
      rethrow;
    }
  }

  /// Drops the borrowed session wrapper in the isolate, then kills it.
  /// Idempotent; safe to call when attach never completed.
  Future<void> dispose() async {
    final sendPort = _isolateSendPort;
    _pending = null;
    if (sendPort != null) {
      // Processed before the kill (FIFO on the same channel); it releases
      // no native memory, it only forgets the handle.
      sendPort.send(const _DisposeMessage());
    }
    await _teardown();
  }

  Future<void> _teardown() async {
    final isolate = _isolate;
    _isolate = null;
    _isolateSendPort = null;
    _pending = null;
    _attachReply = null;
    await _subscription?.cancel();
    _subscription = null;
    _receivePort?.close();
    _receivePort = null;
    isolate?.kill(priority: Isolate.beforeNextEvent);
  }
}

/// Raw window outcome + stage timings, as reported by the inference isolate.
///
/// [label]/[confidence]/[passed] are null when [error] is set. The timings
/// are null on the error path (only known when the window ran to completion
/// in the isolate).
class PredictOutcome {
  const PredictOutcome({
    required this.seq,
    this.label,
    this.confidence,
    this.passed,
    this.error,
    this.tensorMs,
    this.ortMs,
    this.decideMs,
  });

  final int seq;
  final String? label;
  final double? confidence;
  final bool? passed;
  final String? error;

  /// Tensor build (float list + native `OrtValueTensor`) in the isolate.
  final double? tensorMs;

  /// The synchronous `session.run` span in the isolate.
  final double? ortMs;

  /// Softmax + argmax + threshold decision in the isolate (expected ≈0).
  final double? decideMs;
}

// ---------------------------------------------------------------------------
// Protocol messages.
// ---------------------------------------------------------------------------

class _AttachMessage {
  const _AttachMessage({
    required this.sessionAddress,
    required this.inputName,
    required this.labelsText,
    required this.width,
    required this.height,
    required this.windowSize,
  });

  final int sessionAddress;
  final String inputName;

  /// Raw `idx<TAB>label` label list (the model asset text); the isolate
  /// parses it into a [LabelMap] for the per-window decision.
  final String labelsText;
  final int width;
  final int height;
  final int windowSize;
}

class _AttachReply {
  const _AttachReply({required this.ok, this.error});

  final bool ok;
  final String? error;
}

class _PredictMessage {
  const _PredictMessage({
    required this.seq,
    required this.frames,
    required this.threshold,
  });

  final int seq;
  final List<Uint8List> frames;
  final double threshold;
}

class _DisposeMessage {
  const _DisposeMessage();
}

// ---------------------------------------------------------------------------
// The inference isolate itself.
// ---------------------------------------------------------------------------

/// Isolate entry point (must be top-level for [Isolate.spawn]).
///
/// [sendPort] is the UI-isolate port this isolate replies on. The isolate
/// announces itself by sending its own receive port first, then processes
/// messages until killed.
Future<void> inferenceIsolateMain(SendPort sendPort) async {
  final receivePort = ReceivePort();
  sendPort.send(receivePort.sendPort);

  // Borrowed handle: the native session is owned by the UI-side
  // InferenceEngine wrapper (see class docs). Never `release()` it here.
  OrtSession? session;
  var inputName = '';
  var width = 0;
  var height = 0;
  var windowSize = 0;
  LabelMap labels = LabelMap.parse('');

  await for (final message in receivePort) {
    if (message is _AttachMessage) {
      try {
        session = OrtSession.fromAddress(message.sessionAddress);
        labels = LabelMap.parse(message.labelsText);
        inputName = message.inputName;
        width = message.width;
        height = message.height;
        windowSize = message.windowSize;
        sendPort.send(const _AttachReply(ok: true));
      } catch (e) {
        session = null;
        sendPort.send(_AttachReply(ok: false, error: '$e'));
      }
    } else if (message is _PredictMessage) {
      _runWindow(
        sendPort,
        message,
        session: session,
        labels: labels,
        inputName: inputName,
        width: width,
        height: height,
        windowSize: windowSize,
      );
    } else if (message is _DisposeMessage) {
      session = null;
    }
  }
  receivePort.close();
}

/// Runs one window in the isolate and always answers with a
/// [PredictOutcome] (error included), so the UI side never hangs.
void _runWindow(
  SendPort sendPort,
  _PredictMessage message, {
  required OrtSession? session,
  required LabelMap labels,
  required String inputName,
  required int width,
  required int height,
  required int windowSize,
}) {
  double tensorMs = 0;
  double ortMs = 0;
  double decideMs = 0;
  try {
    final s = session;
    if (s == null) {
      throw StateError('inference isolate not attached');
    }
    if (message.frames.length != windowSize) {
      throw ArgumentError(
          'expected $windowSize frames, got ${message.frames.length}');
    }

    // Stage 1: tensor build — the 19.6 MB Float32List plus the native
    // calloc+copy inside createTensorWithDataList (which also materializes
    // a boxed double list of the same size). Off the UI isolate.
    final tensorSw = Stopwatch()..start();
    final data = buildChannelMajorInput(
      message.frames,
      width: width,
      height: height,
      windowSize: windowSize,
    );
    final tensor = OrtValueTensor.createTensorWithDataList(
      data,
      [1, 3, windowSize, height, width],
    );
    tensorSw.stop();
    tensorMs = tensorSw.elapsedMicroseconds / 1000.0;

    // Stage 2: the ORT Run. Synchronous — this isolate is the session's
    // only consumer, so the plugin's by-pointer runAsync path (and its
    // per-run spawned isolate) is not needed.
    final runOptions = OrtRunOptions();
    final outputs = <OrtValue?>[];
    try {
      final ortSw = Stopwatch()..start();
      outputs.addAll(s.run(runOptions, {inputName: tensor}));
      ortSw.stop();
      ortMs = ortSw.elapsedMicroseconds / 1000.0;

      // Stage 3: softmax + argmax + threshold (expected ≈0).
      final decideSw = Stopwatch()..start();
      final first = outputs.isEmpty ? null : outputs.first;
      final value = first?.value;
      String label = '';
      double confidence = 0;
      bool passed = false;
      if (value != null) {
        // Output is a [1, numClasses] float tensor -> nested list.
        final logits = (value as List<List<double>>).first;
        final best = bestClass(logits, labels);
        label = best.label;
        confidence = best.confidence;
        passed = confidence >= message.threshold;
      }
      // (No output tensor = abnormal window: reported as below-threshold,
      // mirroring the pre-Task-2 null-return behavior.)
      decideSw.stop();
      decideMs = decideSw.elapsedMicroseconds / 1000.0;

      sendPort.send(PredictOutcome(
        seq: message.seq,
        label: label,
        confidence: confidence,
        passed: passed,
        tensorMs: tensorMs,
        ortMs: ortMs,
        decideMs: decideMs,
      ));
    } finally {
      for (final o in outputs) {
        o?.release();
      }
      tensor.release();
      runOptions.release();
    }
  } catch (e) {
    // Always answer: the UI awaits a PredictOutcome per request, so an
    // unhandled throw would freeze the recognition pipeline.
    sendPort.send(PredictOutcome(seq: message.seq, error: '$e'));
  }
}
