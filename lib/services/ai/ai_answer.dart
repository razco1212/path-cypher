import 'package:flutter/foundation.dart';

/// Something the assistant points at on the field
class FieldNote {
  final double x, y;
  final String? label;

  /// Where it should move to
  final double? toX, toY;

  /// Draws the robot here, facing this way in degrees
  final double? robotAngle;

  const FieldNote(this.x, this.y,
      {this.label, this.toX, this.toY, this.robotAngle});

  bool get moves => toX != null && toY != null;
}

/// What is marked on the big field right now
class FieldNotes {
  final List<FieldNote> notes;

  /// Only shown while this path is on the field. Null shows it on any field.
  final String? path;

  const FieldNotes(this.notes, this.path);

  static final ValueNotifier<FieldNotes?> shown = ValueNotifier(null);
}

class AiChart {
  /// Each part starts where the last one ended, like the steps of an auto
  final bool timeline;
  final List<({String label, double value})> parts;
  final double? limit;
  final String unit;

  const AiChart(this.parts,
      {this.timeline = false, this.limit, this.unit = 's'});
}

enum AiCardKind { problem, warning, good, info }

/// One finding: a few words, and a picture if that says it better
class AiCard {
  final AiCardKind kind;
  final String title;
  final String detail;
  final String? path;
  final List<FieldNote> notes;
  final AiChart? chart;

  /// The request that is sent when the user presses "Fix it"
  final String? fix;

  const AiCard({
    required this.kind,
    required this.title,
    this.detail = '',
    this.path,
    this.notes = const [],
    this.chart,
    this.fix,
  });

  bool get hasPicture => notes.isNotEmpty || path != null;
}

const int maxAnswerCards = 4;

/// Reads the input of the show_answer tool. Throws an [ArgumentError] that tells the
/// assistant what to correct.
List<AiCard> parseAnswer(Map<String, dynamic> input,
    {bool Function(String path)? pathExists}) {
  Never bad(String message) => throw ArgumentError(message);

  String? text(Map map, String key, int maxLength) {
    final value = map[key];
    if (value == null || value == '') return null;
    if (value is! String) bad('"$key" must be text');
    if (value.length > maxLength) {
      bad('"$key" is ${value.length} characters long, the most is $maxLength: "$value"');
    }
    return value;
  }

  double? number(Map map, String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! num || !value.isFinite) bad('"$key" must be a number');
    return value.toDouble();
  }

  List<Map> maps(Map map, String key) {
    final value = map[key] ?? const [];
    if (value is! List || value.any((e) => e is! Map)) {
      bad('"$key" must be a list of objects');
    }
    return value.cast<Map>();
  }

  final cards = maps(input, 'cards');
  if (cards.isEmpty || cards.length > maxAnswerCards) {
    bad('Give 1 to $maxAnswerCards cards');
  }

  return [
    for (final card in cards)
      () {
        final path = text(card, 'path', 200);
        if (path != null && pathExists != null && !pathExists(path)) {
          bad('There is no path "$path"');
        }

        AiChart? chart;
        final parts = maps(card, 'chart');
        if (parts.isNotEmpty) {
          if (parts.length > 10) bad('A chart has at most 10 parts');
          chart = AiChart(
            [
              for (final p in parts)
                (
                  label:
                      text(p, 'label', 30) ?? bad('Chart "label" is missing'),
                  value: number(p, 'value') ?? bad('Chart "value" is missing'),
                )
            ],
            timeline: card['chart_type'] == 'timeline',
            limit: number(card, 'chart_limit'),
            unit: text(card, 'chart_unit', 8) ?? 's',
          );
          if (chart.parts.any((p) => p.value < 0)) {
            bad('Chart values can\'t be negative');
          }
        }

        return AiCard(
          kind: AiCardKind.values.asNameMap()[card['kind']] ?? AiCardKind.info,
          title: text(card, 'title', 60) ?? bad('"title" is missing'),
          detail: text(card, 'detail', 160) ?? '',
          path: path,
          notes: [
            for (final p in maps(card, 'points').take(6))
              FieldNote(
                number(p, 'x') ?? bad('Point "x" is missing'),
                number(p, 'y') ?? bad('Point "y" is missing'),
                label: text(p, 'label', 30),
                toX: number(p, 'to_x'),
                toY: number(p, 'to_y'),
                robotAngle: number(p, 'robot_angle'),
              )
          ],
          chart: chart,
          fix: text(card, 'fix', 400),
        );
      }()
  ];
}
