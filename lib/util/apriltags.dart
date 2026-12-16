import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

/// One AprilTag on the field. Positions are in meters, in the same blue-alliance-origin
/// coordinate system the paths use. [yaw] is the direction the tag faces, in degrees.
class AprilTag {
  final int id;
  final double x;
  final double y;
  final double yaw;

  const AprilTag(this.id, this.x, this.y, this.yaw);
}

/// Where to draw the badge (the little numbered square) for each tag so that badges never
/// sit on top of each other. Positions are in meters, in field coordinates.
///
/// Each badge starts just in front of its tag and any that would overlap are pushed apart.
List<Point<double>> layoutTagBadges(List<AprilTag> tags,
    {double standoff = 0.36, double minDistance = 0.4}) {
  final centers = [
    for (final t in tags)
      Point(t.x + cos(t.yaw * pi / 180.0) * standoff,
          t.y + sin(t.yaw * pi / 180.0) * standoff),
  ];

  for (int iteration = 0; iteration < 60; iteration++) {
    bool moved = false;
    for (int i = 0; i < centers.length; i++) {
      for (int j = i + 1; j < centers.length; j++) {
        final dx = centers[j].x - centers[i].x;
        final dy = centers[j].y - centers[i].y;
        final dist = sqrt(dx * dx + dy * dy);
        if (dist >= minDistance) continue;

        // If two badges are exactly on top of each other, separate them along the wall
        final ux = dist < 1e-9 ? -sin(tags[i].yaw * pi / 180.0) : dx / dist;
        final uy = dist < 1e-9 ? cos(tags[i].yaw * pi / 180.0) : dy / dist;
        final push = (minDistance - dist) / 2 + 0.002;
        centers[i] = Point(centers[i].x - ux * push, centers[i].y - uy * push);
        centers[j] = Point(centers[j].x + ux * push, centers[j].y + uy * push);
        moved = true;
      }
    }
    if (!moved) break;
  }

  return centers;
}

/// Official AprilTag positions for each season, from the WPILib field layout files.
class AprilTagLayouts {
  static Map<String, List<AprilTag>>? _layouts;
  static Future<void>? _loading;

  /// Loads the tag data. Safe to call more than once.
  static Future<void> ensureLoaded([AssetBundle? bundle]) {
    return _loading ??= _load(bundle ?? rootBundle);
  }

  static Future<void> _load(AssetBundle bundle) async {
    try {
      final json =
          jsonDecode(await bundle.loadString('resources/apriltags.json'))
              as Map<String, dynamic>;
      _layouts = {
        for (final entry in json.entries)
          entry.key: [
            for (final t in (entry.value['tags'] as List))
              AprilTag(t['id'] as int, (t['x'] as num).toDouble(),
                  (t['y'] as num).toDouble(), (t['yaw'] as num).toDouble()),
          ],
      };
    } catch (_) {
      _layouts = {};
    }
  }

  /// Tags for the field with the given name, or null if unknown or not loaded yet.
  /// Custom fields and fields without AprilTags (e.g. Rapid React) have none.
  static List<AprilTag>? forField(String fieldName) => _layouts?[fieldName];
}
