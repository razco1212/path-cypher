/// Helpers for mirroring paths and autos across the long centerline of the field
/// (the line parallel to the X axis). Left and right autos are usually the same
/// thing mirrored, so this saves rebuilding them by hand.

double _normalizeDegrees(num degrees) {
  double d = degrees.toDouble() % 360.0;
  if (d > 180.0) d -= 360.0;
  if (d <= -180.0) d += 360.0;
  return d;
}

num _mirrorY(num y, num fieldHeight) => fieldHeight - y;

Map<String, dynamic>? _mirrorPoint(dynamic point, num fieldHeight) {
  if (point == null) return null;
  return {
    ...Map<String, dynamic>.from(point as Map),
    'y': _mirrorY(point['y'] as num, fieldHeight),
  };
}

Map<String, dynamic> _mirrorRotationOf(dynamic obj) {
  final map = Map<String, dynamic>.from(obj as Map? ?? {});
  if (map['rotation'] is num) {
    map['rotation'] = _normalizeDegrees(-(map['rotation'] as num));
  }
  return map;
}

/// Mirrors the JSON of a `.path` file across the long centerline of a field that
/// is [fieldHeight] meters tall. Everything that has a position or a heading is
/// mirrored; constraints, event markers and timing stay as they are. Linked
/// waypoints are unlinked since they point at one specific position.
Map<String, dynamic> mirrorPathJson(
    Map<String, dynamic> json, num fieldHeight) {
  final out = Map<String, dynamic>.from(json);

  out['waypoints'] = [
    for (final w in (json['waypoints'] as List? ?? []))
      {
        ...Map<String, dynamic>.from(w as Map),
        'anchor': _mirrorPoint(w['anchor'], fieldHeight),
        'prevControl': _mirrorPoint(w['prevControl'], fieldHeight),
        'nextControl': _mirrorPoint(w['nextControl'], fieldHeight),
        'linkedName': null,
      },
  ];

  out['rotationTargets'] = [
    for (final t in (json['rotationTargets'] as List? ?? []))
      {
        ...Map<String, dynamic>.from(t as Map),
        'rotationDegrees': _normalizeDegrees(-(t['rotationDegrees'] as num)),
      },
  ];

  out['pointTowardsZones'] = [
    for (final z in (json['pointTowardsZones'] as List? ?? []))
      {
        ...Map<String, dynamic>.from(z as Map),
        'fieldPosition': _mirrorPoint(z['fieldPosition'], fieldHeight),
        'rotationOffset': _normalizeDegrees(-(z['rotationOffset'] as num)),
      },
  ];

  out['goalEndState'] = _mirrorRotationOf(json['goalEndState']);
  out['idealStartingState'] = _mirrorRotationOf(json['idealStartingState']);

  return out;
}

/// Name for the mirrored copy of [name]: swaps Left <-> Right (keeping the
/// capitalization) or adds " Mirrored", then makes it unique among [taken].
String mirroredName(String name, Set<String> taken) {
  String result = name;
  final swap = RegExp(r'(left|right)', caseSensitive: false);
  final match = swap.firstMatch(name);
  if (match != null) {
    final word = match.group(0)!;
    final isLeft = word.toLowerCase() == 'left';
    String replacement = isLeft ? 'right' : 'left';
    if (word == word.toUpperCase()) {
      replacement = replacement.toUpperCase();
    } else if (word[0] == word[0].toUpperCase()) {
      replacement = replacement[0].toUpperCase() + replacement.substring(1);
    }
    result = name.replaceRange(match.start, match.end, replacement);
  } else {
    result = '$name Mirrored';
  }

  String candidate = result;
  int n = 2;
  while (taken.contains(candidate)) {
    candidate = '$result $n';
    n++;
  }
  return candidate;
}
