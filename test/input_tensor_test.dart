import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/inference/input_tensor.dart';

void main() {
  group('buildChannelMajorInput', () {
    test('small window: channel-major layout and 1/255 scaling', () {
      // 2x2 window, 2 frames. f0: pixels (r,g,b) =
      //   (0,1,2) (3,4,5) (6,7,8) (9,10,11); f1: all 255.
      final f0 = Uint8List.fromList(
          [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
      final f1 = Uint8List(12)..fillRange(0, 12, 255);

      final data = buildChannelMajorInput(
        [f0, f1],
        width: 2,
        height: 2,
        windowSize: 2,
      );

      // [C=3, T=2, H=2, W=2] -> 3 * (2*2*2) = 24 floats.
      expect(data.length, 24);

      // R plane (offset 0): frame 0 first, then frame 1.
      expect(data[0], closeTo(0 / 255.0, 1e-6));
      expect(data[1], closeTo(3 / 255.0, 1e-6));
      expect(data[2], closeTo(6 / 255.0, 1e-6));
      expect(data[3], closeTo(9 / 255.0, 1e-6));
      expect(data[4], 1.0);
      expect(data[5], 1.0);
      expect(data[6], 1.0);
      expect(data[7], 1.0);

      // G plane (offset 8).
      expect(data[8], closeTo(1 / 255.0, 1e-6));
      expect(data[9], closeTo(4 / 255.0, 1e-6));
      expect(data[10], closeTo(7 / 255.0, 1e-6));
      expect(data[11], closeTo(10 / 255.0, 1e-6));
      expect(data[12], 1.0);
      expect(data[15], 1.0);

      // B plane (offset 16).
      expect(data[16], closeTo(2 / 255.0, 1e-6));
      expect(data[17], closeTo(5 / 255.0, 1e-6));
      expect(data[18], closeTo(8 / 255.0, 1e-6));
      expect(data[19], closeTo(11 / 255.0, 1e-6));
      expect(data[20], 1.0);
      expect(data[23], 1.0);
    });

    test('full model size: [1,3,32,224,224] shape and corner values', () {
      const width = 224;
      const height = 224;
      const windowSize = 32;
      const framePixels = width * height; // 50176
      const perChannel = framePixels * windowSize; // 1605632

      final frames = List.generate(windowSize, (t) => Uint8List(
          framePixels * 3)); // all zero
      // Frame 0, pixel (0,0): red = 255.
      frames[0][0] = 255;
      // Last frame, last pixel (row 223, col 223): blue = 255.
      final lastFrame = frames[windowSize - 1];
      final lastPixel = (framePixels - 1) * 3;
      lastFrame[lastPixel + 2] = 255;

      final data = buildChannelMajorInput(
        frames,
        width: width,
        height: height,
        windowSize: windowSize,
      );

      expect(data.length, 3 * perChannel); // 4816896
      // First element: R plane, frame 0, first pixel.
      expect(data[0], 1.0);
      // Last element: B plane, last frame, last pixel.
      expect(data[3 * perChannel - 1], 1.0);
      // Zero elsewhere in the sampled positions.
      expect(data[1], 0.0);
      expect(data[perChannel], 0.0); // first element of the G plane
      expect(data[2 * perChannel], 0.0); // first element of the B plane
    });
  });
}
