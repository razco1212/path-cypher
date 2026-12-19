import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:pathplanner/services/log.dart';
import 'package:pathplanner/services/match_recorder.dart';
import 'package:pathplanner/util/path_painter_util.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/field_image.dart';

/// Misses larger than this (meters) are drawn in red
const double badMiss = 0.15;

/// Planned route against the route the robot really drove
class MatchReportDialog extends StatefulWidget {
  final MatchRecorder recorder;
  final FieldImage fieldImage;

  const MatchReportDialog({
    super.key,
    required this.recorder,
    required this.fieldImage,
  });

  @override
  State<MatchReportDialog> createState() => _MatchReportDialogState();
}

class _MatchReportDialogState extends State<MatchReportDialog> {
  final _picture = GlobalKey();
  int _selected = 0;

  static String _label(MatchRun run) {
    String two(int v) => v.toString().padLeft(2, '0');
    final t = run.started;
    return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  static String _cm(double meters) => '${(meters * 100).round()} cm';

  Future<void> _savePicture(MatchRun run) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final location = await getSaveLocation(
        suggestedName:
            'match-report-${_label(run).replaceAll(RegExp(r'[^0-9]'), '-')}.png',
        acceptedTypeGroups: [
          const XTypeGroup(label: 'PNG image', extensions: ['png'])
        ],
      );
      if (location == null) return;

      final boundary =
          _picture.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await XFile.fromData(bytes!.buffer.asUint8List()).saveTo(location.path);
      messenger.showSnackBar(const SnackBar(content: Text('Picture saved')));
    } catch (ex, stack) {
      Log.error('Failed to save the match report', ex, stack);
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not save the picture')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final runs = widget.recorder.runs;

    if (runs.isEmpty) {
      return AlertDialog(
        title: const Text('Match reports'),
        content: const SizedBox(
          width: 420,
          child: Text(
              'Nothing recorded yet. Keep the app open and connected while the '
              'robot runs an auto, and the run will show up here.'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close')),
        ],
      );
    }

    final index = _selected.clamp(0, runs.length - 1);
    final run = runs[index];
    final worst = run.worst;
    final cs = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Match report')),
          DropdownButton<int>(
            value: index,
            items: [
              for (int i = 0; i < runs.length; i++)
                DropdownMenuItem(value: i, child: Text(_label(runs[i]))),
            ],
            onChanged: (value) => setState(() => _selected = value!),
          ),
        ],
      ),
      content: SizedBox(
        width: 1000,
        child: SingleChildScrollView(
          child: RepaintBoundary(
            key: _picture,
            child: Container(
              color: cs.surface,
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Stack(
                    children: [
                      widget.fieldImage.getWidget(),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _RunPainter(run, widget.fieldImage),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Run ${_label(run)}  ·  ${run.seconds.toStringAsFixed(1)} s  ·  '
                    'average miss ${_cm(run.averageMiss)}  ·  '
                    'biggest miss ${_cm(worst.miss)} at ${worst.time.toStringAsFixed(1)} s  ·  '
                    'miss at the end ${_cm(run.samples.last.miss)}',
                    style: TextStyle(color: cs.onSurface),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'White: planned.  Yellow: driven.  Red: more than ${_cm(badMiss)} off.  '
                    'Circle: biggest miss.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(widget.recorder.clear),
          child: const Text('Delete all'),
        ),
        TextButton(
          onPressed: () => _savePicture(run),
          child: const Text('Save picture'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _RunPainter extends CustomPainter {
  final MatchRun run;
  final FieldImage fieldImage;

  const _RunPainter(this.run, this.fieldImage);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / fieldImage.defaultSize.width;
    Offset at(Translation2d p) =>
        PathPainterUtil.pointToPixelOffset(p, scale, fieldImage);

    Paint line(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;

    final samples = run.samples;
    for (int i = 1; i < samples.length; i++) {
      final a = samples[i - 1], b = samples[i];
      canvas.drawLine(at(a.target), at(b.target), line(Colors.white));
    }
    for (int i = 1; i < samples.length; i++) {
      final a = samples[i - 1], b = samples[i];
      canvas.drawLine(at(a.actual), at(b.actual),
          line(b.miss > badMiss ? Colors.redAccent : const Color(0xFFFFD60A)));
    }

    canvas.drawCircle(
        at(samples.first.actual), 6, Paint()..color = Colors.green);
    final worst = run.worst;
    canvas.drawCircle(at(worst.actual), 12, line(Colors.redAccent));
    canvas.drawLine(at(worst.target), at(worst.actual), line(Colors.redAccent));
  }

  @override
  bool shouldRepaint(_RunPainter oldDelegate) => true;
}
