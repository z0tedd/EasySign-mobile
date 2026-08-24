import 'dart:typed_data';

import 'package:camera/camera.dart';

/// Converts camera YUV_420_888 frames to 224x224 RGB (BT.601) in a single
/// pass with bilinear downsampling.
///
/// The reference Python pipeline resizes full-resolution frames to 224x224
/// before inference; doing the resize during YUV->RGB conversion avoids an
/// intermediate full-resolution RGB buffer (see handoff step 3.2).
class FrameConverter {
  static const int outputSize = 224;

  /// Converts [image] (expected format group `yuv420`) to an RGB888 buffer
  /// of [outputSize]x[outputSize], row-major, 3 bytes per pixel.
  ///
  /// Supports the two YUV_420_888 layouts Android delivers:
  ///  - semi-planar NV21 (pixelStride 2, interleaved VU — the layout the
  ///    camera plugin documents as "NV21-compatible")
  ///  - planar I420 (pixelStride 1 per chroma plane)
  static Uint8List yuv420ToRgb(CameraImage image) {
    if (image.planes.length < 3) {
      throw ArgumentError('expected 3 planes (YUV_420_888), '
          'got ${image.planes.length}');
    }
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];
    if (yPlane.bytesPerPixel != 1) {
      throw ArgumentError('unsupported Y plane pixelStride '
          '${yPlane.bytesPerPixel}');
    }

    final srcW = image.width;
    final srcH = image.height;
    final semiPlanar = (uPlane.bytesPerPixel ?? 1) == 2;

    final yBytes = yPlane.bytes;
    final yRowStride = yPlane.bytesPerRow;
    final uBytes = uPlane.bytes;
    final uRowStride = uPlane.bytesPerRow;
    final vBytes = vPlane.bytes;
    final vRowStride = vPlane.bytesPerRow;

    // Per-channel pixel samplers at integer (row, col).
    late final int Function(int row, int col) sampleU;
    late final int Function(int row, int col) sampleV;
    if (semiPlanar) {
      // NV21: each 2-byte pair is [V, U].
      sampleU = (int r, int c) => uBytes[r * uRowStride + c * 2 + 1];
      sampleV = (int r, int c) => vBytes[r * vRowStride + c * 2];
    } else {
      // Planar I420.
      sampleU = (int r, int c) => uBytes[r * uRowStride + c];
      sampleV = (int r, int c) => vBytes[r * vRowStride + c];
    }

    final out = Uint8List(outputSize * outputSize * 3);
    final outSize = outputSize;
    final scaleX = srcW / outSize;
    final scaleY = srcH / outSize;

    for (var oy = 0; oy < outSize; oy++) {
      final fy = (oy + 0.5) * scaleY - 0.5;
      // Chroma is half-resolution in 4:2:0.
      final fcy = fy / 2;

      var outRow = oy * outSize * 3;
      for (var ox = 0; ox < outSize; ox++) {
        final fx = (ox + 0.5) * scaleX - 0.5;
        final fcx = fx / 2;

        final y = _bilinear(
          (int r, int c) => yBytes[r * yRowStride + c],
          fy,
          fx,
          srcH - 1,
          srcW - 1,
        );
        final u = _bilinear(sampleU, fcy, fcx, (srcH ~/ 2) - 1, (srcW ~/ 2) - 1);
        final v = _bilinear(sampleV, fcy, fcx, (srcH ~/ 2) - 1, (srcW ~/ 2) - 1);

        // BT.601 YUV -> RGB (matches cv2.cvtColor COLOR_YUV2RGB for 8-bit).
        final r = y + 1.402 * (v - 128.0);
        final g = y - 0.344136 * (u - 128.0) - 0.714136 * (v - 128.0);
        final b = y + 1.772 * (u - 128.0);

        out[outRow] = _clamp255(r);
        out[outRow + 1] = _clamp255(g);
        out[outRow + 2] = _clamp255(b);
        outRow += 3;
      }
    }
    return out;
  }

  /// Bilinear sampling of a byte-valued plane at fractional coordinates
  /// (pixel-center based), clamped to the plane bounds.
  static double _bilinear(
    int Function(int row, int col) px,
    double fy,
    double fx,
    int maxRow,
    int maxCol,
  ) {
    final fyc = fy < 0 ? 0.0 : (fy > maxRow ? maxRow.toDouble() : fy);
    final fxc = fx < 0 ? 0.0 : (fx > maxCol ? maxCol.toDouble() : fx);
    final y0 = fyc.floor();
    final x0 = fxc.floor();
    final y1 = y0 + 1 > maxRow ? maxRow : y0 + 1;
    final x1 = x0 + 1 > maxCol ? maxCol : x0 + 1;
    final wy = fyc - y0;
    final wx = fxc - x0;

    final tl = px(y0, x0).toDouble();
    final tr = px(y0, x1).toDouble();
    final bl = px(y1, x0).toDouble();
    final br = px(y1, x1).toDouble();
    final top = tl + (tr - tl) * wx;
    final bot = bl + (br - bl) * wx;
    return top + (bot - top) * wy;
  }

  static int _clamp255(double v) =>
      v < 0 ? 0 : (v > 255 ? 255 : v.round());
}
