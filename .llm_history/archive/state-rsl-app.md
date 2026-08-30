# Project State: RSL Sign (draft-dart-app)

_Last updated: 2026-08-25, by the device-bugfix round 2 (black preview + frame-conversion RangeError)._

## Identity

- **Project**: `rsl_sign` (app id `ru.rsl.rsl_sign`) — RSL gesture → text recognizer, Flutter
- **Working dir**: `/home/z0tedd/Documents/graduate-diplom/draft-dart-app`
- **Toolchain (installed)**: Flutter 3.44.4 stable / Dart 3.12.2, Gradle 9.1.0 wrapper, AGP 9.0.1, Kotlin 2.3.20
- **References**: original plan `@handoff-rsl-app.md` (this dir), product spec `../context/diplom.md`, Python reference `../easy_sign/`, docs `README.md`

## Status vs. handoff plan (7 steps)

| Step | Status | Evidence |
|---|---|---|
| 1. Scaffold (create, deps, model assets, minSdk/abi) | ✅ done | pubspec has camera, camera_android_camerax, onnxruntime 1.4.1, image, path_provider, provider; model + labels copied; minSdk 24, arm64-v8a enabled |
| 2. Inference engine (Dart) | ✅ done | `lib/src/inference/` — runtime tensor names, NNAPI toggle, `[1,3,32,224,224]` channel-major /255, softmax→top-1→0.5, isolate via `runAsync` |
| 3. Camera + frame pipeline | ✅ done | front/back switch, YUV_420_888→RGB 224×224 single-pass bilinear BT.601 (NV21+I420), 32-frame ring buffer, predict when full & idle |
| 4. Gesture state + text assembly | ✅ done | dedupe (skip `"no"`/repeats), transcript, last-5, `HapticFeedback.mediumImpact` on failed window |
| 5. UI | ✅ done | full-screen mirrored preview, big readout + confidence %, failed flash, transcript, last-5 chips, start/stop/switch/clear/EP-toggle, ms-per-window badge |
| 6. Device testing & perf | ⏳ **PENDING re-test — round-2 fixes landed 2026-08-25** (bounds-safe frame converter + geometry logging; preview sizing). Round 1 (2026-08-24) fixed camera init + NNAPI fallback + log window (confirmed working on device). Round 2 device log: black preview + `RangeError (length): …0..184270: 184271` on every frame | `flutter devices` shows only Linux desktop; root causes in "Device-bugfix round 2" section below |
| 7. Release build | ✅ done (this session, after fixes below) | `flutter build apk --release --target-platform android-arm64` → `build/app/outputs/flutter-apk/app-release.apk` (80,689,609 bytes, built 2026-08-23 23:47; sha1 in `app-release.apk.sha1` next to it) |

## Verification evidence (2026-08-25, after round-2 device-bugfix changes)

- `flutter analyze` — **No issues found**
- `flutter test` — **34/34 passed** (5 files in `test/`: inference/predict/label_map, ring buffer, frame converter [now 10 tests incl. broken-geometry regression], widget boot, `app_log_test.dart` incl. a test asserting the shipped label file parses to exactly 1599 labels 0..1598)
- Assets byte-identical to reference: `assets/models/S3D.onnx` (38,759,623 B) and `RSL_class_list.txt` (1599 lines) match `../easy_sign/` originals (`cmp`)
- APK inspection: model stored **uncompressed** (mmap-ready), `lib/arm64-v8a/libonnxruntime.so` (14.2 MB) present, label file present

## Changes made this session (build fixes)

1. `android/app/build.gradle.kts` — `compileSdk` pinned **36** (Flutter default 33 fails AAR-metadata checks: `camera_android_camerax` needs 36+, onnxruntime's androidx deps need 34+)
2. `android/build.gradle.kts` — `subprojects` override raising the **onnxruntime plugin's** hardcoded `compileSdkVersion 33` → 36 (its own `checkReleaseAarMetadata` fails otherwise; `afterEvaluate` is the only hook AGP accepts — `projectsEvaluated` is "too late to set compileSdk")
3. `README.md` — documented both pins

## Device-bugfix session (2026-08-24) — root causes + changes

User-reported on a **Pixel 8 Pro** and an **OPPO A5 2020**: "App has unusable state. Camera doesn't work, buttons too." + chip error `Model: code=1, message=model_builder.cc:493` after tapping the EP toggle (right button).

**Root cause 1 — camera never initialized.** `startCamera()` called `availableCameras()` before the CAMERA permission was granted. CameraX 1.6.1 enumerates via `CameraManager.getCameraIdList()` (`@RequiresPermission(CAMERA)`, verified in the AAR bytecode: `PipeCameraPresenceSource.fetchData` → `getCameraIdList()`), and the camera plugin only requests the permission inside `CameraController.initialize()` — unreachable until enumeration succeeds. Fresh install ⇒ SecurityException ⇒ `_camera` stays null ⇒ "Starting camera…" spinner forever, play/clear disabled.

**Root cause 2 — NNAPI EP cannot express the model.** `S3D.onnx` is all 3-D conv (78 Conv, opset 14). ORT 1.15.1's NNAPI EP supports only rank-4 Conv/Pool, Pad rank≤4, no ReduceMean builder → only Relu×77 + Concat×9 delegate to NNAPI, and one native `ANeuralNetworksModel_addOperation` fails (`code=1` = ORT_NOT_IMPLEMENTED, `model_builder.cc:493` = `ModelBuilder::AddOperation` note) during `OrtSession.fromBuffer`. Identical on both test devices ⇒ systematic ORT-vs-device issue, not a device quirk. (ORT 1.15.1 source verified in `/tmp/ort-115`; precedent: microsoft/onnxruntime #16224, #12979.)

**Root cause 3 (minor) — label count reconciled.** Label file has 1599 valid `idx\tlabel` lines, indices 0..1598, no dupes; model head is 1599-class ⇒ chip correctly shows **`Ready (1599 labels)`** (old code comment said 1598 — fixed).

**Changes:**
1. `pubspec.yaml` — added `permission_handler: ^11.4.0`.
2. `lib/src/log/app_log.dart` (new) — `AppLog` singleton ChangeNotifier: capped (400) in-memory log, `installHooks()` routes `debugPrint`/`FlutterError.onError`/`PlatformDispatcher.instance.onError` into it.
3. `lib/main.dart` — `AppLog.installHooks()` before `runApp`; app wrapped in `MultiProvider` (controller + `AppLog`).
4. `lib/src/state/recognition_controller.dart` — `startCamera()` now requests CAMERA via permission_handler before `availableCameras()` (granted/denied/permanently-denied all handled); new `cameraError` state (camera errors no longer pollute `_modelError`); `loadModel()` auto-falls back NNAPI→CPU on load failure (raw error logged, chip gets friendly text); `_nnapi` reflects the EP actually loaded; throttled frame-conversion failure logging; gesture-accept logging.
5. `lib/src/inference/inference_engine.dart` — fixed `OrtSessionOptions` leak on failed `fromBuffer` (now released); fixed `OrtRunOptions` leak per predict (now released in `finally`); logging at load points; label-count comment 1598→1599.
6. `lib/src/ui/settings_sheet.dart` (new) — settings window (bottom sheet): device info, model/EP/camera status, live log viewer (newest at bottom) with Copy all / Clear.
7. `lib/src/ui/recognition_screen.dart` — settings gear in top bar; centered camera-error card with Retry.
8. `test/app_log_test.dart` (new) — 8 tests (recorder + label-file reconciliation).

**Device notes:** Pixel 8 Pro = Tensor G3, OPPO A5 2020 = MediaTek (Android ~10). NNAPI is a benchmark toggle only; CPU is the sane default on ORT 1.15.1.

## Device-bugfix round 2 (2026-08-25) — black preview + RangeError

User's in-app log dump from the round-1 APK proved round-1 fixes work on-device (model `Ready (1599 labels, CPU EP, 179 ms)`, 2 cameras enumerated, front/back init, NNAPI→CPU fallback on every EP toggle — new detail `ANEURALNETWORKS_BAD_DATA, op = 19` (MUL) confirms a systematic ORT 1.15.1 NNAPI limitation, no code change needed). Two new bugs:

**Bug 1 — black preview.** `_buildPreview` wrapped `CameraPreview` in `FittedBox(fit: BoxFit.cover)`. `CameraPreview` (camera 0.12.0+2) builds an `AspectRatio` around a platform view; `RenderFittedBox.performLayout` lays its child out with **tight 0×0** `BoxConstraints()` (verified in Flutter 3.44.4 framework source), and `constrainSizeAndAttemptToPreserveAspectRatio(Size.zero)` returns `constrain(Size.zero)` = 0×0 under the Stack's loose constraints ⇒ the whole preview renders 0×0 ⇒ black, while the camera pipeline keeps running (init + analysis frames arrive — matches the log exactly). **Fix:** drop the `FittedBox`, let `CameraPreview`'s `AspectRatio` fill the screen (letterboxed, like the plugin's own example); `Transform.flip` for the front camera kept.

**Bug 2 — `RangeError (length): Invalid value: Not in inclusive range 0..184270: 184271` on every frame** (both cameras, 750+ in a row ⇒ all frames dropped, no inference ever ran). Established facts:
- Dart 3.12 prints that exact generic `(length)` message for OOB on `List` and typed data alike (verified with a test snippet) — the name is not a hint.
- 184271 is **prime** (184270 = 2×5×18427). No standard 4:2:0 plane size (tight or stride-aligned, any normal resolution) can be prime ⇒ the plane's `bytes` length is inconsistent with `bytesPerRow × rows`.
- `Plane.bytes` is a raw copy of the plane's ByteBuffer `remaining()` (camera 0.12.0+2 / camera_android_camerax 0.7.4+6, Java + Dart verified) — no Dart-side transformation.
- 184271 = 184320 − 49, and 184320 = 1280×144 = 720×256 = 360×512 ⇒ consistent with a 1280×720-class frame whose delivered plane buffer is truncated/odd (e.g. UV semi buffer 184271 B instead of 460800, stride 1280). Under that geometry the first OOB access is row 143, c 615 → index exactly 184271 — matches the log to the byte.
- **Fix (robust regardless of exact layout):** in `frame_converter.dart`, (a) every sampler clamps its index to `[0, bytes.length−1]`, (b) the bilinear coordinate space is limited to `_effectiveMaxRow = min(nominal, (len−1) ~/ stride)` per plane (bottom rows stretch instead of crashing on a truncated buffer), (c) **one-shot geometry logging**: the first frame of each unique layout logs `Frame geometry: WxH Y(stride, bytes, px) U(...) V(...)` to the in-app log window — the next device round will show the exact delivered layout.

**Changes:**
1. `lib/src/ui/recognition_screen.dart` — `_buildPreview`: removed `FittedBox(BoxFit.cover)` wrapper (comment explains the RenderFittedBox 0×0 trap).
2. `lib/src/pipeline/frame_converter.dart` — bounds-safe samplers, `_effectiveMaxRow`, `_logGeometryIfNeeded` (static `_loggedGeometry` dedupe), doc updated.
3. `test/frame_converter_test.dart` — +5 tests: generic `imageWithPlanes` builder; NV21 padded-stride/tight-buffer; **Pixel 8 Pro 184271-byte chroma regression**; short-Y-plane; `<3 planes` and `Y pixelStride≠1` ArgumentErrors.

**Still open on-device:** actual delivered geometry (now logged), whether the truncated buffer garbles the bottom of the frame, real-sign recognition rate, CPU perf.

## Open items / risks

- **Step 6 entirely pending**: model-load on device, Cyrillic rendering, real-sign recognition (~3 gestures/s target), CPU-vs-NNAPI benchmark
- APK is **80.7 MB** vs ~40 MB estimate: contains armeabi-v7a *and* x86_64 plugin native libs (from transitive AARs) next to the arm64 app code — consider filtering
- Release signed with **debug keys** (`TODO` in `android/app/build.gradle.kts`)
- **Git: 0 commits** on `master`, everything untracked — no baseline yet
- `onnxruntime` plugin v1.4.1 (ORT 1.15.1) is ~2 years old; known to work with Flutter 3.44 (verified this session)
- YUV→RGB runs on the UI isolate in v1 (documented in README; step 6.4 of the plan says move it if it's the bottleneck)
