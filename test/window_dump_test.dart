import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rsl_sign/src/pipeline/window_dump.dart';

void main() {
  group('WindowDump.fileNameFor', () {
    test('zero-pads the window id to 4 digits', () {
      expect(WindowDump.fileNameFor(1), 'window_0001.png');
      expect(WindowDump.fileNameFor(12), 'window_0012.png');
      expect(WindowDump.fileNameFor(9999), 'window_9999.png');
    });

    test('does not truncate ids beyond 4 digits', () {
      expect(WindowDump.fileNameFor(10000), 'window_10000.png');
    });

    test('sheet geometry is an 8x4 grid of 224x224 cells', () {
      expect(WindowDump.gridCols, 8);
      expect(WindowDump.gridRows, 4);
      expect(WindowDump.sheetWidth, 1792);
      expect(WindowDump.sheetHeight, 896);
    });

    test('retention keeps the newest 50 dumps', () {
      expect(WindowDump.maxKept, 50);
    });
  });

  group('WindowDump.encodeContactSheet', () {
    test('produces a 1792x896 PNG with the frames in grid order', () {
      // 32 solid-color frames: frame i has red channel = min(i * 8, 255).
      final frames = List<Uint8List>.generate(32, (i) {
        final v = (i * 8).clamp(0, 255);
        final bytes = Uint8List(224 * 224 * 3);
        for (var p = 0; p < bytes.length; p += 3) {
          bytes[p] = v;
        }
        return bytes;
      });
      final png = WindowDump.encodeContactSheet(frames);
      final sheet = img.decodePng(png);
      expect(sheet, isNotNull);
      expect(sheet!.width, 1792);
      expect(sheet.height, 896);

      // Cell (row, col) holds frame row * 8 + col.
      for (final (row, col, i) in [
        (0, 0, 0),
        (0, 7, 7),
        (3, 0, 24),
        (3, 7, 31),
      ]) {
        final px = sheet.getPixel(col * 224 + 112, row * 224 + 112);
        expect(px.r, (i * 8).clamp(0, 255), reason: 'cell $row,$col (frame $i)');
        expect(px.g, 0);
        expect(px.b, 0);
        expect(px.a, 255);
      }
    });
  });
}
