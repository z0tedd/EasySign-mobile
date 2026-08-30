import 'dart:typed_data';

import 'package:camera/camera.dart';

import '../log/app_log.dart';

/// Converts camera YUV_420_888 frames to 224x224 RGB (BT.601) in a single
/// pass with bilinear downsampling.
///
/// The reference Python pipeline resizes full-resolution frames to 224x224
/// before inference; doing the resize during YUV->RGB conversion avoids an
/// intermediate full-resolution RGB buffer (see handoff step 3.2).
class FrameConverter {
  static const int outputSize = 224;

  /// Geometry string of the last layout that was logged, so the geometry is
  /// logged once per unique layout (front/back cameras may differ) instead
  /// of once per frame.
  static String? _loggedGeometry;

  /// Converts [image] (expected format group `yuv420`) to an RGB888 buffer
  /// of [outputSize]x[outputSize], row-major, 3 bytes per pixel.
  ///
  /// Supports the two YUV_420_888 layouts Android delivers:
  ///  - semi-planar NV21 (pixelStride 2, interleaved VU — the layout the
  ///    camera plugin documents as "NV21-compatible")
  ///  - planar I420 (pixelStride 1 per chroma plane)
  ///
  /// Device compatibility: some devices deliver plane buffers whose length
  /// does not match `bytesPerRow * rows` (observed on Pixel 8 Pro: a plane
  /// of 184271 bytes for a 1280x720 frame, `RangeError (length)` on every
  /// frame). To stay robust, every sampler clamps its index to the actual
  /// buffer bounds and the bilinear coordinate space is limited to the rows
  /// the buffer actually contains (worst case: bottom rows stretch instead
  /// of crashing). The layout is logged once per unique geometry so the
  /// exact device layout can be inspected from the in-app log window.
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

    _logGeometryIfNeeded(
      image,
      yRowStride: yRowStride,
      uRowStride: uRowStride,
      vRowStride: vRowStride,
    );

    // Rows actually present in each buffer (guards against devices whose
    // reported stride overshoots the delivered buffer).
    final yMaxRow = _effectiveMaxRow(yBytes.length, yRowStride, srcH - 1);
    final uMaxRow = _effectiveMaxRow(uBytes.length, uRowStride, srcH ~/ 2 - 1);
    final vMaxRow = _effectiveMaxRow(vBytes.length, vRowStride, srcH ~/ 2 - 1);

    // Per-channel pixel samplers at integer (row, col), index-clamped so a
    // stride/buffer mismatch can never throw a RangeError.
    final yLast = yBytes.length - 1;
    final uLast = uBytes.length - 1;
    final vLast = vBytes.length - 1;
    late final int Function(int row, int col) sampleY;
    late final int Function(int row, int col) sampleU;
    late final int Function(int row, int col) sampleV;
    sampleY = (int r, int c) {
      final i = r * yRowStride + c;
      return yBytes[i < 0 ? 0 : (i > yLast ? yLast : i)];
    };
    if (semiPlanar) {
      // NV21: each 2-byte pair is [V, U].
      sampleU = (int r, int c) {
        final i = r * uRowStride + c * 2 + 1;
        return uBytes[i < 0 ? 0 : (i > uLast ? uLast : i)];
      };
      sampleV = (int r, int c) {
        final i = r * vRowStride + c * 2;
        return vBytes[i < 0 ? 0 : (i > vLast ? vLast : i)];
      };
    } else {
      // Planar I420.
      sampleU = (int r, int c) {
        final i = r * uRowStride + c;
        return uBytes[i < 0 ? 0 : (i > uLast ? uLast : i)];
      };
      sampleV = (int r, int c) {
        final i = r * vRowStride + c;
        return vBytes[i < 0 ? 0 : (i > vLast ? vLast : i)];
      };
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

        final y = _bilinear(sampleY, fy, fx, yMaxRow, srcW - 1);
        final u = _bilinear(sampleU, fcy, fcx, uMaxRow, (srcW ~/ 2) - 1);
        final v = _bilinear(sampleV, fcy, fcx, vMaxRow, (srcW ~/ 2) - 1);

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

  /// Largest row index whose first byte is inside a buffer of [length] with
  /// the given [rowStride], capped at [maxRow] (the nominal plane rows-1).
  static int _effectiveMaxRow(int length, int rowStride, int maxRow) {
    if (rowStride <= 0 || length <= 0) return maxRow < 0 ? 0 : maxRow;
    final r = (length - 1) ~/ rowStride;
    return r < maxRow ? r : maxRow;
  }

  /// Logs the plane geometry once per unique layout. Cheap enough to run on
  /// every frame (a handful of int reads + a string compare).
  static void _logGeometryIfNeeded(
    CameraImage image, {
    required int yRowStride,
    required int uRowStride,
    required int vRowStride,
  }) {
    final planes = image.planes;
    final geo = '${image.width}x${image.height} '
        'Y(stride $yRowStride, ${planes[0].bytes.length}B, px ${planes[0].bytesPerPixel}) '
        'U(stride $uRowStride, ${planes[1].bytes.length}B, px ${planes[1].bytesPerPixel}) '
        'V(stride $vRowStride, ${planes[2].bytes.length}B)';
    if (geo == _loggedGeometry) return;
    _loggedGeometry = geo;
    AppLog.instance.log('Frame geometry: $geo');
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
