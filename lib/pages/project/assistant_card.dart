import 'dart:math';

import 'package:flutter/material.dart';
import 'package:pathplanner/robot_features/feature.dart';
import 'package:pathplanner/services/ai/ai_answer.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:pathplanner/widgets/field_notes_view.dart';

const Color _problemColor = Color(0xFFFF4D5E);

TextDirection _directionOf(String text) =>
    RegExp(r'[\u0590-\u05FF]').hasMatch(text)
        ? TextDirection.rtl
        : TextDirection.ltr;

/// One finding of the assistant: a title, a line of text and a picture or chart
class AssistantCard extends StatelessWidget {
  final AiCard card;
  final FieldImage fieldImage;
  final Size robotSize;
  final List<Feature> robotFeatures;
  final List<Translation2d> path;
  final VoidCallback onShow;
  final VoidCallback? onFix;

  const AssistantCard({
    super.key,
    required this.card,
    required this.fieldImage,
    required this.robotSize,
    this.robotFeatures = const [],
    required this.path,
    required this.onShow,
    this.onFix,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (icon, color) = switch (card.kind) {
      AiCardKind.problem => (Icons.error_rounded, _problemColor),
      AiCardKind.warning => (Icons.warning_rounded, Colors.orange),
      AiCardKind.good => (Icons.check_circle_rounded, const Color(0xFF3DDC84)),
      AiCardKind.info => (Icons.info_rounded, cs.primary),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: cs.surfaceContainerHigh,
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            textDirection: _directionOf(card.title),
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(card.title,
                    textDirection: _directionOf(card.title),
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          if (card.hasPicture) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: onShow,
              child: FieldNotesPicture(
                fieldImage: fieldImage,
                robotSize: robotSize,
                robotFeatures: robotFeatures,
                notes: card.notes,
                path: path,
              ),
            ),
          ],
          if (card.chart != null) ...[
            const SizedBox(height: 10),
            _Chart(card.chart!),
          ],
          if (card.detail.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(card.detail,
                textDirection: _directionOf(card.detail),
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          ],
          if (card.hasPicture || card.fix != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (card.hasPicture)
                  OutlinedButton.icon(
                    onPressed: onShow,
                    icon: const Icon(Icons.place_rounded, size: 16),
                    label: const Text('Show on field'),
                  ),
                if (card.fix != null)
                  Tooltip(
                    message: card.fix!,
                    child: FilledButton.icon(
                      onPressed: onFix,
                      icon: const Icon(Icons.build_rounded, size: 16),
                      label: const Text('Fix it'),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Bars with their names and values. What is over the limit is red.
class _Chart extends StatelessWidget {
  final AiChart chart;

  const _Chart(this.chart);

  String _number(double value) =>
      '${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1)} ${chart.unit}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final limit = chart.limit;

    final starts = <double>[];
    double end = 0;
    for (final part in chart.parts) {
      starts.add(chart.timeline ? end : 0);
      end = chart.timeline ? end + part.value : max(end, part.value);
    }
    final full = max(max(end, limit ?? 0), 0.001);

    Widget row(String label, double start, double value) => SizedBox(
          height: 20,
          child: Row(
            children: [
              SizedBox(
                width: 100,
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    textDirection: _directionOf(label),
                    style: small),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: LayoutBuilder(builder: (context, box) {
                  double x(double v) => v / full * box.maxWidth;
                  final over = limit ?? start + value;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: x(start),
                        width: max(2, x(value)),
                        top: 4,
                        bottom: 4,
                        child: ColoredBox(color: cs.primary),
                      ),
                      if (start + value > over)
                        Positioned(
                          left: x(max(start, over)),
                          width: x(start + value - max(start, over)),
                          top: 4,
                          bottom: 4,
                          child: const ColoredBox(color: _problemColor),
                        ),
                      if (limit != null)
                        Positioned(
                          left: min(x(limit), box.maxWidth - 2),
                          width: 2,
                          top: 0,
                          bottom: 0,
                          child: ColoredBox(color: cs.onSurface),
                        ),
                    ],
                  );
                }),
              ),
              SizedBox(
                width: 52,
                child: Text(_number(value),
                    textAlign: TextAlign.right, style: small),
              ),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < chart.parts.length; i++)
          row(chart.parts[i].label, starts[i], chart.parts[i].value),
        if (chart.timeline || limit != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                if (chart.timeline) 'Total ${_number(end)}',
                if (limit != null) 'limit ${_number(limit)}',
              ].join('  ·  '),
              textAlign: TextAlign.right,
              style: small?.copyWith(
                fontWeight: FontWeight.w700,
                color: limit != null && end > limit ? _problemColor : null,
              ),
            ),
          ),
      ],
    );
  }
}
