import 'dart:typed_data';

/// Builds the channel-major float32 window input `[C, T, H, W]` (C = 3).
///
/// Layout mirrors `InferenceEngine`'s original `_buildInputTensor`
/// (Python reference `easy_sign/model.py`): plane 0 holds every frame's
/// red channel, plane 1 green, plane 2 blue; within a plane the frames are
/// stacked oldest-first; pixel values are scaled by 1/255.
///
/// Pure (no FFI, no engine state) so the layout is unit-testable, and so it
/// can be called from the inference isolate (Task 2), where the 19.6 MB
/// allocation for a 32-frame 224x224 window no longer janks the UI.
Float32List buildChannelMajorInput(
  List<Uint8List> frames, {
  required int width,
  required int height,
  required int windowSize,
}) {
  final framePixels = width * height;
  final perChannel = framePixels * windowSize;
  final data = Float32List(3 * perChannel);
  final gOffset = perChannel;
  final bOffset = 2 * perChannel;
  for (var t = 0; t < windowSize; t++) {
    final frame = frames[t];
    final base = t * framePixels;
    for (var i = 0; i < framePixels; i++) {
      final p = i * 3;
      data[base + i] = frame[p] / 255.0;
      data[gOffset + base + i] = frame[p + 1] / 255.0;
      data[bOffset + base + i] = frame[p + 2] / 255.0;
    }
  }
  return data;
}
