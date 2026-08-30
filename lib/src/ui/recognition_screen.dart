import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/recognition_controller.dart';
import 'settings_sheet.dart';

/// Full-screen camera preview with recognition overlays and controls.
class RecognitionScreen extends StatefulWidget {
  const RecognitionScreen({super.key});

  @override
  State<RecognitionScreen> createState() => _RecognitionScreenState();
}

class _RecognitionScreenState extends State<RecognitionScreen> {
  @override
  void initState() {
    super.initState();
    final controller = context.read<RecognitionController>();
    // Defer to after the first frame: loadModel/startCamera notify
    // listeners synchronously, which must not happen during build.
    // Async errors surface through the status chip (modelError) and logs.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(controller.loadModel());
      unawaited(controller.startCamera());
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<RecognitionController>();
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            _buildPreview(controller),
            _buildCameraErrorOverlay(controller),
            _buildTopBar(controller),
            _buildGestureOverlay(controller),
            _buildBottomArea(controller),
          ],
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  Widget _buildPreview(RecognitionController controller) {
    final camera = controller.camera;
    if (camera == null || !camera.value.isInitialized) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Starting camera…',
                style: TextStyle(color: Colors.white70, fontSize: 16)),
          ],
        ),
      );
    }
    // CameraPreview sizes itself to the largest aspect-correct box that fits
    // the constraints (letterboxed). Do NOT wrap it in FittedBox: RenderFittedBox
    // lays its child out with tight 0x0 constraints, which collapses the
    // platform view to 0x0 and leaves a black preview.
    final preview = CameraPreview(camera);
    // Mirror the front camera so it behaves like a mirror.
    if (controller.lensDirection == CameraLensDirection.front) {
      return Transform.flip(
        flipX: true,
        child: preview,
      );
    }
    return preview;
  }

  Widget _buildTopBar(RecognitionController controller) {
    return Positioned(
      top: 8,
      left: 8,
      right: 8,
      child: Row(
        children: [
          Expanded(
            child: _StatusChip(controller: controller),
          ),
          IconButton.filledTonal(
            tooltip: 'Switch camera',
            icon: Icon(controller.lensDirection == CameraLensDirection.front
                ? Icons.cameraswitch_outlined
                : Icons.cameraswitch),
            onPressed: controller.cameraBusy
                ? null
                : () => context.read<RecognitionController>().switchCamera(),
          ),
          IconButton.filledTonal(
            tooltip: 'Settings & logs',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => showSettingsSheet(context),
          ),
        ],
      ),
    );
  }

  /// Centered error card with a retry action, shown when the camera failed
  /// (permission denied, init crash, no cameras).
  Widget _buildCameraErrorOverlay(RecognitionController controller) {
    if (controller.cameraError == null ||
        controller.cameraReady ||
        controller.cameraBusy) {
      return const SizedBox.shrink();
    }
    return Center(
      child: Material(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_outlined,
                  color: Colors.white70, size: 32),
              const SizedBox(height: 10),
              Text(
                controller.cameraError!,
                style: const TextStyle(color: Colors.white, fontSize: 15),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () =>
                    context.read<RecognitionController>().startCamera(),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGestureOverlay(RecognitionController controller) {
    final prediction = controller.lastPrediction;
    final label = prediction?.label;
    final failed = controller.lastWindowFailed;
    final failedAndShown = failed && (label == null || label.isEmpty);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        decoration: BoxDecoration(
          color: failedAndShown
              ? Colors.red.shade900.withValues(alpha: 0.75)
              : Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label == null || label.isEmpty ? '—' : label,
              style: const TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (prediction != null)
              Text(
                'confidence ${(prediction.confidence * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 14, color: Colors.white70),
              ),
            if (failedAndShown)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'not recognized — try again',
                  style: TextStyle(fontSize: 14, color: Colors.redAccent),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Bottom dock: last-5 chips, transcript, perf badge and controls,
  /// anchored together so nothing overlaps.
  Widget _buildBottomArea(RecognitionController controller) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        color: Colors.black.withValues(alpha: 0.25),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Last-5 accepted gestures (newest rightmost).
            if (controller.recentGestures.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    children: [
                      for (final g
                          in controller.recentGestures.reversed.toList())
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Chip(
                            label: Text(g,
                                style: const TextStyle(
                                    fontSize: 13, color: Colors.white)),
                            backgroundColor: Colors.white10,
                            side: BorderSide.none,
                            padding: EdgeInsets.zero,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            // Transcript (grows, capped at 5 visible lines).
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 110),
              child: SingleChildScrollView(
                reverse: true,
                child: SelectableText(
                  controller.transcript.isEmpty
                      ? 'Recognized text will appear here'
                      : controller.transcript,
                  style: const TextStyle(
                    fontSize: 22,
                    height: 1.35,
                    color: Colors.white,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(height: 10),
            // Controls row.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _PerfBadge(controller: controller),
                const SizedBox(width: 12),
                IconButton.filled(
                  tooltip: 'Start/stop recognition',
                  iconSize: 32,
                  icon: Icon(controller.recognitionActive
                      ? Icons.pause_circle
                      : Icons.play_circle),
                  onPressed: controller.cameraReady
                      ? () => context
                          .read<RecognitionController>()
                          .toggleRecognition()
                      : null,
                ),
                const SizedBox(width: 12),
                IconButton.filledTonal(
                  tooltip: 'Clear text',
                  iconSize: 32,
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: controller.transcript.isEmpty
                      ? null
                      : () => context
                          .read<RecognitionController>()
                          .clearTranscript(),
                ),
                const SizedBox(width: 12),
                IconButton.filledTonal(
                  tooltip: controller.nnapi
                      ? 'EP: NNAPI — tap to use CPU'
                      : 'EP: CPU — tap to use NNAPI',
                  iconSize: 28,
                  icon: Icon(controller.nnapi
                      ? Icons.memory
                      : Icons.developer_board_outlined),
                  onPressed: controller.modelLoading
                      ? null
                      : () => context
                          .read<RecognitionController>()
                          .toggleNnapi(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Model/camera status readout in the top bar.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.controller});

  final RecognitionController controller;

  @override
  Widget build(BuildContext context) {
    final IconData icon;
    final String text;
    final Color color;
    if (controller.modelLoading) {
      icon = Icons.hourglass_top_rounded;
      text = 'Loading model…';
      color = Colors.amber;
    } else if (controller.modelError != null) {
      icon = Icons.error_outline;
      text = 'Model: ${controller.modelError}';
      color = Colors.redAccent;
    } else if (controller.recognitionActive && controller.modelReady) {
      icon = Icons.radio_button_checked;
      text = controller.nnapi ? 'Recognizing (NNAPI)' : 'Recognizing (CPU)';
      color = Colors.greenAccent;
    } else if (controller.modelReady) {
      icon = Icons.check_circle_outline;
      text = 'Ready (${controller.labelCount} labels)';
      color = Colors.white70;
    } else {
      icon = Icons.pending;
      text = 'Waiting…';
      color = Colors.white54;
    }
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    // Tap-to-retry when the model failed to load.
    if (controller.modelError != null && !controller.modelLoading) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.read<RecognitionController>().loadModel(),
        child: chip,
      );
    }
    return chip;
  }
}

/// Small perf readout: ms per 32-frame window.
class _PerfBadge extends StatelessWidget {
  const _PerfBadge({required this.controller});

  final RecognitionController controller;

  @override
  Widget build(BuildContext context) {
    final ms = controller.lastInferenceMs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        ms == null ? '— ms' : '${ms.toStringAsFixed(0)} ms/window',
        style: const TextStyle(fontSize: 11, color: Colors.white54),
      ),
    );
  }
}
