import 'dart:io' show Platform;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../log/app_log.dart';
import '../state/recognition_controller.dart';

/// Opens the settings window (bottom sheet): device/model status and a live
/// in-app log viewer with copy/clear actions.
Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const SettingsSheet(),
  );
}

/// Settings window: status summary + scrollable application log.
class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<RecognitionController>();
    final appLog = context.watch<AppLog>();
    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      height: (screenHeight * 0.75).roundToDouble(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF101418),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          // Header.
          Row(
            children: [
              const Text(
                'Settings',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          // Status summary.
          _StatusRow(
            label: 'Device',
            value: Platform.operatingSystem == 'android'
                ? 'Android ${Platform.operatingSystemVersion} '
                    '(API ${Platform.version})'
                : Platform.operatingSystem,
          ),
          _StatusRow(
            label: 'Model',
            value: controller.modelLoading
                ? 'Loading…'
                : controller.modelError != null
                    ? 'Error: ${controller.modelError}'
                    : controller.modelReady
                        ? 'Ready (${controller.labelCount} labels)'
                        : 'Not loaded',
          ),
          _StatusRow(
            label: 'Execution provider',
            value: controller.nnapi ? 'NNAPI' : 'CPU',
          ),
          _StatusRow(
            label: 'Camera',
            value: controller.cameraReady
                ? 'Ready (${controller.lensDirection == CameraLensDirection.front ? 'front' : 'back'})'
                : (controller.cameraError ?? 'Starting…'),
          ),
          const SizedBox(height: 8),
          // Recognition settings (Task 1).
          const Text(
            'Recognition',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Text(
                'Acceptance threshold',
                style: TextStyle(fontSize: 13, color: Colors.white54),
              ),
              const Spacer(),
              Text(controller.threshold.toStringAsFixed(2),
                  style: const TextStyle(
                      fontSize: 13,
                      color: Colors.white70,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          Slider(
            min: 0.10,
            max: 0.90,
            divisions: 16, // step 0.05
            value: controller.threshold,
            onChanged: (v) => controller.setThreshold(v),
            onChangeEnd: (_) => controller.commitThreshold(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            title: const Text(
              'Save window images',
              style: TextStyle(fontSize: 14),
            ),
            subtitle: const Text(
              'PNG contact sheet per window (keep newest 50)',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
            value: controller.saveWindowImages,
            onChanged: (v) => controller.setSaveWindowImages(v),
          ),
          const SizedBox(height: 8),
          // Log header + actions.
          Row(
            children: [
              const Text(
                'Logs',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(
                      ClipboardData(text: appLog.dump()));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                            'Copied ${appLog.entries.length} lines'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                child: const Text('Copy all'),
              ),
              TextButton(
                onPressed: appLog.entries.isEmpty ? null : appLog.clear,
                child: const Text('Clear'),
              ),
            ],
          ),
          const Divider(height: 12),
          // Log body (newest at the bottom, auto-anchored there).
          Expanded(
            child: appLog.entries.isEmpty
                ? const Center(
                    child: Text('No log entries yet',
                        style: TextStyle(color: Colors.white38, fontSize: 13)),
                  )
                : ListView.builder(
                    reverse: true,
                    itemCount: appLog.entries.length,
                    padding: const EdgeInsets.only(bottom: 8),
                    itemBuilder: (context, index) {
                      // reverse list: index 0 is the newest (bottom).
                      final entry =
                          appLog.entries[appLog.entries.length - 1 - index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          entry.formatted,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            fontFamily: 'monospace',
                            color: Colors.white70,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: Colors.white38),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
