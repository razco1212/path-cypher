import 'dart:convert';
import 'dart:ui';

import 'package:pathplanner/robot_features/feature.dart';
import 'package:pathplanner/robot_features/rounded_rect_feature.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum RobotSide { front, back, left, right }

typedef Bumper = ({num width, num length, num offsetX, num offsetY});

/// Something that sticks out of the bumper, like an intake.
/// In the project it is a normal rectangle that touches the bumper from the outside,
/// so the file stays the same as in PathPlanner.
class OutsidePart {
  static const Color defaultColor = Color(0xFF22D3EE);
  static const List<Color> colors = [
    defaultColor,
    Color(0xFF3DDC84),
    Color(0xFFFF4D5E),
    Color(0xFFFF9F1C),
    Color(0xFFB388FF),
    Color(0xFFFFFFFF),
  ];

  final RobotSide side;

  /// How far it sticks out, and how wide it is along the bumper, in meters
  final double out, width;

  /// Distance from the middle of that side: to the left on the front and back,
  /// to the front on the left and right
  final double shift;

  const OutsidePart({
    this.side = RobotSide.front,
    this.out = 0.25,
    this.width = 0.5,
    this.shift = 0,
  });

  OutsidePart copyWith(
          {RobotSide? side, double? out, double? width, double? shift}) =>
      OutsidePart(
        side: side ?? this.side,
        out: out ?? this.out,
        width: width ?? this.width,
        shift: shift ?? this.shift,
      );

  static Bumper bumperFromPrefs(SharedPreferences prefs) => (
        width: prefs.getDouble(PrefsKeys.robotWidth) ?? Defaults.robotWidth,
        length: prefs.getDouble(PrefsKeys.robotLength) ?? Defaults.robotLength,
        offsetX:
            prefs.getDouble(PrefsKeys.bumperOffsetX) ?? Defaults.bumperOffsetX,
        offsetY:
            prefs.getDouble(PrefsKeys.bumperOffsetY) ?? Defaults.bumperOffsetY,
      );

  /// Reads [feature] as a part outside the bumper, or null if it is something else
  static OutsidePart? of(Feature feature, Bumper bumper) {
    if (feature is! RoundedRectFeature) return null;
    final x = (feature.center.x - bumper.offsetX).toDouble();
    final y = (feature.center.y - bumper.offsetY).toDouble();
    final sizeX = feature.size.height, sizeY = feature.size.width;
    bool touches(double center, double size, num bumperSize) =>
        (center.abs() - size / 2 - bumperSize / 2).abs() < 0.001;

    if (touches(x, sizeX, bumper.length)) {
      return OutsidePart(
          side: x > 0 ? RobotSide.front : RobotSide.back,
          out: sizeX,
          width: sizeY,
          shift: y);
    }
    if (touches(y, sizeY, bumper.width)) {
      return OutsidePart(
          side: y > 0 ? RobotSide.left : RobotSide.right,
          out: sizeY,
          width: sizeX,
          shift: x);
    }
    return null;
  }

  void applyTo(RoundedRectFeature feature, Bumper bumper) {
    final alongX = side == RobotSide.front || side == RobotSide.back;
    final sign = side == RobotSide.front || side == RobotSide.left ? 1 : -1;
    final distance =
        sign * ((alongX ? bumper.length : bumper.width) / 2 + out / 2);
    feature.center = Translation2d(
      bumper.offsetX + (alongX ? distance : shift),
      bumper.offsetY + (alongX ? shift : distance),
    );
    feature.size = alongX ? Size(width, out) : Size(out, width);
  }

  /// All features of the robot, with their colors
  static List<Feature> loadFeatures(SharedPreferences prefs) {
    final features = <Feature>[];
    for (final json in prefs.getStringList(PrefsKeys.robotFeatures) ??
        Defaults.robotFeatures) {
      try {
        features.add(Feature.fromJson(jsonDecode(json))!);
      } catch (_) {
        // Ignore and skip loading this feature
      }
    }

    Map<String, dynamic> colors = {};
    try {
      colors =
          jsonDecode(prefs.getString(PrefsKeys.robotFeatureColors) ?? '{}');
    } catch (_) {
      // The default colors are fine
    }
    final bumper = bumperFromPrefs(prefs);
    for (final f in features) {
      final saved = colors[f.name];
      if (saved is int) {
        f.color = Color(saved);
      } else if (of(f, bumper) != null) {
        f.color = defaultColor;
      }
    }
    return features;
  }

  /// The colors are kept on this computer, because the project file has no place for them
  static void saveFeatures(SharedPreferences prefs, List<Feature> features) {
    prefs.setStringList(PrefsKeys.robotFeatures, [
      for (final f in features) jsonEncode(f.toJson()),
    ]);
    prefs.setString(
        PrefsKeys.robotFeatureColors,
        jsonEncode({
          for (final f in features)
            if (f.color != null) f.name: f.color!.toARGB32(),
        }));
  }

  /// For the assistant
  static List<Map<String, dynamic>> describe(SharedPreferences prefs) {
    final bumper = bumperFromPrefs(prefs);
    return [
      for (final f in loadFeatures(prefs))
        if (of(f, bumper) case final part?)
          {
            'name': f.name,
            'side': part.side.name,
            'sticksOutMeters': part.out,
            'widthMeters': part.width,
            'shiftMeters': part.shift,
          }
    ];
  }
}
