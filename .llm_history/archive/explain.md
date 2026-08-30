# RSL Sign — Explanation Notes

Answers to: (1) the `Deprecated 'org.jetbrains.kotlin.android' plugin usage`
warning and how it was fixed, (2) what the main-screen buttons do, and
(3) what **S3D** / `S3D.onnx` and `RSL_class_list.txt` are.

---

## 1. The `Deprecated 'org.jetbrains.kotlin.android' plugin usage` warning

### What the warning says

> The `org.jetbrains.kotlin.android` plugin in project `:app` is no longer
> required for Kotlin support since AGP 9.0.
> Solution: Remove both `android.builtInKotlin=true` and `android.newDsl=false`
> from `gradle.properties`, then migrate to built-in Kotlin.

Starting with **Android Gradle Plugin (AGP) 9.0**, Android can compile Kotlin
"natively" (built-in Kotlin), so the separate Kotlin Gradle Plugin (KGP,
`org.jetbrains.kotlin.android`) is officially redundant. KGP therefore prints a
deprecation warning whenever it is applied to a project that uses AGP 9.0+.
It was reported once per Android project in this build (`:app` plus the six
Flutter plugin subprojects), and it also appeared in
`build/reports/problems/problems-report.html`.

### Why it shows up here at all

This project uses **Flutter 3.44.4** with **AGP 9.0.1**. Two facts collide:

1. **Flutter 3.44.4's Gradle plugin still needs the old AGP extension type.**
   It calls `project.extensions.findByType(BaseExtension::class.java)!!`
   (`FlutterPluginUtils.getLegacyAndroidExtension`). AGP 9.0's *new* DSL
   extension is not that legacy type, so with the new DSL the lookup returns
   `null` and the build throws a `NullPointerException`. That is why
   `android.newDsl=false` is required.

2. **Flutter 3.44.4's Gradle plugin applies `org.jetbrains.kotlin.android` to
   every AGP project** (the app and all plugin subprojects). With AGP 9.0's
   built-in Kotlin left **enabled** (the new default), AGP treats the separately
   applied KGP as a hard conflict and the build fails
   (`IllegalStateException: … no longer required for Kotlin support since AGP
   9.0`). That is why `android.builtInKotlin=false` is required.

So on Flutter 3.44.4 both flags are **mandatory** for a working build. But
applying `org.jetbrains.kotlin.android` to an AGP 9.0 project is exactly the
situation KGP deprecates — which is why the warning appears even though the
flags are needed. (Flutter's own tooling re-adds these two flags on every
`flutter build`/`flutter run` for 3.44.x, which is why they keep coming back.)

### The fix applied

Edited **`android/gradle.properties`** (the only file changed):

```properties
# Required by Flutter 3.44.4's Gradle plugin, which still uses the legacy
# AGP extension type (BaseExtension); AGP 9.0's new DSL extension breaks it.
android.newDsl=false
# Flutter 3.44.4's Gradle plugin applies the legacy org.jetbrains.kotlin.android
# plugin to every AGP project (app + all plugin subprojects). With AGP 9.0's
# built-in Kotlin (the default) that is a hard conflict, so opt out of it:
android.builtInKotlin=false
# Applying org.jetbrains.kotlin.android to an AGP 9.0 project also makes KGP
# emit a "Deprecated 'org.jetbrains.kotlin.android' plugin usage" warning.
# Suppress that one specific KGP diagnostic (by its internal id). On Flutter 3.47+
# all three lines above can be removed — see explain.md.
kotlin.suppressGradlePluginWarnings=DeprecatedKotlinAndroidPlugin
```

The new line uses KGP's built-in suppression property
`kotlin.suppressGradlePluginWarnings` (comma-separated list of KGP diagnostic
ids). The id `DeprecatedKotlinAndroidPlugin` is the internal name KGP assigns to
this specific diagnostic, and matching it suppresses the warning in **both**
the console log and the problems report, without touching build behaviour.

> Note: `DeprecatedKotlinAndroidPlugin` is a KGP-internal identifier (the
> simple name of KGP's diagnostic class). It is correct for the KGP version in
> use (2.3.20). If KGP is upgraded far in the future and the warning reappears,
> re-check the id against the KGP version.

### Verification

- A/B test on `./gradlew :camera_android_camerax:tasks`:
  - **without** the suppression line → 7 `Deprecated 'org.jetbrains.kotlin.android'`
    warnings (one per Android project).
  - **with** the suppression line → **0** warnings.
- `build/reports/problems/problems-report.html` now contains **14** diagnostics,
  all the unrelated Groovy property-syntax deprecations from the `onnxruntime`
  `compileSdk` override in `android/build.gradle.kts`. **Zero**
  `kotlin-android` entries remain (previously 21 = 7 kotlin-android + 14 Groovy).
- The pre-existing `:app:tasks` tail failure
  (`Toolchain installation '…java-17-openjdk' does not provide … [JAVA_COMPILER]`)
  is unchanged — it is a JRE-only JDK 17 on this machine, present at baseline
  too, and not caused by this fix.

### The "real" long-term fix (optional, later)

The warning's own recommendation — remove both flags and migrate to built-in
Kotlin — is only possible once Flutter's Gradle plugin handles built-in Kotlin.
Per Flutter's docs that requires **Flutter 3.47+** (latest stable 3.47.2). So
the clean permanent fix is:

1. Upgrade Flutter to 3.47.2.
2. Delete `android.newDsl=false` and `android.builtInKotlin=false`.
3. Delete the `kotlin.suppressGradlePluginWarnings` line.
4. Re-run the build and re-verify the problems report.

Until then, the current `gradle.properties` is the correct, minimal, verified
configuration for Flutter 3.44.4 + AGP 9.0.1.

---

## 2. What the main-screen buttons do

The whole app is one full-screen camera view (`RecognitionScreen`) with
overlays. The buttons, grouped by location:

### Top bar (top of the screen)

| Button | Icon | What it does |
|---|---|---|
| **Status chip** (wide, left) | varies | Not a normal button — a live status readout. Shows: `Loading model…` (amber) while the model loads; `Model: <error>` (red) on load failure — **tap it to retry the model load**; `Recognizing (NNAPI)` / `Recognizing (CPU)` (green) while actively recognizing; `Ready (<N> labels)` (white) when the model is loaded but recognition is paused; `Waiting…` (grey). |
| **Switch camera** | camera-switch | `switchCamera()` — flips between the **front** and **back** camera and re-initializes. Greyed out while a switch is in progress. (The front-camera preview is mirrored so it behaves like a mirror.) |
| **Settings & logs** | gear | Opens the **Settings bottom sheet**: a status summary (device, model, execution provider, camera) plus a **live in-app log viewer** with **Copy all** and **Clear** actions. |

### Camera-error overlay (only when the camera failed to start)

| Button | Icon | What it does |
|---|---|---|
| **Retry** | refresh | `startCamera()` — retries camera initialization after a failure (permission denied, init crash, no cameras). |

### Bottom control dock

| Button | Icon | What it does |
|---|---|---|
| **Start / Stop recognition** (large) | play / pause | `toggleRecognition()` — starts or stops the recognition pipeline (the camera image stream feeding the 32-frame window + inference). Play icon = start, pause icon = stop. Disabled until the camera is ready. |
| **Clear text** | delete-sweep | `clearTranscript()` — clears the accumulated transcript and the last-5 gesture chips. The camera keeps running. Disabled when the transcript is empty. |
| **CPU / NNAPI toggle** | chip / board | `toggleNnapi()` — reloads the ONNX model with the **opposite execution provider** (CPU ↔ NNAPI). This is a **benchmark switch** to compare on-device performance, not a quality setting. Disabled while the model is loading. |

### Non-button readouts (for reference)

- **Perf badge** (left of the controls) — shows inference time, e.g. `120 ms/window`
  (wall-clock milliseconds for one 32-frame prediction). Not clickable.
- **Current-gesture readout** (centre, large text) — the most recent recognized
  label plus its confidence %. Turns red with `not recognized — try again` when a
  32-frame window finishes below the 0.5 confidence threshold (the phone also
  gives a haptic buzz on that failure).
- **Last-5 chips** (horizontal row) — the five most recent accepted gestures.
- **Transcript** — the space-joined, de-duplicated recognized text; selectable so
  you can copy it.

---

## 3. What is S3D (`S3D.onnx`)?

**S3D** is the name of the **neural-network model** the app uses to recognize
gestures. `assets/models/S3D.onnx` (38.7 MB) is that model exported to the
**ONNX** format so it can run on-device.

- **Architecture:** an **S3D 3D-convolutional network**. "3D" means its
  convolutions operate over **space (height × width) and time (the sequence of
  frames) together**, so it reads a short video clip as a single 5-D input
  rather than a single image. That is what lets it recognize a *motion* (a sign)
  instead of a static pose.
- **Where it came from:** the open-source
  [`ai-forever/easy_sign`](https://github.com/ai-forever/easy_sign) project — a
  Russian Sign Language gesture recognizer. This Flutter app is a port of that
  Python reference (`easy_sign/utils.py` + `model.py` + `app.py`).
- **Input:** a clip of **32 consecutive camera frames**, each **224×224 RGB**,
  normalized to 0–1. As a tensor that is shape `[1, 3, 32, 224, 224]`
  (batch, channels, time, height, width), channel-major float32.
- **Output:** a probability (softmax) distribution over **1599 classes** — one
  score per possible RSL sign/word plus a special "no gesture" class.
- **How it runs here:** loaded via the `onnxruntime` FFI plugin
  (`OrtSession.fromBuffer`) and executed **on-device, offline**. By default it
  uses the **CPU execution provider**; the bottom-dock button can switch it to
  the **NNAPI** (Neural Processing Unit) provider for a speed benchmark.
  (The model is all 3-D convolutions, and ORT 1.15.1's NNAPI EP can't express
  most of them, so NNAPI is treated as an optional optimization — on some
  devices it falls back to CPU or even fails to load, in which case the app
  automatically falls back to CPU.)

### The full recognition pipeline (for context)

```
camera (front/back, 720p, YUV_420_888)
  → YUV→RGB 224×224 (single-pass bilinear downscale, BT.601)   [frame_converter.dart]
  → 32-frame ring buffer (FIFO; oldest frame dropped when full) [frame_ring_buffer.dart]
  → when the buffer is full and no inference is running:
        build [1,3,32,224,224] tensor → S3D.onnx via ONNX Runtime  [inference_engine.dart]
        → softmax → top-1 → if max confidence ≥ 0.5:
              accept the label, clear the buffer                    [predict.dart]
          else:
              "not recognized" + haptic buzz, keep sliding the buffer
  → de-duplicate consecutive repeats, filter the "no" label
  → grow the transcript + last-5 chips                             [recognition_controller.dart]
```

So S3D is the "brain": it turns a 32-frame video clip into "the user made sign
X with Y% confidence."

---

## 4. What is `RSL_class_list.txt`?

`assets/models/RSL_class_list.txt` is the **label list** for the S3D model —
the mapping from the model's output class **index** to the **human-readable
RSL label** (Cyrillic text).

- **Format:** UTF-8, one entry per line, tab-separated: `index<TAB>label`.
  Example lines:
  ```
  0	1
  3	2 часа
  13	makdonalds
  14	no
  800	носить
  ```
- **Contents:** **1599 lines**, indices **0…1598** — exactly matching the model's
  1599-class output head. That is **1598 actual RSL signs/words** (Cyrillic:
  words, numbers, phrases like `2 часа` = "2 o'clock", `makdonalds`, `носорог`,
  `ёжик`, …) **plus 1 special class `no`** (index 14) meaning "no gesture seen".
- **How it's used:** at model load, `LabelMap.parse` reads the file into a
  `Map<int, String>`. After the model returns logits, `predict.dart` takes the
  argmax index and looks up `labels[index]` to get the text shown on screen and
  appended to the transcript. The special `no` label (and empty labels) are
  filtered out before text assembly, and consecutive identical gestures are
  de-duplicated.

**RSL** itself = **Russian Sign Language** (Русский Жестовый Язык, РЖЯ) — the
sign language the model was trained to recognize.

In short: **`S3D.onnx` is the model that decides "which sign was made";
`RSL_class_list.txt` is the dictionary that translates the model's numeric
answer (a class index) into the actual word/gesture text you see.**
