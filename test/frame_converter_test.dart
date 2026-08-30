import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/pipeline/frame_converter.dart';

/// Builds a synthetic YUV_420_888 [CameraImage].
///
/// semiPlanar=true models the NV21 layout Android delivers: plane 1 is the
/// interleaved V,U buffer (V first) and plane 2 is the same buffer.
CameraImage syntheticImage({
  required int width,
  required int height,
  required int y,
  required int u,
  required int v,
  required bool semiPlanar,
  int? rowStridePad,
}) {
  final srcW = width;
  final srcH = height;
  final yLen = srcW * (srcH + (rowStridePad ?? 0));
  final yBytes = Uint8List(yLen)..fillRange(0, yLen, y);

  final chromaW = srcW ~/ 2;
  final chromaH = srcH ~/ 2;
  final uvBytes = Uint8List(chromaW * chromaH * 2);
  for (var i = 0; i < chromaW * chromaH; i++) {
    if (semiPlanar) {
      uvBytes[i * 2] = v; // NV21: V first
      uvBytes[i * 2 + 1] = u;
    } else {
      uvBytes[i] = u;
    }
  }

  List<CameraImagePlane> planes;
  if (semiPlanar) {
    planes = [
      CameraImagePlane(
          bytes: yBytes,
          bytesPerRow: srcW,
          bytesPerPixel: 1,
          height: srcH,
          width: srcW),
      CameraImagePlane(
          bytes: uvBytes,
          bytesPerRow: chromaW * 2,
          bytesPerPixel: 2,
          height: chromaH,
          width: chromaW),
      CameraImagePlane(
          bytes: uvBytes,
          bytesPerRow: chromaW * 2,
          bytesPerPixel: 2,
          height: chromaH,
          width: chromaW),
    ];
  } else {
    final uPlane = Uint8List(chromaW * chromaH);
    final vPlane = Uint8List(chromaW * chromaH);
    uPlane.fillRange(0, uPlane.length, u);
    vPlane.fillRange(0, vPlane.length, v);
    planes = [
      CameraImagePlane(
          bytes: yBytes,
          bytesPerRow: srcW,
          bytesPerPixel: 1,
          height: srcH,
          width: srcW),
      CameraImagePlane(
          bytes: uPlane,
          bytesPerRow: chromaW,
          bytesPerPixel: 1,
          height: chromaH,
          width: chromaW),
      CameraImagePlane(
          bytes: vPlane,
          bytesPerRow: chromaW,
          bytesPerPixel: 1,
          height: chromaH,
          width: chromaW),
    ];
  }

  return CameraImage.fromPlatformInterface(
    CameraImageData(
      format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
      planes: planes,
      width: srcW,
      height: srcH,
    ),
  );
}

void main() {
  group('FrameConverter.yuv420ToRgb', () {
    test('output is 224x224 RGB888', () {
      final img = syntheticImage(
          width: 1280, height: 720, y: 128, u: 128, v: 128, semiPlanar: true);
      final rgb = FrameConverter.yuv420ToRgb(img);
      expect(rgb.length, 224 * 224 * 3);
    });

    test('NV21 neutral gray maps to gray RGB', () {
      // Y=U=V=128 -> R=G=B=128 (U'=V'=0).
      final img = syntheticImage(
          width: 640, height: 360, y: 128, u: 128, v: 128, semiPlanar: true);
      final rgb = FrameConverter.yuv420ToRgb(img);
      for (var i = 0; i < rgb.length; i++) {
        expect(rgb[i], inInclusiveRange(126, 130),
            reason: 'byte $i should be ~128');
      }
    });

    test('NV21 red maps to red-ish RGB (BT.601)', () {
      // BT.601 red: Y=82, U=90, V=240 -> R~239, G~15, B~15.
      final img = syntheticImage(
          width: 640, height: 360, y: 82, u: 90, v: 240, semiPlanar: true);
      final rgb = FrameConverter.yuv420ToRgb(img);
      expect(rgb[0], inInclusiveRange(235, 242)); // R
      expect(rgb[1], inInclusiveRange(10, 20)); // G
      expect(rgb[2], inInclusiveRange(10, 20)); // B
    });

    test('I420 (planar) red matches NV21 result', () {
      final nv21 = FrameConverter.yuv420ToRgb(syntheticImage(
          width: 640, height: 360, y: 82, u: 90, v: 240, semiPlanar: true));
      final i420 = FrameConverter.yuv420ToRgb(syntheticImage(
          width: 640, height: 360, y: 82, u: 90, v: 240, semiPlanar: false));
      for (var i = 0; i < nv21.length; i++) {
        expect((nv21[i] - i420[i]).abs(), lessThan(2),
            reason: 'byte $i differs between NV21 and I420');
      }
    });

    test('dark luma (Y=16, U=V=128) maps to R=G=B~16 (full-range BT.601)', () {
      final img = syntheticImage(
          width: 320, height: 180, y: 16, u: 128, v: 128, semiPlanar: true);
      final rgb = FrameConverter.yuv420ToRgb(img);
      for (var i = 0; i < rgb.length; i++) {
        expect(rgb[i], inInclusiveRange(14, 18), reason: 'byte $i');
      }
    });

    // Generic builder with explicit per-plane strides and buffer lengths so
    // device-broken geometries (stride/buffer mismatch) can be modeled.
    CameraImage imageWithPlanes({
      required int width,
      required int height,
      required List<Uint8List> planes,
      required List<int> strides,
      List<int?> pixelsPerPlane = const [1, 2, 2],
    }) {
      return CameraImage.fromPlatformInterface(
        CameraImageData(
          format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
          planes: List<CameraImagePlane>.generate(
            3,
            (int i) => CameraImagePlane(
              bytes: planes[i],
              bytesPerRow: strides[i],
              bytesPerPixel: pixelsPerPlane[i],
            ),
          ),
          width: width,
          height: height,
        ),
      );
    }

    Uint8List filled(int length, int value) =>
        Uint8List.fromList(List<int>.filled(length, value & 0xFF));

    test('NV21 with padded stride but tight buffer does not crash', () {
      // Buffer tightly packed (stride == width) while the device reports a
      // padded rowStride: naive r*stride+c indexes past the buffer end.
      final w = 1280;
      final h = 720;
      final img = imageWithPlanes(
        width: w,
        height: h,
        planes: [
          filled(w * h, 128),
          filled(w * (h ~/ 2), 128),
          filled(w * (h ~/ 2), 128),
        ],
        strides: const [1288, 1288, 1288],
      );
      final rgb = FrameConverter.yuv420ToRgb(img);
      expect(rgb.length, 224 * 224 * 3);
      expect(rgb[0], 128);
    });

    test('Pixel 8 Pro geometry (184271-byte chroma) does not crash', () {
      // Replicates the on-device failure: a 1280x720 frame whose chroma
      // buffers are 184271 bytes (not the 460800 expected for 1280x360)
      // with rowStride 1280. Old code threw
      //   RangeError (length): Not in inclusive range 0..184270: 184271
      // on every frame.
      final w = 1280;
      final h = 720;
      final img = imageWithPlanes(
        width: w,
        height: h,
        planes: [
          filled(w * h, 128),
          filled(184271, 128),
          filled(184271, 128),
        ],
        strides: [w, w, w],
      );
      final rgb = FrameConverter.yuv420ToRgb(img);
      expect(rgb.length, 224 * 224 * 3);
      expect(rgb[0], 128);
      expect(rgb[1], 128);
      expect(rgb[2], 128);
    });

    test('short Y plane (stride overshoots buffer) does not crash', () {
      final w = 720;
      final h = 1280;
      // Y buffer holds ~256 stride rows instead of the 1280 rows the
      // nominal size implies (184320-49 bytes, the other observed shape).
      final img = imageWithPlanes(
        width: w,
        height: h,
        planes: [
          filled(720 * 256 - 49, 128),
          filled(w * (h ~/ 2), 128),
          filled(w * (h ~/ 2), 128),
        ],
        strides: [w, w, w],
      );
      final rgb = FrameConverter.yuv420ToRgb(img);
      expect(rgb.length, 224 * 224 * 3);
    });

    test('throws ArgumentError when fewer than 3 planes', () {
      final img = CameraImage.fromPlatformInterface(
        CameraImageData(
          format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
          planes: [
            CameraImagePlane(bytes: Uint8List(0), bytesPerRow: 0),
            CameraImagePlane(bytes: Uint8List(0), bytesPerRow: 0),
          ],
          width: 4,
          height: 4,
        ),
      );
      expect(() => FrameConverter.yuv420ToRgb(img), throwsArgumentError);
    });

    test('throws ArgumentError on unsupported Y pixelStride', () {
      final w = 16;
      final h = 16;
      final img = imageWithPlanes(
        width: w,
        height: h,
        planes: [
          filled(w * h, 128),
          filled(w * (h ~/ 2), 128),
          filled(w * (h ~/ 2), 128),
        ],
        strides: [w, w, w],
        pixelsPerPlane: const [2, 2, 2], // Y pixelStride 2 -> unsupported.
      );
      expect(() => FrameConverter.yuv420ToRgb(img), throwsArgumentError);
    });
  });
}
