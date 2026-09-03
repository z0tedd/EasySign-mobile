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
  → YUV→RGB 224×224 (single-pass, bilinear downscale, BT.601)   [UI isolate]
  → 32-frame ring buffer
  → S3D.onnx (ONNX Runtime, CPU/XNNPACK EP)                     [inference isolate]
  → softmax → top-1 → threshold (default 0.5) → label | "not recognized"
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

- `assets/models/S3D.onnx` — S3D 3D-CNN, 38.7 MB, 1599 RSL classes
- `assets/models/RSL_class_list.txt` — `idx<TAB>label`, 1599 lines, Cyrillic UTF-8
- input: `[1, 3, 32, 224, 224]` float32, frames/255, channel-major
- input/output tensor names are read from the session at runtime

## Layout

```
lib/
  main.dart                          app entry (provider + dark theme)
  src/inference/
    gesture_result.dart              label + confidence (+ Task 2 stage timings)
    label_map.dart                   parses RSL_class_list.txt
    predict.dart                     softmax + argmax + threshold (pure, tested)
    input_tensor.dart                channel-major [C,T,H,W] float32 build (pure, tested)
    inference_engine.dart            OrtSession load + ORT option constants
    inference_isolate.dart           dedicated inference isolate (Task 2)
  src/pipeline/
    frame_converter.dart             YUV_420_888 → RGB 224×224 (tested)
    frame_ring_buffer.dart           32-frame FIFO (tested)
    conv_cost_tracker.dart           rolling 32-frame YUV→RGB cost average (tested)
    window_dump.dart                 per-window PNG contact sheets (Settings)
  src/log/
    app_log.dart                     in-app log window (Settings → Logs)
    window_log.dart                  window-line format (single owner, tested)
  src/state/
    recognition_controller.dart      ChangeNotifier: camera + pipeline + state
  src/ui/
    recognition_screen.dart          full-screen preview + overlays + controls
    settings_sheet.dart              threshold slider, EP toggle, logs
test/                                66 unit/widget tests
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
- settings sheet: acceptance-threshold slider (Task 1), per-window PNG dump,
  in-app log window with the per-window lines (Task 1 + Task 2 stages)
- status chip (tap to retry model load on failure)

## Performance (Task 2)

### Where each stage runs

Per completed window the log line (Settings → Logs) reports the stage
breakdown:

```
Window #12 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) infer=1187 ms \
[conv=11.8 avg, tensor=47, ort=1049, decide=0.3, total=1523] OK "привет" 97.4% (thr 0.50)
```

| Stage | What | Where |
|---|---|---|
| `conv` | YUV_420_888 → RGB 224×224 cost, rolling average over the last 32 frames (`avg` marker) | UI isolate |
| `tensor` | 19.6 MB float32 tensor build + native `OrtValueTensor` copy (the `createTensorWithDataList` path) | inference isolate |
| `ort` | the ONNX Runtime `Run` span | inference isolate |
| `decide` | softmax + argmax + threshold (expected ≈0) | inference isolate |
| `total` | first frame of the window entering the buffer → decision. Includes filling the remaining 31 frames plus the whole inference; the end-to-end number to compare against the baseline | both isolates |

The pre-Task-2 baseline was **>1000 ms per 32-frame window on CPU**
(user measurement, `infer=` field). `infer=` remains the wall-clock span of
`predict` (tensor + ort + decide + IPC), and `total` is the end-to-end
number that includes the window fill.

### ORT session options

`InferenceEngine` (named constants, `lib/src/inference/inference_engine.dart`)
applies them at load; the "Model loaded" log line reports the exact values in
effect (`intra=…`, `cpu-arena=…`, `xnnpack=…`), and all values are logged
once on load:

| Constant | Value | Meaning |
|---|---|---|
| `intraOpThreads` | `0` | ORT default (= core count). Benchmark {1, 2, 4, 8, 0} on-device: S3D is 78 convs, so intra-op threading is the relevant axis |
| `cpuUseArena` | `true` | ORT CPU arena allocator (per-Run freeing of conv temporaries) |
| `useXnnpack` | `true` | XNNPACK EP on top of CPU (per-op fallback); the plugin's `libonnxruntime.so` (ORT 1.15.1) is verified to contain the XNNPACK kernels. If missing at runtime, load logs it and continues CPU-only |

### Measured ms/window per device

Fill in after the device re-test pass (window lines in Settings → Logs):

| Device | Config (`intra`/`cpu-arena`/`xnnpack`) | `infer` | `total` |
|---|---|---|---|
| Pixel 8 Pro | default (`0`/`true`/`true`) | ____ | ____ |
| OPPO A5 2020 | default (`0`/`true`/`true`) | ____ | ____ |

### Camera capture resolution

Kept at `ResolutionPreset.medium` (720p-class). The conversion cost is
output-pixel-bound (it always produces 224×224), so `low` would only save
delivery bandwidth, not the measured `conv` cost; the benchmark experiment
result is "no change expected" and the knob stays `medium` until a device
pass says otherwise.

## Known risks / open items

- `onnxruntime` plugin (v1.4.1, ORT 1.15.1) last published ~2 years ago —
  works with Flutter 3.44; fallback would be raw `dart:ffi` bindings
- Dart-side YUV→RGB still runs on the UI isolate (it is cheap at ~10 ms/frame
  per the `conv` stage; the expensive parts moved to the inference isolate in
  Task 2) — if it ever becomes the bottleneck, move it to an isolate too or
  lower the capture preset
- model ships in the APK (~40 MB total; asset is `noCompress` so it can be
  mmap'd)
- on-device `infer`/`total` numbers are pending the human device pass
  (acceptance: total < 1000 ms on the test devices)
