# questions.md — `problems.md` questions, verified against code

> approximate; last verified 2026-08-31 by task 6 (full disclaimer: README.md)

The three «С чем нужно разобратся?» questions from `problems.md` (repo root; user file — don't edit), verified against the code on 31.08 (commit `f45573a`). Line numbers are current.

## 1. Куда загружаются веса модели и как хранятся? — where do weights live / how are they stored

- **Bundled in the APK** as asset `assets/models/S3D.onnx` (38,759,623 B), stored **uncompressed** via `noCompress("onnx")` (`android/app/build.gradle.kts:24`) so it is mmap-ready.
- At runtime: `rootBundle.load` → `ByteData` → `Uint8List` (`inference_engine.dart:82-84`) → `OrtSession.fromBuffer`, which **callocs a native copy** and calls `CreateSessionFromArray` (plugin `ort_session.dart:48-64`). **Never extracted to disk**; the Dart `ByteData` is transient; the session keeps its own native copy.
- Labels: asset `RSL_class_list.txt` → `LabelMap.parse` → `Map<int,String>` (`inference_engine.dart:104-105`, `label_map.dart:14-31`); 1599 entries, idx 0..1598, idx 14 = `no`.
- **After task 4 (not done):** file-based models live in the app docs dir (`<docs>/models/` + registry.json) and load via `OrtSession.fromFile` (plugin `ort_session.dart:32`).

## 2. Как работает инференс движка? — how does the inference engine work

- `OrtEnv.instance.ptr` once (`inference_engine.dart:69-73`); `OrtSessionOptions`: graph-opt **ALL** (`:76-77`), no intra/inter-op thread counts (ORT defaults), NNAPI only when toggled (`:78-80`); `OrtSession.fromBuffer` (`:93`); tensor names read from the session at runtime (`:101-102`).
- Per window: 32 RGB frames → `_buildInputTensor` (`:159-179`) builds float32 `[1,3,32,224,224]`, channel-major, /255, on the UI isolate; `createTensorWithDataList` copies it into a fresh native buffer (plugin `ort_value.dart:287`).
- `session.runAsync` (plugin `ort_session.dart:227-231`) → the plugin **spawns a dedicated Dart isolate** (`ort_isolate_session.dart:28`) and passes the tensor **by native pointer address** (`ort_isolate_session.dart:81`); ORT `Run` executes there.
- Output `[1,1599]` → stable softmax → argmax → threshold 0.5 → `GestureResult?` (`predict.dart:13-50`); tensor + `OrtRunOptions` released in `finally` (`inference_engine.dart:152-155`).
- **After task 2 (not done):** a dedicated app-side inference isolate owns the session (synchronous `run`), thread/arena/XNNPACK options + per-stage timing — see tasks 1–2 in `tasks_30_08.md`.

## 3. Какие начальные параметры запуска? — initial launch params

- window **32** (`inference_engine.dart:27`); threshold **0.5** (`inference_engine.dart:31`, `predict.dart:36`) — user-tunable slider lands with task 1 (not done); topk **1** (argmax only, `predict.dart:33-50`); input **224×224 RGB /255**, channel-major (`:25-26`, `:170-172`).
- EP **CPU** by default, NNAPI toggle pending removal (task 3); graph-opt **ALL** (`:76`); intra/inter-op threads **unset** (ORT defaults) — task 2 settles (not done).
- Capture `ResolutionPreset.medium` (~720p-class, YUV_420, front camera default) (`recognition_controller.dart:197-202`); **minSdk 24**; app `abiFilters` **arm64-v8a + armeabi-v7a** (`android/app/build.gradle.kts:33,39`).

## Other open questions

- Does the truncated chroma buffer (184271 B) garble the bottom rows? Next device pass: read the one-shot `Frame geometry:` line (Settings → Logs → Copy all).
- Is the ~3 gestures/sec target reachable on device? No on-device numbers yet (user report: CPU EP >1 s per window — task 2 baseline).
- «Что нужно попробовать»: other models (ONNX weights / TorchScript) + remote-server inference = tasks 4–5, not done.
