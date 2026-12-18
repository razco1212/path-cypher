import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/util/mirror.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';

void main() {
  group('mirroredName', () {
    test('swaps Left and Right keeping capitalization', () {
      expect(mirroredName('LeftOut1', {}), 'RightOut1');
      expect(mirroredName('rightBack', {}), 'leftBack');
      expect(mirroredName('LEFT_AUTO', {}), 'RIGHT_AUTO');
    });

    test('adds Mirrored when there is no side in the name', () {
      expect(mirroredName('Score', {}), 'Score Mirrored');
    });

    test('keeps names unique', () {
      expect(mirroredName('LeftOut1', {'RightOut1'}), 'RightOut1 2');
      expect(mirroredName('Score', {'Score Mirrored', 'Score Mirrored 2'}),
          'Score Mirrored 3');
    });
  });

  group('mirrorPathJson', () {
    final fs = MemoryFileSystem();

    PathPlannerPath makePath() {
      final path = PathPlannerPath.defaultPath(
          pathDir: '/paths', name: 'LeftOut1', fs: fs);
      path.waypoints[0].anchor = const Translation2d(1, 2);
      return path;
    }

    test('flips y positions and negates headings', () {
      final json = makePath().toJson();
      json['rotationTargets'] = [
        {'waypointRelativePos': 0.5, 'rotationDegrees': 30.0}
      ];
      json['goalEndState']['rotation'] = 90.0;
      json['waypoints'][0]['linkedName'] = 'x';

      final out = mirrorPathJson(json, 8.0);

      expect(out['waypoints'][0]['anchor']['x'],
          json['waypoints'][0]['anchor']['x']);
      expect(out['waypoints'][0]['anchor']['y'], 8.0 - 2.0);
      expect(out['waypoints'][0]['linkedName'], isNull);
      expect(out['rotationTargets'][0]['rotationDegrees'], -30.0);
      expect(out['goalEndState']['rotation'], -90.0);
      // Original is untouched
      expect(json['goalEndState']['rotation'], 90.0);
    });

    test('mirroring twice gives the original positions', () {
      final json = makePath().toJson();
      final twice = mirrorPathJson(mirrorPathJson(json, 8.05), 8.05);
      for (int i = 0; i < json['waypoints'].length; i++) {
        expect(twice['waypoints'][i]['anchor']['y'],
            closeTo(json['waypoints'][i]['anchor']['y'], 1e-9));
      }
    });

    test('180 degrees stays 180', () {
      final json = makePath().toJson();
      json['goalEndState']['rotation'] = 180.0;
      expect(mirrorPathJson(json, 8.0)['goalEndState']['rotation'], 180.0);
    });

    test('PathPlannerPath.mirrored makes a valid copy', () {
      final path = makePath();
      final copy = path.mirrored('RightOut1', 8.0);
      expect(copy.name, 'RightOut1');
      expect(copy.waypoints.length, path.waypoints.length);
      expect(copy.waypoints[0].anchor.y, closeTo(8.0 - 2.0, 1e-9));
      expect(copy.pathPoints, isNotEmpty);
    });
  });
}
