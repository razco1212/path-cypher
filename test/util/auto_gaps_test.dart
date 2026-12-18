import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/path_command.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/path/waypoint.dart';
import 'package:pathplanner/util/auto_gaps.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';

void main() {
  final fs = MemoryFileSystem();

  PathPlannerPath path(String name, Translation2d start, Translation2d end) {
    final p = PathPlannerPath.defaultPath(pathDir: '/p', name: name, fs: fs);
    p.waypoints = [
      Waypoint(anchor: start, nextControl: start + const Translation2d(1, 0)),
      Waypoint(anchor: end, prevControl: end - const Translation2d(1, 0)),
    ];
    return p;
  }

  PathPlannerAuto auto(List<dynamic> commands) => PathPlannerAuto(
        name: 'a',
        sequence: SequentialCommandGroup(commands: [...commands]),
        resetOdom: true,
        autoDir: '/a',
        fs: fs,
        folder: null,
        choreoAuto: false,
      );

  final a = path('A', const Translation2d(1, 1), const Translation2d(3, 3));
  final b = path('B', const Translation2d(3, 3), const Translation2d(5, 1));
  final c = path('C', const Translation2d(4, 4), const Translation2d(6, 6));

  test('connected paths have no gap', () {
    final gaps = findAutoGaps(
        auto([PathCommand(pathName: 'A'), PathCommand(pathName: 'B')]),
        [a, b, c]);
    expect(gaps, isEmpty);
  });

  test('a disconnected pair is reported with its distance', () {
    final gaps = findAutoGaps(
        auto([PathCommand(pathName: 'B'), PathCommand(pathName: 'C')]),
        [a, b, c]);
    expect(gaps.length, 1);
    expect(gaps.first.from, 'B');
    expect(gaps.first.to, 'C');
    expect(gaps.first.meters, closeTo(3.1623, 0.01));
  });

  test('paths inside parallel groups are not compared', () {
    final gaps = findAutoGaps(
        auto([
          PathCommand(pathName: 'A'),
          ParallelCommandGroup(commands: [PathCommand(pathName: 'C')]),
          PathCommand(pathName: 'B'),
        ]),
        [a, b, c]);
    expect(gaps, isEmpty);
  });

  test('nested sequential groups are followed', () {
    final gaps = findAutoGaps(
        auto([
          PathCommand(pathName: 'B'),
          SequentialCommandGroup(commands: [PathCommand(pathName: 'C')]),
        ]),
        [a, b, c]);
    expect(gaps.length, 1);
  });

  test('missing or empty paths are ignored', () {
    final gaps = findAutoGaps(
        auto([PathCommand(pathName: 'A'), PathCommand(pathName: 'nope')]), [a]);
    expect(gaps, isEmpty);
  });
}
