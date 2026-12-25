import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/robot_features/circle_feature.dart';
import 'package:pathplanner/robot_features/outside_part.dart';
import 'package:pathplanner/robot_features/rounded_rect_feature.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const Bumper bumper = (width: 0.9, length: 0.8, offsetX: 0.1, offsetY: -0.05);

  test('every side can be read back', () {
    for (final side in RobotSide.values) {
      final feature = RoundedRectFeature(name: 'a');
      OutsidePart(side: side, out: 0.3, width: 0.5, shift: -0.1)
          .applyTo(feature, bumper);
      final part = OutsidePart.of(feature, bumper)!;
      expect(part.side, side);
      expect(part.out, closeTo(0.3, 1e-9));
      expect(part.width, closeTo(0.5, 1e-9));
      expect(part.shift, closeTo(-0.1, 1e-9));
    }
  });

  test('the front part starts at the front edge of the bumper', () {
    final feature = RoundedRectFeature(name: 'a');
    const OutsidePart(out: 0.3, width: 0.5).applyTo(feature, bumper);
    expect(feature.center.x, closeTo(0.1 + 0.4 + 0.15, 1e-9));
    expect(feature.center.y, closeTo(-0.05, 1e-9));
    expect(feature.size, const Size(0.5, 0.3));
  });

  test('other features are not parts', () {
    expect(OutsidePart.of(RoundedRectFeature(name: 'a'), bumper), isNull);
    expect(OutsidePart.of(CircleFeature(name: 'a'), bumper), isNull);
  });

  test('colors are kept outside of the project file', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final part = RoundedRectFeature(name: 'Intake')..color = Colors.red;
    const OutsidePart().applyTo(part, OutsidePart.bumperFromPrefs(prefs));
    OutsidePart.saveFeatures(
        prefs, [part, RoundedRectFeature(name: 'Rectangle')]);

    expect(prefs.getStringList(PrefsKeys.robotFeatures)!.first,
        isNot(contains('color')));
    final loaded = OutsidePart.loadFeatures(prefs);
    expect(loaded.first.color!.toARGB32(), Colors.red.toARGB32());
    expect(loaded.last.color, isNull);
    expect(OutsidePart.describe(prefs).single['name'], 'Intake');

    // On another computer the color is not known, but it still stands out
    await prefs.remove(PrefsKeys.robotFeatureColors);
    expect(
        OutsidePart.loadFeatures(prefs).first.color, OutsidePart.defaultColor);
  });
}
