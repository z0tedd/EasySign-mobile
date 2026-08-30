# Task spec — 30.08.2026 (from `problems.md`)

**Audience:** a fresh agent. Each task is self-contained: read section 0 once,
then only the task you are executing. The user will review/adjust this file
before execution starts — **do not start executing from this file's existence.**

**Source of demand:** `problems.md` at the repo root. It is a **user file: do
not modify it** (line 1 says so). Its raw notes (Russian) are quoted per task.

```
### Проблемы:
#### Плохое логирования:
- Нет тайминга отслеживания окон window, для того, чтобы по времени можно было сопоставить жест при тестировании.
- Логирование не включает в себя попытки распознать логи, случаи с распознаванием отсутствия жестов (no), случаи с ошибкой распознования. Я думаю было бы еще круто дампить изображения, которые подаются на вход модели во время попытки распознать.
- В логах не написаны параметры запуска модели(threshold и т.д.)

#### Инференс:
- Инференс на CPU не очень работает(>1c на распознавания жестового окна)
- От поддержки NNAPI стоит отказаться, так как большинство телефонов его не поддерживает.

### Что нужно попробовать:
- Дополнить приложение выбором других моделей из onnx весов или torchscript
- Добавить возможность вынести инференс на удаленный сервер

### С чем нужно разобратся?
- Куда загружаются веса модели и как хранятся?
- Как работает инференс движка?
- Какие начальные параметры запуска?
```

Translation: bad logging (no per-window timing to correlate gestures by time;
attempts / "no" / error cases not logged; nice to have input-image dumps; model
launch params like threshold not in logs); CPU inference is slow (>1 s per
32-frame window); drop NNAPI (most phones don't support it); try: model choice
from other ONNX weights or TorchScript, remote-server inference; investigate:
where weights are stored, how the engine works, what the launch params are.

**Task order and dependencies:**

```
Task 1 (logging)  ──►  Task 2 (CPU perf, builds on Task 1 timing)
Task 3 (drop NNAPI)   (independent, small — do early)
Task 4 (model choice) ──►  Task 5 (remote inference reuses the backend abstraction)
Task 6 (organize .llm_history)  — LAST, must reflect the finished state
```

---

## 0. Shared context (verified against the code on 2026-08-30)

### 0.1 Project

- `rsl_sign` (app id `ru.rsl.rsl_sign`) — Russian Sign Language (RSL/РЖЯ)
  gesture→text recognizer, **Flutter, Android arm64**, fully on-device/offline.
  Target users: deaf/hard-of-hearing people (product spec: `../context/diplom.md`).
  Port of the Python reference `../easy_sign/` (ai-forever/easy_sign).
- Working dir: `/home/z0tedd/Documents/graduate-diplom/draft-dart-app`.
  Host: Arch Linux, `flutter` at `/usr/bin/flutter`, Android SDK at
  `/home/z0tedd/Android/Sdk`. **No Android device is attached to the dev
  machine** — on-device checks are human steps (test devices so far:
  Pixel 8 Pro, OPPO A5 2020).
- Pipeline (mirrors the Python reference):

  ```
  camera (front/back, ResolutionPreset.medium ≈ 720p-class, YUV_420_888)
    → YUV→RGB 224×224 single-pass bilinear BT.601      [lib/src/pipeline/frame_converter.dart]
    → 32-frame ring buffer (FIFO; oldest dropped)      [lib/src/pipeline/frame_ring_buffer.dart]
    → when full and no inference in flight:
        build [1,3,32,224,224] float32 tensor (UI isolate) → ORT session.runAsync
        (plugin isolate) → softmax → top-1 → threshold 0.5   [lib/src/inference/*]
          ≥ thr: accept label, clear buffer, grow transcript
          <  thr: "not recognized" + HapticFeedback.mediumImpact, buffer keeps sliding
    → dedupe consecutive repeats, filter label "no"    [lib/src/state/recognition_controller.dart]
  ```

### 0.2 Toolchain & verification

- Flutter 3.44.4 / Dart 3.12.2, AGP 9.0.1, Kotlin 2.3.20, Gradle 9.1.0 wrapper.
  `compileSdk` is **pinned to 36** in `android/app/build.gradle.kts` and the
  onnxruntime plugin's hardcoded `compileSdkVersion 33` is overridden to 36 in
  `android/build.gradle.kts` — **do not revert either** (AAR-metadata checks).
  `android/gradle.properties` carries Flutter-3.44.4-mandatory flags
  (`android.newDsl=false`, `android.builtInKotlin=false`,
  `kotlin.suppressGradlePluginWarnings=DeprecatedKotlinAndroidPlugin`) — see
  `.llm_history/explain.md` §1 for why; don't "clean them up".
- Verify after every task: `flutter analyze` (expect: no issues),
  `flutter test` (expect: all green; 34 tests = 33 unit + 1 widget, 5 files in
  `test/`), and for UI/build-affecting changes
  `flutter build apk --release --target-platform android-arm64`
  (output: `build/app/outputs/flutter-apk/app-release.apk`, currently
  80,903,229 B; it is large because it ships arm64 + armeabi-v7a + x86_64
  plugin libs and the 38.7 MB model uncompressed; release is signed with debug
  keys — TODO in `android/app/build.gradle.kts`).
- Git: branch `master`, 4 commits as of 2026-08-30
  (`c96b618` first iteration 08-24, `c343024` "third iteration",
  `7d21972` add problems.md, `9654a07` "Агент" — all 08-24..08-30).
  Make one short commit per task.

### 0.3 File map

```
lib/
  main.dart                          entry: AppLog.installHooks(), MultiProvider (controller + AppLog)
  src/inference/
    gesture_result.dart              GestureResult(label, confidence)
    label_map.dart                   LabelMap: parses RSL_class_list.txt (idx<TAB>label)
    predict.dart                     softmax + argmax + threshold (pure, well tested)
    inference_engine.dart            OrtSession load/predict; model + label asset paths; windowSize=32
  src/pipeline/
    frame_converter.dart             YUV_420_888→RGB 224×224 (bounds-safe samplers; one-shot geometry log)
    frame_ring_buffer.dart           32-frame FIFO (stores bare Uint8List frames)
  src/state/
    recognition_controller.dart      ChangeNotifier: camera + pipeline + model + recognition state
  src/ui/
    recognition_screen.dart          full-screen preview, overlays, bottom dock controls
    settings_sheet.dart              bottom sheet: status rows + live log viewer (Copy all / Clear)
  src/log/
    app_log.dart                     AppLog singleton: in-memory ring (400 lines), LogEntry(ts, text)
test/                                app_log_test, frame_converter_test, frame_ring_buffer_test,
                                     inference_test, widget_test
assets/models/S3D.onnx               38,759,623 B, 1599 classes (indices 0..1598)
assets/models/RSL_class_list.txt     1599 lines, idx<TAB>label, Cyrillic UTF-8, includes idx 14 = "no"
```

### 0.4 Key verified facts (so you don't have to re-derive them)

- **ORT plugin: `onnxruntime` 1.4.1 (bundled ONNX Runtime 1.15.1), FFI plugin,
  ~2 years old but verified working with Flutter 3.44.** Source lives at
  `~/.pub-cache/hosted/pub.dev/onnxruntime-1.4.1/` if you need to check APIs.
  Public Dart API relevant here:
  - `OrtEnv.instance.ptr` — env init (once; `init()` is not idempotent).
  - `OrtSession.fromBuffer(Uint8List, OrtSessionOptions)` **and**
    `OrtSession.fromFile(File, OrtSessionOptions)` — the file variant already
    exists (useful for Task 4).
  - `OrtSessionOptions`: `setIntraOpNumThreads(int)`, `setInterOpNumThreads(int)`,
    `setSessionGraphOptimizationLevel(GraphOptimizationLevel)`,
    `appendCPUProvider(CPUFlags.useNone|useArena)`, `appendNnapiProvider(NnapiFlags)`,
    `appendCoreMLProvider`, `appendXnnpackProvider()` (no flags).
  - `OrtSession.run(runOptions, inputs)` (synchronous) and
    `runAsync(runOptions, inputs)` — **runAsync passes input tensors by native
    pointer address into a dedicated spawned Dart isolate** where `run` executes
    (plugin `ort_isolate_session.dart`, uses `OrtSession.fromAddress` /
    `OrtValueTensor.fromAddress`). Consequence: **the tensor must be created on
    the caller (UI) isolate** — see next bullet.
  - `OrtValueTensor.createTensorWithDataList(list, shape)` **copies** the data
    into a fresh native `calloc` buffer (verified in `ort_value.dart`).
- **Per-window allocation cost on the UI isolate (Task 2 target):**
  `_buildInputTensor` (inference_engine.dart:159) allocates a Dart
  `Float32List` of 3·32·224·224 = 4,898,880 floats (**19.6 MB**) and does ~492k
  iterations; `createTensorWithDataList` then callocs + copies another
  **19.6 MB** — all on the UI isolate, every window. The actual ORT `Run` is
  already off-UI (plugin isolate). YUV→RGB conversion is also on the UI
  isolate (per frame).
- **`path_provider` is declared in `pubspec.yaml` but currently unused in
  `lib/`** (the comment already anticipates "benchmark dumps, logs") — use it
  for Task 1's image dumps. `image` ^4.9.2 (PNG encode) and `provider` ^6 are
  also already dependencies. `shared_preferences` is **not** a dependency
  (avoid adding new deps where a JSON file in the docs dir suffices).
- **AppLog** (`lib/src/log/app_log.dart`): singleton `ChangeNotifier`, in-memory
  ring capped at 400 lines, `LogEntry(DateTime, String)`, `formatted` =
  `HH:MM:SS text`, rendered in the settings sheet (newest at bottom) with
  **Copy all** (clipboard) and **Clear**. `AppLog.installHooks()` (called in
  `main()` before `runApp`) routes `debugPrint`, `FlutterError.onError`,
  `PlatformDispatcher.instance.onError` into it.
- **Current logging in the recognition path** (`recognition_controller.dart`):
  - exception in `predict` → `Inference failed: $e` (line ~290);
  - success → `Gesture accepted: "label" (confidence x.xx)` — **only inside
    `_acceptGesture`, so a window whose label is `"no"` or a consecutive
    duplicate produces NO log line at all**;
  - below-threshold window → **no log line at all** (only haptic + UI flash);
  - `lastInferenceMs` (Stopwatch around `predict`) feeds the perf badge only,
    never the log;
  - `InferenceEngine.load` logs byte count + EP + label count, but **not**
    threshold / window size / input shape / graph-opt level;
  - **no window identifier** — lines can't be correlated with specific gesture
    windows, and there are no per-frame timestamps anywhere
    (`FrameRingBuffer` stores bare `Uint8List`s).
- **NNAPI is a known dead end (user wants it dropped):** S3D.onnx is all 3-D
  conv (78 Conv ops, opset 14); ORT 1.15.1's NNAPI EP supports only rank-4
  Conv/Pool → on both test devices the native graph build fails
  (`ORT_NOT_IMPLEMENTED`, `model_builder.cc:493`; device log detail
  `ANEURALNETWORKS_BAD_DATA, op = 19` (MUL)). The app already auto-falls back
  NNAPI→CPU in `RecognitionController.loadModel`, which is why the UI toggle
  currently works but never actually runs NNAPI.
- **Camera init gotcha (already fixed, don't regress):** CAMERA permission is
  requested via `permission_handler` **before** `availableCameras()` because
  CameraX enumeration throws `SecurityException` until granted.
- **Preview gotcha (already fixed, don't regress):** `CameraPreview` must not
  be wrapped in `FittedBox` (0×0 layout trap) — see
  `recognition_screen.dart:_buildPreview` comment.
- **Frame geometry quirk (already made robust):** some devices deliver plane
  buffers whose length ≠ `bytesPerRow × rows` (Pixel 8 Pro: 184271-byte
  chroma buffer for a 1280×720-class frame). `FrameConverter` clamps all
  samplers + limits the bilinear row range, and logs one
  `Frame geometry: WxH Y(stride, bytes, px) U(...) V(...)` line per unique
  layout. Keep these tests green.
- **`.llm_history/` is fully git-ignored** (`.llm_history/.gitignore` = `*`).
  Its current contents: `explain.md` (Kotlin/AGP warning + UI button guide +
  S3D/labels explainer), `handoff-rsl-app.md` (original 7-step plan, 08-23),
  `handoff-rsl-app-device-testing.md` (device-testing handoff, 08-25),
  `state-rsl-app.md` (project state + two device-bugfix write-ups, 08-25).
  Several facts in them are now stale (see Task 6).

### 0.5 Conventions

- Code, comments, log lines: **English**. Cyrillic appears in labels.
- Pure logic (softmax/threshold/dedupe) is unit-testable in `test/` — follow
  the style of `inference_test.dart`.
- `RecognitionController` is the single source of truth (ChangeNotifier via
  `provider`); UI only reads it. Notify listeners after state changes.
- Native allocations (OrtSession/OrtRunOptions/tensors) must be released —
  the existing `finally`-release pattern in `inference_engine.dart` shows why
  (leaks were real, see state notes).
- Do not modify `problems.md`. Do not rewrite `.llm_history/` until Task 6.

### 0.6 Execution guidance

- Do tasks in the order 1 → 2 → 3 → 4 → 5 → 6 (3 can slip anywhere early).
- After each task: `flutter analyze` clean, `flutter test` all green, one git
  commit (message: `Task N: <short>`).
- When a task says "log", mean the in-app `AppLog` (visible in
  Settings → Logs, Copy all). No new logging infrastructure unless a task says so.
- On-device verification is a **human step**; tasks that need it mark the
  exact thing to check so the user can do it in one pass.

---

## Task 1 — Instrumented recognition logging

**Source note:** the "Плохое логирования" block (window timing; log attempts /
"no" / errors; input-image dumps; model launch params incl. threshold in logs).

### Current state (verified, see §0.4)

Only three log lines exist on the hot path: `Inference failed: …` (exception),
`Gesture accepted: "…" (confidence …)` (success that survives dedupe), and the
load line. Below-threshold windows are silent; successful `"no"` / duplicate
windows are silent; nothing identifies a window or its frame time span; the
32 input frames are discarded; threshold (const 0.5) and other launch params
are never logged.

### Spec

1. **Window identity + frame timestamps**
   - Extend `FrameRingBuffer` to store per-frame wall-clock timestamps
     (e.g. a small `Frame` record `{bytes, ts}`) while keeping the existing
     semantics (`add` drops oldest when full, `peekAll`, `clear`, `isFull`,
     `length`). Update `frame_ring_buffer_test.dart` accordingly.
   - Assign each completed 32-frame window a **monotonic `windowId`** (int,
     starts at 1, resets when recognition starts). The controller owns it.
2. **One log line per completed window — success, "no", or error.**
   Required fields: `windowId`; the **wall-clock span of the frames in the
   window** (first-frame ts → last-frame ts + span ms — this is what the user
   wants to correlate gestures by time); **inference ms**; the **raw model
   result before dedupe filtering** (label + confidence, or the best
   below-threshold class + its confidence); the **threshold in effect**.
   Suggested format (fields are normative, wording may be adjusted):
   ```
   Window #12 frames 14:02:11.310→14:02:12.204 (894 ms, 32f) infer=1187 ms OK "привет" 97.4% (thr 0.50)
   Window #13 frames 14:02:13.001→14:02:13.900 (899 ms, 32f) infer=1102 ms NO best="нога" 41.2% < 0.50
   Window #14 frames … infer=23 ms ERROR OrtStatus: code=1 …
   ```
   For OK windows whose label is then filtered by dedupe / `"no"`, append a
   marker (e.g. `deduped` / `no-label`) so the user sees the model *did* fire.
3. **Input-image dumps (toggle in settings, default OFF).**
   - New settings-sheet toggle "Save window images".
   - When on: for **every** window (OK/NO/ERROR) write a PNG **contact sheet**
     of the 32 frames (e.g. 8×4 grid of 224×224 cells → 1792×896 px) to
     `<path_provider getApplicationDocumentsDirectory()>/gesture_dumps/window_0012.png`
     (zero-padded id; the exact grid layout is up to you). Encode **off the UI
     isolate** (`runAsync`). Retention: keep the newest 50 files, delete
     older (or a "Clear dumps" button — pick one, keep it simple).
   - `path_provider` (already in pubspec, unused) + `image` (PNG encode).
   - Log the saved path on the window line (e.g. `dump=window_0012.png`).
4. **Model launch params.**
   - `InferenceEngine.load` must log, on load: model source (asset path or
     file path, Task 4) + byte size, EP, graph-opt level, **window size, input
     shape, threshold**.
   - **Make threshold user-tunable:** slider in the settings sheet
     (range 0.10–0.90, step 0.05, default 0.5). The controller holds the value
     and applies it per prediction (minimal change: pass it into `predict` /
     make it a settable field on the engine). Log changes:
     `Threshold set to 0.65`. Every window line carries the effective
     threshold (see format above).
5. **Tests:** unit-test the pure log-format helper (factor it out, e.g.
   `formatWindowLog(...)`), the timestamped ring buffer, and the dump filename
   convention. Keep `flutter analyze` clean.

### Acceptance

- `flutter analyze` clean; `flutter test` all green (34 existing + new).
- On-device (human check): a session with ≥3 gestures + one idle stretch
  produces one line per window, including below-threshold windows, with
  window ids and frame time spans; enabling "Save window images" produces
  `gesture_dumps/window_*.png` (adb-pullable); moving the threshold slider
  flips a borderline window between OK and NO and the change is logged.
- Log lines are copy-pasteable via the existing Copy all (they are — single
  line each; don't emit multi-line window logs).

### Out of scope

File-based log persistence, log levels, structured/JSON logs, per-frame
logging (one line per window).

---

## Task 2 — CPU inference speed (>1 s/window)

**Source note:** «Инференс на CPU не очень работает (>1c на распознавания
жестового окна)».

**Do after Task 1** (you want the per-window logging in place to prove
anything). Baseline to beat: **>1000 ms/window on CPU EP** (user measurement;
re-measure on-device before and after).

### Current state (verified, see §0.4)

- Per window, **on the UI isolate**: YUV→RGB is already per-frame on the UI
  isolate; then `_buildInputTensor` allocates a **19.6 MB** Dart
  `Float32List` + ~492k iterations; `createTensorWithDataList` callocs + copies
  **another 19.6 MB** — all UI-isolate work, every window.
- ORT `Run` already executes in the plugin's own isolate (runAsync by-address).
- Session is created with `GraphOptimizationLevel.ortEnableAll` only; **no
  intra/inter-op thread count set** (ORT defaults: intra = core count), no
  CPU-provider flags, no XNNPACK.

### Spec

1. **Per-window stage timing** (extend the Task 1 window line, don't replace
   it). Measure and report per window:
   - `conv=<ms>` — YUV→RGB cost as a **rolling average over the last 32
     frames** (EMA or similar; do NOT log per frame);
   - `tensor=<ms>` — Dart float-list build + `createTensorWithDataList`;
   - `ort=<ms>` — the `session.runAsync` span;
   - `decide=<ms>` — softmax/argmax (expected ≈0);
   - `total=<ms>` — first frame of the window entering the buffer → decision
     (or the predict span if simpler — document which).
   Example: `Window #15 … infer=1102 ms [conv=11.8 avg, tensor=47, ort=1049, decide=0.3] …`
2. **Move the tensor build off the UI isolate.** Two acceptable options —
   pick one and justify the choice in the commit message:
   - **(a) dedicated app inference isolate** (preferred): a long-lived
     `Isolate` owns the `OrtSession` (FFI is process-wide; the plugin itself
     re-attaches via `OrtSession.fromAddress`, so a session is usable in any
     isolate of the process). The UI isolate sends the 32 raw RGB frames
     (~4.9 MB, `SendPort`) and the inference isolate does
     `_buildInputTensor` + `session.run` (synchronous `run`, not `runAsync`)
     + `decide`, returning the `GestureResult?`. Goal: **between
     `onImageAvailable` and the next frame the UI isolate does only
     YUV→RGB + ring-buffer work**.
   - **(b) keep runAsync, reuse a pre-allocated tensor** across windows
     (avoid the 19.6 MB alloc+copy per window; the native side still copies
     — measure the gain first).
3. **ORT session options** (set from named constants in
   `inference_engine.dart`, all logged on load per Task 1):
   - `setIntraOpNumThreads(n)` — benchmark n ∈ {1, 2, 4, 8, 0=default}
     on-device; big.LITTLE thread affinity is **not** reachable through this
     plugin's API — note that if results are core-count-sensitive.
   - `appendCPUProvider(CPUFlags.useArena)` vs `useNone` — benchmark both.
   - `appendXnnpackProvider()` — XNNPACK EP is often the fastest ARM CPU path
     in ORT 1.15; **risk: the plugin's prebuilt `libonnxruntime.so` may not
     link XNNPACK** — treat as a benchmark toggle that logs the error and
     falls back to CPU (reuse the existing fallback machinery).
   - Whatever wins: record the measured ms/window per device in a comment at
     the constants and in `README.md` (a small "Performance" section).
4. **Optional experiment (report the result either way):** capture preset
   `ResolutionPreset.medium` → `low`. The converter already downsamples to
   224×224, so a lower capture resolution cuts per-frame conversion cost with
   (expected) negligible accuracy impact. Ship whichever wins; document.
5. **Acceptance**
   - The window line carries the stage breakdown (§1 format).
   - On-device (human benchmark): total ms/window **measurably below the
     >1000 ms baseline** on at least one test device; the log shows where the
     remaining time goes; the winning configuration is in a code comment +
     README with the measured numbers.
   - `flutter analyze` clean; `flutter test` green; no new jank in the UI
     (preview stays smooth while a window is building — human check).

### Out of scope

Model quantization, smaller window sizes, replacing the engine (Tasks 4/5),
moving YUV→RGB off the UI isolate (only if the timing proves it is the
bottleneck — then it becomes part of this task).

---

## Task 3 — Drop NNAPI support

**Source note:** «От поддержки NNAPI стоит отказаться, так как большинство
телефонов его не поддерживает.»

**Context (verified, see §0.4):** NNAPI EP fails to build the S3D graph on
both tested devices (systematic ORT 1.15.1 limitation for 3-D conv); the app
auto-falls back NNAPI→CPU, so the toggle is a pure benchmark affordance that
never actually runs NNAPI. User decision: remove it.

### Spec (concrete edit list)

- `lib/src/inference/inference_engine.dart`: drop `useNnapi` from `load()`,
  the `appendNnapiProvider` call, `wantNnapi`, and the `_isAndroid` helper if
  it becomes unused.
- `lib/src/state/recognition_controller.dart`: drop `_nnapi` field + `nnapi`
  getter, the NNAPI→CPU fallback block in `loadModel()` (keep: load, on
  failure set `_modelError` + log), `toggleNnapi()`; `loadModel()` loses its
  `useNnapi` parameter (update all call sites).
- `lib/src/ui/recognition_screen.dart`: remove the EP-toggle
  `IconButton` from the bottom dock (dock keeps: perf badge, start/stop,
  clear). Status chip: `Recognizing (NNAPI)`/`Recognizing (CPU)` →
  `Recognizing (CPU)` (keep the EP visible; it's the only one now).
- `lib/src/ui/settings_sheet.dart`: the `Execution provider` status row
  becomes static `CPU` (or is dropped — pick one).
- `README.md`: remove/annotate NNAPI mentions ("removed 30.08: ORT 1.15.1
  NNAPI EP cannot express 3-D conv; verified on Pixel 8 Pro + OPPO A5 2020").
- Tests + analyze must stay green; the 34-test suite should need no semantic
  changes (there is no NNAPI unit test today — verify by grep).

### Acceptance

`grep -rni "nnapi" lib/` returns no hits (or only the explanatory comment);
dock has 2 buttons + perf badge; on-device smoke: model loads, chip shows
`Ready (1599 labels)` then `Recognizing (CPU)`; commit made.

---

## Task 4 — Model choice: other ONNX weights / TorchScript

**Source note:** «Дополнить приложение выбором других моделей из onnx весов
или torchscript».

**Do after Task 1** (log lines must report which model is loaded) and **before
Task 5** (remote inference reuses the abstraction introduced here).

### Current state (verified)

Exactly one model, baked into the APK: `InferenceEngine.modelAsset =
'assets/models/S3D.onnx'` loaded via `rootBundle.load` → `OrtSession.fromBuffer`
(inference_engine.dart:82-93); labels from the asset
`assets/models/RSL_class_list.txt`. The plugin also offers
**`OrtSession.fromFile(File, options)`** (verified in plugin source) — file
models need no new loading mechanism.

### Spec

1. **Backend abstraction.** Introduce an interface (name up to you, e.g.
   `InferenceBackend`): `Future<void> load()`,
   `Future<GestureResult?> predict(List<Uint8List> frames32)`,
   `Future<void> dispose()`, plus metadata getters (display name, source
   description, `labelCount`, input shape, default threshold).
   `InferenceEngine` (ORT-from-asset) implements it with **unchanged
   behavior**. `RecognitionController` holds "the active backend" instead of a
   hardcoded `InferenceEngine`. (Keep the constructor injection
   `RecognitionController({InferenceEngine? engine})` working for tests —
   adapt it to the abstraction.)
2. **Model registry** — JSON file in the app documents dir, e.g.
   `<docs>/models/registry.json`: entries
   `{id, name, source: "asset"|"file", path, labelsFile, inputShape,
   defaultThreshold}`. The bundled S3D is a **built-in default entry**
   (source "asset") so the app works with zero setup.
   - Getting models onto the device (v1): **adb-push + scan** — the user
     pushes `<model>.onnx` and `<model>.txt` (label list, same format as
     `RSL_class_list.txt`) into a known dir (e.g. the app external files dir /
     docs dir `models/`), taps **Scan** in settings; the app lists discovered
     pairs and registers them. Download-from-URL is a **bonus** (second
     settings field), not required.
3. **UI (settings sheet):** a "Model" section — list of available models
   (name, source, label count), select → dispose current backend, load the new
   one through the existing load flow (`Loading model…` chip, failure →
   tap-to-retry). The Task 1 threshold slider applies to the active model
   (registry stores the default; the slider is a runtime override).
4. **Persistence:** the selected model id must survive an app restart
   (store it in the registry file or a tiny config JSON — **no new
   dependencies**; `shared_preferences` is not in pubspec today).
5. **TorchScript — decision point (document the decision in code comments +
   Task 6 notes):**
   - **Path A (runtime):** `pytorch_dart` on pub.dev (v0.2.3, Dart/libtorch
     FFI wrapper with an Android plugin class — verified via pub.dev API on
     30.08). Verify before adopting: can it load a TorchScript archive and run
     a 3-D-conv model on Android arm64; note it is early-stage (0.2.x,
     `com.example.*` package namespace) and libtorch adds ~50-100 MB to the
     APK unless loaded on demand.
   - **Path B (offline):** convert TorchScript→ONNX once with Python
     (`torch.onnx.export`, opset 14, no dynamic axes) and run the result
     through the existing ONNX backend — zero new runtime dependencies; cost
     is a one-off Python step for the user.
   - Ship the interface + at least one working path; a
     `TorchScriptBackend` stub with a clear "not yet wired" error is
     acceptable only if Path A/B verification shows neither is turnkey —
     document which and why.
6. **Acceptance**
   - Regression: bundled-model behavior identical (analyze, tests, on-device
     smoke) — the abstraction must not change what the UI sees.
   - On-device (human): a second ONNX file (any valid model with a matching
     label file — the same S3D pushed to disk is a fine test double) appears
     after Scan, loads from file, recognizes, and the load line reads
     `Model loaded: <name> (<file>, <N> labels, CPU EP, <ms>)` (per Task 1
     param logging); selection survives app restart.
   - TorchScript decision documented (Path A vs B vs "not yet").

### Out of scope

Model management niceties (delete/rename), per-model window sizes (the label
file + input shape are enough for v1), iOS.

---

## Task 5 — Remote-server inference

**Source note:** «Добавить возможность вынести инференс на удаленный сервер».

**Do after Task 4** (reuse the backend abstraction; the controller already
talks to "the active backend").

### Spec

1. **`RemoteBackend`** implementing the Task 4 interface:
   - Wire format (v1 — pick, document, and keep it dead simple): HTTP POST,
     body = the 32 frames as **raw RGB888 bytes concatenated**
     (32·224·224·3 = 4,898,880 B ≈ 4.67 MB) with `Content-Encoding: gzip`
     (or an explicit gzipped body ≈ 2.5-3 MB) and a small header
     `X-Window-Size: 32`. If you prefer a JSON envelope with base64, justify
     it in a comment (base64 inflates 4.67 MB → ~6.2 MB).
   - Response: `{"label": "привет", "confidence": 0.97, "label_index": 123}`
     (`label_index` optional; the backend maps through the active `LabelMap`
     only when the server returns an index without text).
   - **Settings sheet config:** server URL (text field), **backend selector**
     (on-device ONNX / remote / [TorchScript when wired]), timeout (default
     3000 ms), toggle **fall back to on-device on error** (default OFF —
     deterministic benchmarking first).
   - **Timing:** the Task 1 window line reports `net=<ms>` (round trip) and
     `ort=<ms>` is replaced by `remote=<ms>` for remote windows.
   - **Errors:** timeout / 4xx / 5xx / bad JSON → window `ERROR` line + the
     normal "not recognized" UI state (no crash, no uncaught async); with the
     fallback toggle ON, transparently rerun that window on-device and append
     `fallback=on-device` to the line.
2. **Reference server (recommended deliverable):** `server/` at the repo root —
   minimal FastAPI (or Flask) app that loads the same S3D model (plain
   `onnxruntime` Python or the `../easy_sign` code), implements the wire
   format, returns the JSON above. `README` in `server/` with
   `python server/app.py --port 8080` + the exact adb/URL setup for on-device
   testing (the device and the host must be on the same Wi-Fi; note Android's
   cleartext-HTTP allowance if the server uses plain `http://`).
3. **Acceptance**
   - On-device (human, Wi-Fi): with the reference server running, recognition
     works end-to-end through the remote backend; the window line shows
     `net=<ms>`; stopping the server exercises the error path (ERROR line,
     UI stable, no crash); on-device path regression-checks clean.
   - `flutter analyze` clean; tests cover the pure parts (request building /
     response parsing with fakes — no real HTTP in unit tests).

### Out of scope

Auth, TLS (v1 is LAN benchmarking), model upload/sync, server-side batching,
retries (single attempt + optional on-device fallback is enough).

---

## Task 6 — Organize `.llm_history/` notes

**Source note (user, this conversation):** after the fixes above, organize the
notes in `.llm_history`: **no duplication between notes, reflect the current
state of affairs, keep them short** (history of reasoning may stay, but
condensed/summarized), and **include a disclaimer that all this information is
approximate**. Also fold in verified answers to the three open questions in
`problems.md` («С чем нужно разобратся?»).

**Do last** — the notes must describe the finished state.

### Current state (verified 30.08; see §0.4)

Four notes, ~480 lines total, overlapping and partly stale:
`explain.md` (12.4 KB, Kotlin/AGP warning deep-dive + UI button guide + S3D /
label-file explainer), `handoff-rsl-app.md` (08-23 original plan; says the
project dir was "currently empty — needs flutter create" — long since false;
says "1598 classes" — it is **1599**), `handoff-rsl-app-device-testing.md`
(08-25 handoff; test counts "21/21" / "29/29" — stale), `state-rsl-app.md`
(08-25; says "Git: 0 commits" — master now has 4; "Step 6 entirely pending" —
still true, re-check). `.llm_history/` is git-ignored, so nothing here is in
VCS.

### Spec

1. **New file set** (you may adjust names, keep it ≤4 files + index):
   - `README.md` — index: one line per file + **the disclaimer**:
     "All information in `.llm_history/` is approximate and was last verified
     against the code on <date>; verify against the code before relying on it."
   - `state.md` — **current verified state**: pipeline summary, what is done
     (per task, with the git commit that landed it), open items (device
     re-test, APK size/ABI filtering, debug signing TODO, release re-verify),
     toolchain + build pins.
   - `decisions.md` — **condensed history of reasoning**: one short entry per
     decision (NNAPI dropped + why, compileSdk 36 + onnxruntime override,
     permission-before-enumeration, FittedBox 0×0 preview trap, 184271-byte
     truncated chroma buffer, Flutter-3.44 Kotlin/AGP flags, YUV→RGB on UI
     isolate v1, threshold 0.5 / window 32 / topk 1 from the Python
     reference). Each entry: 1-3 lines + the git commit that implements it.
     Drop the long derivations (e.g. the full 184271 arithmetic → 2-3 lines +
     commit pointer).
   - `questions.md` — the three `problems.md` questions answered **and
     verified against the code** (cite file:line or tests), plus any other
     open questions:
     1. **Where do model weights live / how are they stored?** — bundled: APK
        asset `assets/models/S3D.onnx` (38,759,623 B), `noCompress("onnx")`
        (android/app/build.gradle.kts) so it is mmap-ready; loaded at runtime
        via `rootBundle.load` → `ByteData` → `OrtSession.fromBuffer` (the
        plugin callocs a native copy — plugin `ort_session.dart`
        `fromBuffer`); **never extracted to disk**; the Dart `ByteData` is
        transient; labels come from an asset string into a `Map<int,String>`.
        After Task 4: file-based models live in the app docs dir
        (`<docs>/models/`) and are loaded via `OrtSession.fromFile`.
     2. **How does the inference engine work?** — `OrtEnv` singleton
        (`OrtEnv.instance.ptr`); `OrtSessionOptions` (graph-opt ALL + any
        Task 2 options); `OrtSession.fromBuffer`; input tensor
        `[1,3,32,224,224]` float32, channel-major, frames/255, built in Dart
        (`_buildInputTensor`); `runAsync` passes the tensor **by native
        pointer address** into a dedicated Dart isolate where `session.run`
        executes (plugin `ort_isolate_session.dart`); output `[1,1599]` →
        `softmax` → argmax → threshold → `GestureResult?`; tensor +
        `OrtRunOptions` released in `finally` (leak fixes). After Task 2:
        describe the final isolate layout.
     3. **Initial launch params?** — window 32, threshold 0.5 (user-tunable
        after Task 1), topk 1, input 224×224 RGB /255, EP CPU (NNAPI removed
        by Task 3), graph-opt ALL, intra/inter-op threads: whatever Task 2
        settled (record it), capture `ResolutionPreset.medium` (or `low` if
        Task 2 shipped that), minSdk 24, arm64.
   - **Old files:** move to `.llm_history/archive/` (the dir is git-ignored,
     so archiving costs nothing and keeps the originals until the user agrees
     to delete).
2. **Rules**
   - **No duplication:** each fact lives in exactly one file; cross-reference
     instead of repeating (the index in `README.md` points at the right file).
   - **Current state:** every "as of now" claim is re-verified for this task
     (fix the stale list above; re-run `flutter test` and record the real
     count).
   - **Short:** total ≤ ~150 lines (vs ~480 today).
   - **Disclaimer:** present in `README.md` and echoed as a one-liner header
     in each file ("approximate; last verified <date> by task 6").
   - `problems.md` stays untouched (it is a user file at the repo root, not
     in `.llm_history/` — but you may reference it).
3. **Acceptance**
   - New file set satisfies all rules; stale facts from the list above are
     fixed; old files archived; the three questions have code-cited answers;
     `git status` at the repo root is unchanged (dir is ignored).

---

## Cross-task notes

- **Threshold appears in Tasks 1, 4, 5, 6** — the Task 1 slider is the single
  runtime source; Tasks 4-5 read it, Task 6 documents it.
- **Window-log format is owned by Task 1**; Tasks 2/5 append stage fields to
  the same line — coordinate the format in one place (a single
  `formatWindowLog` helper).
- **Every task that touches model loading** keeps the load line from
  `InferenceEngine.load` informative (byte size, EP, labels, params) — it is
  the user's only window into model state.
- **Device re-test is one human pass** after Tasks 1-5: the user installs the
  new release APK, does: (1) a few gestures — collect the window log lines;
  (2) enable image dumps — collect a `gesture_dumps/window_*.png`; (3) move
  the threshold slider; (4) Task 2: read ms/window from the badge + logs;
  (5) Task 4: adb-push a model + Scan + select; (6) Task 5: run `server/`,
  point the app at it, toggle backend. List per-task "human check" items in
  the final summary the user receives.
