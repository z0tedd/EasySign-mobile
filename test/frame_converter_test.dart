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
  });
}
