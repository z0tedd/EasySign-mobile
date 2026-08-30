# Handoff: RSL Sign — Device Testing & Perf Phase

_For a fresh agent picking up on 2026-08-24. Written after the verification goal completed. Read `@state-rsl-app.md` in this directory first — it has the verified project state, evidence, and open items; don't duplicate it, build on it._

## Context

- Working dir: `/home/z0tedd/Documents/graduate-diplom/draft-dart-app`
- Original plan (steps 1–7): `@handoff-rsl-app.md` (this directory). Steps 1–5 and 7 are **done and verified** (analyze clean, 21/21 tests, release APK built).
- **Step 6 (device testing & perf) is the remaining work.** As of 2026-08-23 no Android device was connected (`flutter devices` showed only the Linux desktop).
- Toolchain: Flutter 3.44.4 / Dart 3.12.2. Product spec: `../context/diplom.md`. Python reference: `../easy_sign/`.

## Build pitfalls already fixed (don't re-debug these)

- `compileSdk` is pinned to **36** in `android/app/build.gradle.kts`, and the onnxruntime plugin's hardcoded `compileSdkVersion 33` is overridden to 36 in `android/build.gradle.kts` (see comments there). Reverting either breaks `assembleRelease` with AAR-metadata errors.
- The release APK builds to `build/app/outputs/flutter-apk/app-release.apk` (80.7 MB — large because it ships arm64 + armeabi-v7a + x86_64 plugin libs and the 38.7 MB model stored uncompressed).

## What changed 2026-08-24 (first device pass → fixes landed)

User tested on **Pixel 8 Pro** and **OPPO A5 2020**: camera stuck on "Starting camera…", play/clear disabled, and the EP toggle produced chip error `code=1, message=model_builder.cc:493`. Full root-cause write-up: `@state-rsl-app.md` → "Device-bugfix session" section. Fixes landed: explicit CAMERA permission via `permission_handler` before camera enumeration; NNAPI→CPU auto-fallback on model load (raw ORT error goes to the new in-app log); **settings button + log window** (top-bar gear → bottom sheet with device/model/EP/camera status and a live log, Copy all / Clear); camera-error overlay with Retry; `OrtSessionOptions`/`OrtRunOptions` leak fixes. Label count reconciled: chip shows `Ready (1599 labels)`. `flutter analyze` clean, **29/29 tests**. Release APK rebuilt (arm64).

## What changed 2026-08-25 (second device log → fixes landed)

The in-app log dump from the round-1 APK confirmed round-1 fixes work on-device (model `Ready (1599 labels, CPU EP)`, 2 cameras, front/back init, NNAPI→CPU fallback on every toggle — now with detail `ANEURALNETWORKS_BAD_DATA, op = 19` (MUL), a systematic ORT 1.15.1 NNAPI limitation). Two new bugs found and fixed:

1. **Black preview** — `FittedBox(BoxFit.cover)` around `CameraPreview` collapsed the platform view to 0×0 (`RenderFittedBox` lays its child out with tight 0×0 constraints; verified in the Flutter 3.44.4 framework source). Fix: `CameraPreview` used directly (its internal `AspectRatio` fills the screen, letterboxed; front-camera mirror kept).
2. **`RangeError (length): …0..184270: 184271` on every frame** (both cameras; all frames dropped so inference never ran). 184271 is prime and matches no standard 4:2:0 plane size ⇒ the device delivers a plane buffer whose length ≠ `bytesPerRow × rows` (184271 = 184320−49; consistent with a 1280×720-class frame with a truncated 184271-byte chroma buffer at stride 1280 — under that layout the first OOB access is exactly index 184271). Fix in `frame_converter.dart`: index-clamped samplers + per-plane `_effectiveMaxRow` (bottom rows stretch instead of crashing) + **one-shot `Frame geometry: WxH Y(stride, bytes, px) U(...) V(...)` log line per unique layout** — the next device round will show the exact delivered geometry.

`flutter analyze` clean, **34/34 tests** (+5: broken-geometry regression incl. the exact 184271-byte case). Release APK rebuilt (arm64, 80,903,229 B). Full write-up: `@state-rsl-app.md` → "Device-bugfix round 2".

## Next tasks (in order)

1. **Re-test on device (human step)** — install the new `build/app/outputs/flutter-apk/app-release.apk` on Pixel 8 Pro (and ideally OPPO A5 2020) and verify:
   - **preview is visible now** (no longer black) — camera image fills the screen with letterbox bars; front camera mirrors
   - model loads (chip: `Ready (1599 labels)`); play/clear enabled
   - recognition actually runs: with the camera pointed at a hand, the center readout shows a gesture label + confidence %, transcript fills, ms-per-window badge counts up
   - front/back camera switch works
   - tap the EP toggle: brief `Loading model…` then back to Ready (NNAPI fails → CPU fallback)
   - **Settings → Logs: find the new `Frame geometry: …` line and copy the whole log (Copy all)** — it reveals the exact plane sizes/strides the device delivers; send it back if anything is still off (e.g. garbled bottom of the preview would indicate the truncated-buffer theory)
   - known-possible side effect: if the delivered buffer really is truncated, the bottom ~20% of the converted frame is stretched (not a crash) — the geometry log settles it
2. **Recognition test with real signs** — ideally from Slovo dataset clips (see `../easy_sign/` for how the Python app sourced test material). Confirm the ~3 gestures/sec target from the original handoff is achievable; watch the in-app ms-per-window badge.
3. **CPU vs NNAPI benchmark** — use the EP toggle button (disposes + reloads the engine). Record ms/window for both; NNAPI may fall back to CPU per-op for 3D convs on some devices — measure, don't assume (original handoff risk #2).
4. **Bottleneck check** — if sustained FPS or window latency misses target, per original handoff step 6.4: move YUV→RGB off the UI isolate or lower the capture preset (`ResolutionPreset.medium` in `lib/src/state/recognition_controller.dart`).
5. **Release re-verify** — after any changes: `flutter build apk --release --target-platform android-arm64`, install, confirm perf in release (AOT) vs debug.
6. **Housekeeping** (do at least the commit before anything else):
   - `git` has **0 commits on master**, everything untracked — create the initial commit as the baseline
   - consider filtering the extra ABIs out of the APK (80.7 MB → closer to the ~40 MB estimate)
   - release currently signs with debug keys (TODO in `android/app/build.gradle.kts`)

## Suggested skills

- `wizard` — for the device-connection steps (USB/adb) that only the human can do
- `diagnosing-bugs` — if the camera pipeline, NNAPI, or FFI misbehaves on device (original handoff's own suggestion for this phase)
- `code-review` — before the final release build, once device fixes land
- `tdd` — only if new pure-Dart logic is added (existing predict/ring-buffer/converter logic is already covered by the 21 tests)

## Environment notes

- No Android device/emulator was available in this environment; SDK at `/home/z0tedd/Android/Sdk` (platforms 33–36 installed)
- The Linux host is Arch; `flutter` is at `/usr/bin/flutter`
