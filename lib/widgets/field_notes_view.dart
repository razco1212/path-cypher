import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pathplanner/robot_features/feature.dart';
import 'package:pathplanner/services/ai/ai_answer.dart';
import 'package:pathplanner/util/path_painter_util.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/field_image.dart';

const Color _markColor = Color(0xFFFF4D5E);
const Color _goodColor = Color(0xFF3DDC84);

/// Marks what the assistant points at. Goes on top of the field of an editor.
class FieldNotesLayer extends StatelessWidget {
  final FieldImage fieldImage;
  final Size robotSize;
  final List<Feature> robotFeatures;

  /// Names of the paths on this field
  final Iterable<String> paths;

  const FieldNotesLayer({
    super.key,
    required this.fieldImage,
    required this.robotSize,
    this.robotFeatures = const [],
    required this.paths,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: FieldNotes.shown,
        builder: (context, shown, _) {
          if (shown == null ||
              (shown.path != null && !paths.contains(shown.path))) {
            return const SizedBox.shrink();
          }
          return CustomPaint(
            size: Size.infinite,
            painter: _NotesPainter(
                shown.notes, fieldImage, robotSize, robotFeatures, 12),
          );
        },
      ),
    );
  }
}

/// A picture of the part of the field that the notes are about
class FieldNotesPicture extends StatelessWidget {
  final FieldImage fieldImage;
  final Size robotSize;
  final List<Feature> robotFeatures;
  final List<FieldNote> notes;
  final List<Translation2d> path;
  final double height;

  const FieldNotesPicture({
    super.key,
    required this.fieldImage,
    required this.robotSize,
    this.robotFeatures = const [],
    required this.notes,
    required this.path,
    this.height = 150,
  });

  /// The part of the field image to show, in image pixels
  Rect _crop(double aspectRatio) {
    final image = fieldImage.defaultSize;
    final points = [
      for (final n in notes) ...[
        Translation2d(n.x, n.y),
        if (n.moves) Translation2d(n.toX!, n.toY!),
      ],
    ];
    if (points.isEmpty) points.addAll(path);
    if (points.isEmpty) return Offset.zero & image;

    final offsets = [
      for (final p in points)
        PathPainterUtil.pointToPixelOffset(p, 1, fieldImage)
    ];
    final around = Rect.fromLTRB(
      offsets.map((o) => o.dx).reduce(min),
      offsets.map((o) => o.dy).reduce(min),
      offsets.map((o) => o.dx).reduce(max),
      offsets.map((o) => o.dy).reduce(max),
    ).inflate(1.2 * fieldImage.pixelsPerMeter);

    // Fill the box, without looking past the edge of the image
    double width =
        max(max(around.width, around.height * aspectRatio), image.width * 0.3);
    width = min(width, min(image.width, image.height * aspectRatio));
    final height = width / aspectRatio;
    return Rect.fromLTWH(
      (around.center.dx - width / 2).clamp(0.0, image.width - width),
      (around.center.dy - height / 2).clamp(0.0, image.height - height),
      width,
      height,
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: height,
        child: LayoutBuilder(builder: (context, constraints) {
          final crop = _crop(constraints.maxWidth / height);
          final scale = constraints.maxWidth / crop.width;
          final image = fieldImage.defaultSize * scale;
          return Stack(
            children: [
              Positioned(
                left: -crop.left * scale,
                top: -crop.top * scale,
                width: image.width,
                height: image.height,
                child: Stack(
                  children: [
                    fieldImage.getWidget(),
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _NotesPainter(
                            notes, fieldImage, robotSize, robotFeatures, 9,
                            path: path,
                            pathColor: color,
                            visible: Rect.fromLTWH(
                                crop.left * scale,
                                crop.top * scale,
                                constraints.maxWidth,
                                height)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _NotesPainter extends CustomPainter {
  final List<FieldNote> notes;
  final FieldImage fieldImage;
  final Size robotSize;
  final List<Feature> robotFeatures;
  final double pinRadius;
  final List<Translation2d> path;
  final Color pathColor;

  /// Labels are kept inside this area
  final Rect? visible;

  const _NotesPainter(this.notes, this.fieldImage, this.robotSize,
      this.robotFeatures, this.pinRadius,
      {this.path = const [], this.pathColor = Colors.amber, this.visible});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / fieldImage.defaultSize.width;
    Offset at(num x, num y) => PathPainterUtil.pointToPixelOffset(
        Translation2d(x, y), scale, fieldImage);

    if (path.isNotEmpty) {
      canvas.drawPath(
          Path()..addPolygon([for (final p in path) at(p.x, p.y)], false),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = pathColor);
    }

    for (final note in notes) {
      final from = at(note.x, note.y);
      final angle = note.robotAngle;
      if (angle != null) {
        _paintRobot(canvas, from, angle, scale, _markColor);
        if (note.moves) {
          _paintRobot(
              canvas, at(note.toX!, note.toY!), angle, scale, _goodColor);
        }
      }
      if (note.moves) _paintArrow(canvas, from, at(note.toX!, note.toY!));
    }

    // Pins and labels go on top of everything
    final area = visible ?? Offset.zero & size;
    final taken = <Rect>[];
    for (int i = 0; i < notes.length; i++) {
      final from = at(notes[i].x, notes[i].y);
      canvas.drawCircle(from, pinRadius + 1.5, Paint()..color = Colors.black);
      canvas.drawCircle(from, pinRadius, Paint()..color = _markColor);
      final number = _text('${i + 1}', pinRadius * 1.3);
      number.paint(canvas, from - Offset(number.width / 2, number.height / 2));
      taken.add(Rect.fromCircle(center: from, radius: pinRadius + 2));
      if (notes[i].moves) {
        final to = at(notes[i].toX!, notes[i].toY!);
        taken.add(Rect.fromPoints(from, to).inflate(pinRadius / 2));
      }
    }
    for (final note in notes) {
      final label = note.label;
      if (label != null) {
        _paintLabel(canvas, at(note.x, note.y), label, area, taken);
      }
    }
  }

  void _paintRobot(
      Canvas canvas, Offset center, double degrees, double scale, Color color) {
    final pixels = fieldImage.pixelsPerMeter * scale;
    // Length is along the driving direction
    final box = Rect.fromCenter(
        center: Offset.zero,
        width: robotSize.height * pixels,
        height: robotSize.width * pixels);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-degrees * pi / 180);
    for (final f in robotFeatures) {
      f.draw(canvas, pixels, (f.color ?? color).withValues(alpha: 0.6));
    }
    canvas.drawRect(box, Paint()..color = color.withValues(alpha: 0.25));
    canvas.drawRect(
        box,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color);
    canvas.restore();
  }

  void _paintArrow(Canvas canvas, Offset from, Offset to) {
    final paint = Paint()
      ..color = _goodColor
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(from, to, paint);
    final direction = (from - to).direction;
    for (final side in const [-0.5, 0.5]) {
      canvas.drawLine(
          to, to + Offset.fromDirection(direction + side, pinRadius), paint);
    }
  }

  void _paintLabel(
      Canvas canvas, Offset pin, String label, Rect area, List<Rect> taken) {
    final text = _text(label, pinRadius * 1.25);
    final width = text.width + 10, height = text.height + 6;
    final gap = pinRadius + 5;

    Rect? box;
    for (final offset in [
      Offset(gap, -height / 2),
      Offset(-gap - width, -height / 2),
      Offset(-width / 2, gap),
      Offset(-width / 2, -gap - height),
    ]) {
      final wanted = (pin + offset) & Size(width, height);
      // Move it inside the picture, if that is possible
      final place = Rect.fromLTWH(
          wanted.left.clamp(area.left, max(area.left, area.right - width)),
          wanted.top.clamp(area.top, max(area.top, area.bottom - height)),
          width,
          height);
      box ??= place;
      if (!taken.any(place.overlaps)) {
        box = place;
        break;
      }
    }
    taken.add(box!);
    canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(4)),
        Paint()..color = const Color(0xE6000000));
    text.paint(canvas, box.topLeft + const Offset(5, 3));
  }

  static TextPainter _text(String text, double size) => TextPainter(
        textDirection: RegExp(r'[\u0590-\u05FF]').hasMatch(text)
            ? TextDirection.rtl
            : TextDirection.ltr,
        text: TextSpan(
          text: text,
          style: TextStyle(
              fontSize: size, color: Colors.white, fontWeight: FontWeight.w700),
        ),
      )..layout();

  @override
  bool shouldRepaint(_NotesPainter old) =>
      old.notes != notes ||
      old.path != path ||
      old.visible != visible ||
      old.robotSize != robotSize ||
      !listEquals(old.robotFeatures, robotFeatures) ||
      old.fieldImage != fieldImage;
}
