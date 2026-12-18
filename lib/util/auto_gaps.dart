import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/path_command.dart';
import 'package:pathplanner/path/pathplanner_path.dart';

/// Two paths that run one after the other in an auto, but where the second one does
/// not start where the first one ends. The robot would jump or drive an unplanned gap.
class AutoGap {
  final String from;
  final String to;
  final double meters;

  const AutoGap(this.from, this.to, this.meters);

  @override
  String toString() =>
      '"$from" ends ${meters.toStringAsFixed(2)} m away from where "$to" starts';
}

/// Path names in the order they run one after the other. Paths inside parallel, race
/// or deadline groups run at the same time as other things, so they are skipped and
/// treated as a break in the sequence (null entries).
List<String?> sequentialPathOrder(Command root) {
  final out = <String?>[];

  void walk(CommandGroup group) {
    for (final cmd in group.commands) {
      if (cmd is PathCommand) {
        out.add(cmd.pathName);
      } else if (cmd is SequentialCommandGroup) {
        walk(cmd);
      } else if (cmd is CommandGroup) {
        out.add(null);
      }
    }
  }

  if (root is SequentialCommandGroup) {
    walk(root);
  }
  return out;
}

List<AutoGap> findAutoGaps(PathPlannerAuto auto, List<PathPlannerPath> paths,
    {double tolerance = 0.1}) {
  if (auto.choreoAuto) return [];

  final byName = {for (final p in paths) p.name: p};
  final order = sequentialPathOrder(auto.sequence);
  final gaps = <AutoGap>[];

  for (int i = 0; i + 1 < order.length; i++) {
    final a = order[i], b = order[i + 1];
    if (a == null || b == null) continue;
    final pathA = byName[a], pathB = byName[b];
    if (pathA == null ||
        pathB == null ||
        pathA.waypoints.isEmpty ||
        pathB.waypoints.isEmpty) {
      continue;
    }
    final distance =
        pathA.waypoints.last.anchor.getDistance(pathB.waypoints.first.anchor);
    if (distance > tolerance) {
      gaps.add(AutoGap(a, b, distance.toDouble()));
    }
  }
  return gaps;
}
