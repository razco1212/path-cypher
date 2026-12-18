import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/path/event_marker.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/util/event_usage.dart';

void main() {
  test('counts markers and named commands, including nested ones', () {
    final fs = MemoryFileSystem();
    final path = PathPlannerPath.defaultPath(pathDir: '/p', name: 'p', fs: fs);
    path.eventMarkers = [
      EventMarker(name: 'shoot'),
      EventMarker(
        name: 'intake',
        command:
            SequentialCommandGroup(commands: [NamedCommand(name: 'shoot')]),
      ),
    ];
    final auto = PathPlannerAuto(
      name: 'a',
      sequence: SequentialCommandGroup(commands: [
        NamedCommand(name: 'shoot'),
        ParallelCommandGroup(commands: [NamedCommand(name: 'climb')]),
        NamedCommand(),
      ]),
      resetOdom: true,
      autoDir: '/a',
      fs: fs,
      folder: null,
      choreoAuto: false,
    );

    final counts = countEventUsage([path], [auto]);
    expect(counts['shoot'], 3);
    expect(counts['intake'], 1);
    expect(counts['climb'], 1);
    expect(counts.containsKey('unused'), isFalse);
  });
}
