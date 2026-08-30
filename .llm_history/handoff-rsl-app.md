# Handoff: RSL Sign Recognition Flutter App

## Context

Working dir: `/home/z0tedd/Documents/graduate-diplom`
Target project: `draft-dart-app/` (currently **empty** — needs `flutter create`)
Model source: `easy_sign/` (Python reference implementation, ai-forever/easy_sign)
Product requirements: `context/diplom.md` (deaf/hard-of-hearing users, quick sign→text communication, e.g. deaf taxi driver showing signs to a hearing passenger; must work offline; haptic feedback on failed recognition)

## Model facts (verified)

- `easy_sign/S3D.onnx` — 38.7 MB, S3D 3D-CNN
- Input: 32 frames of 224×224 RGB, normalized /255, shape `1×3×32×224×224` (float32)
- Output: 1598 RSL gesture classes (labels in `easy_sign/RSL_class_list.txt`, tab-separated `idx<TAB>label`, Cyrillic UTF-8)
- Config (`easy_sign/configs/config.json`): `window_size=32`, `threshold=0.5`, `topk=1`
- Reference pipeline (Python, `easy_sign/utils.py` + `model.py`): fill 32-frame queue → predict → softmax → top-1 → if max confidence < 0.5 → no gesture → else clear queue; UI dedupes consecutive identical gestures
- Desktop perf: ~3 gestures/sec on i5-6600 CPU. Modern phone CPU should match or beat this.
- Latency note: 32-frame window at 30 fps ≈ 1.07 s before first prediction.

## User decisions (already made)

- Camera: **switchable** front/back in UI
- Output: **text only** (no TTS in v1)
- Inference: **CPU EP first, NNAPI as optional optimization** (3D convs may fall back on some devices)
- Platform: **arm64 Android**, on-device inference, offline

## Implementation plan (step by step)

### Step 1 — Project scaffold
1. `flutter create --org ru.rsl --project-name rsl_sign --platforms android draft-dart-app` (run from `graduate-diplom/`)
2. Add deps: `camera`, `camera_android_camerax`, `onnxruntime` (v1.4.1, FFI plugin, Android arm64, API 21+), `image` (frame resize/convert), `path_provider`, a state package (`provider` or `riverpod`)
3. Copy `easy_sign/S3D.onnx` → `draft-dart-app/assets/models/S3D.onnx`, `easy_sign/RSL_class_list.txt` → `draft-dart-app/assets/models/RSL_class_list.txt`; register in `pubspec.yaml`
4. `android/app/build.gradle`: verify `minSdkVersion >= 21`, arm64-v8a abi enabled

### Step 2 — Inference engine (Dart)
1. `InferenceEngine` class:
   - `OrtEnv.instance.init()`
   - Load model: `rootBundle.load('assets/models/S3D.onnx')` → bytes → `OrtSession.fromBuffer`
   - `OrtSessionOptions`: CPU EP default; NNAPI toggle for benchmarking
   - Get actual input/output tensor names from session (don't hardcode)
2. `predict(List<Uint8List> frames32)`:
   - Build float32 tensor `[1,3,32,224,224]` (frames/255.0, channel-major)
   - `session.run` → softmax → top-1 → threshold 0.5 → label or null
3. Load labels map from `RSL_class_list.txt`
4. Run inference in a dedicated **isolate** (or `runAsync`) so UI doesn't jank

### Step 3 — Camera + frame pipeline
1. Camera controller with front/back switch; full-screen preview
2. `onImageAvailable` → YUV_420 → RGB 224×224 conversion (via `image` package; measure cost — if too slow, downscale first)
3. Ring buffer of 32 frames; when full and no inference in flight → run prediction → on success (confidence ≥ 0.5) clear buffer (mirrors Python `input_queue.clear()`)

### Step 4 — Gesture state + text assembly
1. Replicate Python dedupe: if pred not in `['no','']` and differs from last accepted gesture → append to transcript
2. State: current gesture, transcript string, last-5 gestures, confidence
3. Haptics: vibrate when a window finishes below threshold (recognition-failed feedback per diplom requirement)

### Step 5 — UI
- Full-screen camera preview
- Overlay: current gesture (large font), transcript, last-5 row
- Controls: camera switch, start/stop, confidence indicator
- Large readable text (target users are deaf/hard-of-hearing, tech-savvy)

### Step 6 — Device testing & perf
1. `flutter run` on arm64 device; verify Cyrillic labels render
2. Benchmark: ms per 32-frame window, sustained FPS, memory; compare CPU vs NNAPI EP
3. Test with real signs (ideally from Slovo dataset clips) — confirm ~3 gestures/sec achievable
4. If Dart-side YUV→RGB is the bottleneck, move resize/convert to native or reduce capture resolution

### Step 7 — Release build
- `flutter build apk --release --target-platform android-arm64`
- Install, re-verify perf on device (release vs debug JIT differences)

## Risks / open items

- `onnxruntime` plugin last published 2 years ago (v1.4.1) — verify compatibility with the Flutter/Dart version installed; fallback: raw `dart:ffi` bindings to `libonnxruntime.so`
- NNAPI 3D-conv fallback behavior is device-dependent — benchmark, don't assume
- 38.7 MB model in assets → APK ~40 MB (acceptable; alternative: first-run download)
- Exact input tensor name must be read from the session at runtime
- App/package name not yet decided (`ru.rsl.rsl_sign` assumed)

## Suggested skills for next agent

- `implement` — execute the plan above step by step
- `tdd` — for the inference engine (softmax/threshold/dedupe logic is pure Dart, easily unit-tested)
- `diagnosing-bugs` — if NNAPI/FFI or camera pipeline misbehaves on device
- `code-review` — after implementation, before release build
