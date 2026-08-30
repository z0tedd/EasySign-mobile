import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsl_sign/src/inference/label_map.dart';
import 'package:rsl_sign/src/log/app_log.dart';

void main() {
  group('AppLog', () {
    setUp(() => AppLog.instance.clear());

    test('records lines with timestamps, newest appended last', () {
      AppLog.instance.log('first');
      AppLog.instance.log('second');
      expect(AppLog.instance.entries.length, 2);
      expect(AppLog.instance.entries.first.text, 'first');
      expect(AppLog.instance.entries.last.text, 'second');
    });

    test('multi-line text becomes one entry per line', () {
      AppLog.instance.log('a\nb\nc');
      expect(AppLog.instance.entries.length, 3);
      expect(AppLog.instance.entries.map((e) => e.text).toList(),
          ['a', 'b', 'c']);
    });

    test('formatted line is HH:MM:SS + text', () {
      AppLog.instance.log('hello');
      final e = AppLog.instance.entries.single;
      expect(e.formatted, matches(RegExp(r'^\d{2}:\d{2}:\d{2} hello$')));
    });

    test('caps at maxEntries, dropping the oldest', () {
      for (var i = 0; i < AppLog.maxEntries + 50; i++) {
        AppLog.instance.log('line $i');
      }
      final entries = AppLog.instance.entries;
      expect(entries.length, AppLog.maxEntries);
      expect(entries.first.text, 'line 50');
      expect(entries.last.text, 'line ${AppLog.maxEntries + 49}');
    });

    test('clear empties the buffer', () {
      AppLog.instance.log('x');
      AppLog.instance.clear();
      expect(AppLog.instance.entries, isEmpty);
    });

    test('dump joins formatted lines oldest-first', () {
      AppLog.instance.log('one');
      AppLog.instance.log('two');
      final dump = AppLog.instance.dump();
      final lines = dump.split('\n');
      expect(lines, hasLength(2));
      expect(lines[0], endsWith('one'));
      expect(lines[1], endsWith('two'));
    });

    test('installHooks is idempotent', () {
      AppLog.installHooks();
      AppLog.installHooks();
      expect(AppLog.instance.entries, isEmpty);
    });
  });

  group('shipped label file', () {
    // Reconciles the 1598/1599 label-count question: the model head is
    // 1599-class and the file must yield exactly that many unique indices.
    test('RSL_class_list.txt parses to 1599 labels covering 0..1598', () {
      final content =
          File('assets/models/RSL_class_list.txt').readAsStringSync();
      final map = LabelMap.parse(content);
      expect(map.length, 1599);
      expect(map.labelFor(0), isNotNull);
      expect(map.labelFor(1598), isNotNull);
      expect(map.labelFor(1599), isNull);
    });
  });
}
