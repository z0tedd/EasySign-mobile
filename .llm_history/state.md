# state.md — current verified state

> approximate; last verified 2026-08-31 by task 6 (full disclaimer: README.md)

## Identity

- `rsl_sign` (id `ru.rsl.rsl_sign`) — RSL (РЖЯ) gesture → text recognizer; Flutter, Android arm64, fully on-device/offline. Target users: deaf/hard-of-hearing (product spec `../context/diplom.md`). Port of the Python reference `../easy_sign/`.
- Dir: `/home/z0tedd/Documents/graduate-diplom/draft-dart-app`. Host: Arch Linux; no device attached to the dev machine (test devices so far: Pixel 8 Pro, OPPO A5 2020).
- Git: branch `main`; Task 1 landed `ab0daca` (31.08); Task 2 (CPU perf) landed in the next commit (PR pending).

## Toolchain & build pins (why → decisions.md)

Flutter 3.44.4 / Dart 3.12.2 · AGP 9.0.1 · Kotlin 2.3.20 · Gradle 9.1.0 wrapper · compileSdk **36** pinned (`android/app/build.gradle.kts:12`) + onnxruntime plugin's hardcoded `compileSdkVersion 33` overridden to 36 (`android/build.gradle.kts:35`) — do not revert either · `android/gradle.properties` carries three Flutter-3.44/KGP lines — don't "clean them up" · `onnxruntime` plugin 1.4.1 (bundled ORT 1.15.1), pinned in pubspec · minSdk 24; app `abiFilters` arm64-v8a + armeabi-v7a.

## Pipeline (mirrors the Python reference)

```
camera (front/back, ResolutionPreset.medium, YUV_420)     recognition_controller.dart:197
  → YUV→RGB 224×224 single-pass bilinear BT.601, clamped samplers  frame_converter.dart
  → 32-frame ring buffer (FIFO; oldest dropped)               frame_ring_buffer.dart
  → [1,3,32,224,224] f32 tensor + ORT Run (sync) + decide in a dedicated inference isolate  inference_isolate.dart
     (session re-attached by address from the UI-side wrapper; Task 2)
  → window line carries stage breakdown [conv avg, tensor, ort, decide, total]  log/window_log.dart
  → dedupe + "no" filter, haptic on failed window            recognition_controller.dart:312-329
  → transcript + last-5; settings sheet w/ live log          ui/, log/app_log.dart
```

Engine mechanics + launch params: `questions.md`.

## What's done (commits, branch `main`)

- **v1 app** (handoff plan steps 1–5 + release build): engine, pipeline, UI, model + labels in assets, `noCompress("onnx")` — `c96b618` (2026-08-24).
- **Device bugfix rounds 1–2 + observability**: CAMERA permission before enumeration; NNAPI→CPU auto-fallback; FittedBox 0×0 preview fix; 184271-byte truncated-chroma fix (clamped samplers + one-shot geometry log); AppLog (400-line ring + debugPrint/error hooks); settings sheet with live log (Copy all / Clear); OrtSessionOptions/OrtRunOptions leak fixes; label count 1599; KGP warning suppression — `c343024` "third iteration" (2026-08-30).
- **`problems.md`** added — `7d21972` (2026-08-30) + one-line fix `9654a07`.
- **`.llm_history/` into VCS** — `f45573a` "upd" (2026-08-31). The dir is now *tracked* (older notes assumed it was ignored); its inner `.gitignore` is 1 byte and ignores nothing.
- **Task 1: instrumented recognition logging** — `formatWindowLog` (single owner of the window line), window ids, threshold slider, per-window PNG dumps, perf badge — `ab0daca` (31.08).
- **`tasks_30_08.md` tasks 2–5** (CPU perf / drop NNAPI / model choice / remote inference): tasks 3–5 not landed — verified: `grep -rni nnapi lib/` still hits, no backend abstraction, no `server/`. **Task 2 landed**: stage breakdown `[conv avg, tensor, ort, decide, total]` on the window line; dedicated inference isolate, option (a); ORT constants `intraOpThreads`/`cpuUseArena`/`useXnnpack`; CI workflow; on-device numbers pending human pass.
- Original handoff step 6 (device testing): rounds 1–2 device-confirmed; **re-test still pending** (open items below).

## Verified 2026-08-31

- `flutter analyze`: no issues. `flutter test`: **66/66** (Task 1 + Task 2 files: app_log, frame_converter, ring buffer, inference, input_tensor, conv_cost_tracker, window_log, widget).
- Assets byte-identical to `../easy_sign/` originals: `S3D.onnx` 38,759,623 B, label file 1599 lines (idx 0..1598).
- Release APK on disk: `build/app/outputs/flutter-apk/app-release.apk` **80,903,229 B** (built 2026-08-25) — matches current code; the only build-relevant file changed since is `android/gradle.properties` (08-28 KGP warning suppression, behaviour-neutral).

## Open items

- Tasks 1–5 per `tasks_30_08.md` (order: 1→2, 3 any time, 4→5, 6 last = this note set).
- **Device re-test (human pass)**: preview no longer black; recognition on real signs (~3 gestures/s target — no device numbers yet); capture the one-shot `Frame geometry:` line (Settings → Logs → Copy all) to settle the truncated-buffer question (`questions.md`).
- **APK size / ABI filtering**: 80.9 MB vs ~40 MB estimate — ships x86_64 + armeabi-v7a plugin libs (libonnxruntime.so: 14.2 MB arm64 / 9.8 MB v7a, plus dartjni/surface_util/image_processing) from transitive AARs; consider filtering.
- **Release signing**: debug keys (`TODO` `android/app/build.gradle.kts:45`) → re-verify release build after changes.
- Root `README.md` is stale (says 21 tests / 1598 classes; actually 34 / 1599) — fix or accept.
