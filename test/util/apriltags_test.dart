import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/util/apriltags.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _badgeTests();

  setUpAll(() async {
    await AprilTagLayouts.ensureLoaded();
  });

  AprilTag tag(String field, int id) =>
      AprilTagLayouts.forField(field)!.firstWhere((t) => t.id == id);

  test('tag counts per season', () {
    expect(AprilTagLayouts.forField('Charged Up')!.length, 8);
    expect(AprilTagLayouts.forField('Crescendo')!.length, 16);
    expect(AprilTagLayouts.forField('Reefscape')!.length, 22);
    expect(AprilTagLayouts.forField('Reefscape (Annotated)')!.length, 22);
  });

  test('positions match the official WPILib layouts', () {
    // Reefscape tag 1: 657.37in, 25.80in, facing 126 degrees
    final r1 = tag('Reefscape', 1);
    expect(r1.x, closeTo(16.697, 0.001));
    expect(r1.y, closeTo(0.655, 0.001));
    expect(r1.yaw, closeTo(126.0, 0.01));

    // Reefscape tag 7: 546.87in, 158.50in, facing 0 degrees
    final r7 = tag('Reefscape', 7);
    expect(r7.x, closeTo(13.891, 0.001));
    expect(r7.y, closeTo(4.026, 0.001));
    expect(r7.yaw, closeTo(0.0, 0.01));

    // Crescendo tag 1: 593.68in, 9.68in, facing 120 degrees
    final c1 = tag('Crescendo', 1);
    expect(c1.x, closeTo(15.079, 0.001));
    expect(c1.y, closeTo(0.246, 0.001));
    expect(c1.yaw, closeTo(120.0, 0.01));
  });

  test('fields without tags or unknown fields have none', () {
    expect(AprilTagLayouts.forField('Rapid React'), isNull);
    expect(AprilTagLayouts.forField('My Custom Field'), isNull);
  });
}

void _badgeTests() {
  test('badges never overlap in any season', () async {
    await AprilTagLayouts.ensureLoaded();
    for (final field in ['Charged Up', 'Crescendo', 'Reefscape', 'Rebuilt']) {
      final tags = AprilTagLayouts.forField(field)!;
      final centers = layoutTagBadges(tags);
      expect(centers.length, tags.length);

      for (int i = 0; i < centers.length; i++) {
        for (int j = i + 1; j < centers.length; j++) {
          expect(centers[i].distanceTo(centers[j]), greaterThanOrEqualTo(0.39),
              reason: '$field tags ${tags[i].id} and ${tags[j].id} overlap');
        }
      }
    }
  });

  test('badges stay close to their tag', () async {
    await AprilTagLayouts.ensureLoaded();
    for (final field in ['Charged Up', 'Crescendo', 'Reefscape', 'Rebuilt']) {
      final tags = AprilTagLayouts.forField(field)!;
      final centers = layoutTagBadges(tags);
      for (int i = 0; i < tags.length; i++) {
        final d = centers[i].distanceTo(Point(tags[i].x, tags[i].y));
        expect(d, lessThan(1.0), reason: '$field tag ${tags[i].id}');
      }
    }
  });
}
