import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// Debug dumps of the raw 32-frame window input as a PNG contact sheet
/// (8x4 grid of 224x224 cells) under `<docs>/gesture_dumps/`, written off
/// the UI isolate (Task 1 "Save window images").
class WindowDump {
  WindowDump._();

  static const int cellWidth = 224;
  static const int cellHeight = 224;
  static const int gridCols = 8;
  static const int gridRows = 4;

  /// Retention: keep the newest [maxKept] dumps, delete older ones.
  static const int maxKept = 50;

  static int get sheetWidth => gridCols * cellWidth; // 1792
  static int get sheetHeight => gridRows * cellHeight; // 896

  /// `window_0012.png` — the window id zero-padded to 4 digits, so the dump
  /// file name matches its `Window #12` log line.
  static String fileNameFor(int windowId) =>
      'window_${windowId.toString().padLeft(4, '0')}.png';

  /// Encodes [frames] (up to 8x4 RGB 224x224 frames, oldest first, laid out
  /// left-to-right / top-to-bottom) into a contact sheet and writes it to
  /// `<docs>/gesture_dumps/`. Returns the file name for the log line.
  ///
  /// PNG encoding runs in a fresh isolate via [Isolate.run] (the Dart-3.12
  /// successor of the old `dart:async` runAsync) so the UI stays smooth;
  /// [frames] is transferred to that isolate by copy.
  static Future<String> writeContactSheet({
    required int windowId,
    required List<Uint8List> frames,
  }) async {
    final fileName = fileNameFor(windowId);
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/gesture_dumps');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final png = await Isolate.run(() => encodeContactSheet(frames));
    await File('${dir.path}/$fileName').writeAsBytes(png);
    await _retainNewest(dir);
    return fileName;
  }

  /// Keeps only the [maxKept] newest dumps (by modification time).
  static Future<void> _retainNewest(Directory dir) async {
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => _isDumpName(f.path))
        .toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    for (final f in files.skip(maxKept)) {
      try {
        f.deleteSync();
      } catch (_) {
        // Retention is best-effort; the dump itself is already written.
      }
    }
  }

  static bool _isDumpName(String path) {
    final name = path.substring(path.lastIndexOf(Platform.pathSeparator) + 1);
    return name.startsWith('window_') && name.endsWith('.png');
  }

  /// Expands the RGB frames into a sheet-sized RGBA buffer and PNG-encodes
  /// it. Frame i is placed in grid cell (i ~/ [gridCols], i % [gridCols]),
  /// oldest first, left-to-right / top-to-bottom. Pure Dart (public for
  /// tests); production calls it via [Isolate.run].
  static Uint8List encodeContactSheet(List<Uint8List> frames) {
    final out = Uint8List(sheetWidth * sheetHeight * 4);
    final cells =
        frames.length < gridCols * gridRows ? frames.length : gridCols * gridRows;
    for (var i = 0; i < cells; i++) {
      final frame = frames[i];
      final n = frame.length < cellWidth * cellHeight * 3
          ? frame.length
          : cellWidth * cellHeight * 3;
      final col = i % gridCols;
      final row = i ~/ gridCols;
      for (var y = 0; y < cellHeight; y++) {
        var src = y * cellWidth * 3;
        // Sheet row (row*cellHeight + y) is gridCols cells wide.
        var dst =
            ((row * cellHeight + y) * gridCols + col) * cellWidth * 4;
        for (var x = 0; x < cellWidth && src + 2 < n; x++) {
          out[dst] = frame[src];
          out[dst + 1] = frame[src + 1];
          out[dst + 2] = frame[src + 2];
          out[dst + 3] = 255;
          src += 3;
          dst += 4;
        }
      }
    }
    final sheet = img.Image.fromBytes(
      width: sheetWidth,
      height: sheetHeight,
      bytes: out.buffer,
      numChannels: 4,
    );
    return img.encodePng(sheet);
  }
}
