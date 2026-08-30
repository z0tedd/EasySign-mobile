import 'package:flutter/foundation.dart';

/// One recorded log line.
class LogEntry {
  const LogEntry(this.timestamp, this.text);

  final DateTime timestamp;
  final String text;

  /// `HH:MM:SS text` — compact for the on-device log view.
  String get formatted {
    final t = timestamp.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)} $text';
  }
}

/// In-memory app-wide log recorder.
///
/// Singleton ([AppLog.instance]) so any layer (state, inference, global
/// error hooks) can write without wiring, and the settings log window can
/// observe it through the provider. Capped to [maxEntries] lines (oldest
/// dropped) to bound memory.
class AppLog extends ChangeNotifier {
  AppLog._();

  static final AppLog instance = AppLog._();

  static const int maxEntries = 400;

  final List<LogEntry> _entries = <LogEntry>[];

  /// All recorded lines (oldest first), unmodifiable.
  List<LogEntry> get entries => List.unmodifiable(_entries);

  /// Appends [text] (may contain newlines) and notifies observers.
  void log(String text) {
    final now = DateTime.now();
    for (final line in text.split('\n')) {
      _entries.add(LogEntry(now, line));
    }
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    if (hasListeners) notifyListeners();
  }

  /// Drops all recorded lines.
  void clear() {
    _entries.clear();
    if (hasListeners) notifyListeners();
  }

  /// All entries as copy-pasteable text (oldest first).
  String dump() => _entries.map((e) => e.formatted).join('\n');

  /// Installs global capture hooks exactly once: routes `debugPrint` output,
  /// framework errors and uncaught async errors into the recorder.
  ///
  /// Must be called before [runApp].
  static void installHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;

    debugPrint = _captureDebugPrint;

    FlutterError.onError = (FlutterErrorDetails details) {
      instance.log('FlutterError: ${details.exceptionAsString()}');
      final st = details.stack?.toString() ?? '';
      if (st.isNotEmpty) {
        instance.log(st.split('\n').take(6).join('\n'));
      }
      FlutterError.presentError(details);
    };

    // Uncaught async errors (e.g. platform-channel failures that escape a
    // try/catch). Returning false keeps the default handler engaged.
    PlatformDispatcher.instance.onError = (Object error, StackTrace st) {
      instance.log('Uncaught error: $error');
      instance.log(st.toString().split('\n').take(6).join('\n'));
      return false;
    };
  }

  static bool _hooksInstalled = false;

  static void _captureDebugPrint(String? message, {int? wrapWidth}) {
    if (message == null || message.isEmpty) return;
    instance.log(message);
  }
}
