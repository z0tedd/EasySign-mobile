# RSL Sign

Russian Sign Language (РЖЯ) gesture → text recognizer for quick offline
communication. Target users are deaf/hard-of-hearing people (e.g. a deaf taxi
driver showing signs to a hearing passenger); the app turns signs into text on
screen, entirely on-device.

Built from the Python reference implementation [`ai-forever/easy_sign`](https://github.com/ai-forever/easy_sign)
(see `../easy_sign/`). Product context: `../context/diplom.md`.

## How it works

```
camera (front/back, 720p, YUV_420_888)
  → YUV→RGB 224×224 (single-pass, bilinear downscale, BT.601)
  → 32-frame ring buffer
  → S3D.onnx (ONNX Runtime, CPU EP by default / NNAPI toggle)
  → softmax → top-1 → threshold 0.5 → label | "not recognized"
  → dedupe consecutive repeats → transcript + last-5
```

This mirrors the Python pipeline (`easy_sign/utils.py` + `model.py` + `app.py`):

- 32-frame window, threshold 0.5, topk 1 (`easy_sign/configs/config.json`)
- on success the frame queue is cleared (mirrors `input_queue.clear()`);
  on failure it keeps sliding (oldest frame dropped)
- `"no"` labels and consecutive duplicates are filtered out
- a window that finishes below threshold gives haptic feedback
  (`HapticFeedback.mediumImpact`) — the "recognition failed" signal required
  by the diplom spec

## Model

- `assets/models/S3D.onnx` — S3D 3D-CNN, 38.7 MB, 1598 RSL classes
- `assets/models/RSL_class_list.txt` — `idx<TAB>label`, Cyrillic UTF-8
- input: `[1, 3, 32, 224, 224]` float32, frames/255, channel-major
- input/output tensor names are read from the session at runtime

## Layout

```
lib/
  main.dart                          app entry (provider + dark theme)
  src/inference/
    gesture_result.dart              label + confidence
    label_map.dart                   parses RSL_class_list.txt
    predict.dart                     softmax + argmax + threshold (pure, tested)
    inference_engine.dart            OrtSession load/predict (isolate via runAsync)
  src/pipeline/
    frame_converter.dart             YUV_420_888 → RGB 224×224 (tested)
    frame_ring_buffer.dart           32-frame FIFO (tested)
  src/state/
    recognition_controller.dart      ChangeNotifier: camera + pipeline + state
  src/ui/
    recognition_screen.dart          full-screen preview + overlays + controls
test/                                21 unit/widget tests
```

## Build & run

```bash
flutter pub get
flutter test
flutter analyze
flutter run                                    # debug on arm64 device
flutter build apk --release --target-platform android-arm64
```

Requirements: Android arm64 (abiFilters: arm64-v8a, armeabi-v7a), minSdk 24,
camera permission. NNAPI EP requires API 26+ (3D convs may fall back to CPU
per-op on some devices — benchmark, don't assume). `compileSdk` is pinned to
36 (`android/app/build.gradle.kts`) because `camera_android_camerax` requires
36+; the onnxruntime plugin's own hardcoded `compileSdkVersion 33` is bumped
in `android/build.gradle.kts` (its AAR metadata check fails against its
androidx dependencies otherwise).

## UI

- full-screen camera preview (front camera mirrored)
- large current-gesture readout with confidence %
- red "not recognized — try again" flash + haptic on failed windows
- selectable transcript + last-5 gesture chips
- controls: start/stop, camera switch, clear text, CPU/NNAPI EP toggle,
  ms-per-window perf badge
- status chip (tap to retry model load on failure)

## Known risks / open items

- `onnxruntime` plugin (v1.4.1, ORT 1.15.1) last published ~2 years ago —
  works with Flutter 3.44; fallback would be raw `dart:ffi` bindings
- Dart-side YUV→RGB runs on the UI isolate for v1; if it becomes the
  bottleneck, move it to an isolate or lower the capture preset
- model ships in the APK (~40 MB total; asset is `noCompress` so it can be
  mmap'd)
