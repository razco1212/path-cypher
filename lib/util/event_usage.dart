import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/path/pathplanner_path.dart';

/// How many times each event name is used: by event markers in paths, and by named
/// commands in autos and in event marker commands. Lets the UI point out unused events.
Map<String, int> countEventUsage(
    List<PathPlannerPath> paths, List<PathPlannerAuto> autos) {
  final counts = <String, int>{};

  void add(String? name) {
    if (name == null || name.isEmpty) return;
    counts[name] = (counts[name] ?? 0) + 1;
  }

  void walk(Command? command) {
    if (command is NamedCommand) {
      add(command.name);
    } else if (command is CommandGroup) {
      for (final c in command.commands) {
        walk(c);
      }
    }
  }

  for (final path in paths) {
    for (final marker in path.eventMarkers) {
      add(marker.name);
      walk(marker.command);
    }
  }
  for (final auto in autos) {
    walk(auto.sequence);
  }
  return counts;
}

/// How many waypoints in the given paths use each linked waypoint name.
Map<String, int> countLinkedUsage(List<PathPlannerPath> paths) {
  final counts = <String, int>{};
  for (final path in paths) {
    for (final w in path.waypoints) {
      final name = w.linkedName;
      if (name != null && name.isNotEmpty) {
        counts[name] = (counts[name] ?? 0) + 1;
      }
    }
  }
  return counts;
}
