import 'dart:convert';
import 'dart:ui';

import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/commands/path_command.dart';
import 'package:pathplanner/commands/wait_command.dart';
import 'package:pathplanner/path/goal_end_state.dart';
import 'package:pathplanner/path/ideal_starting_state.dart';
import 'package:pathplanner/path/path_constraints.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/path/waypoint.dart';
import 'package:pathplanner/util/auto_gaps.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';

/// Reads, checks and creates paths and autos, using the app's own code
class ProjectTools {
  final List<PathPlannerPath> Function() paths;
  final List<PathPlannerAuto> Function() autos;
  final Set<String> Function() events;
  final Size Function() fieldSize;
  final PathConstraints Function() defaultConstraints;

  /// Builds (and saves) a new item and shows it in the app
  final PathPlannerPath Function(String name) newPath;
  final PathPlannerAuto Function(String name) newAuto;
  final void Function(PathPlannerPath path) addPath;
  final void Function(PathPlannerAuto auto) addAuto;

  ProjectTools({
    required this.paths,
    required this.autos,
    required this.events,
    required this.fieldSize,
    required this.defaultConstraints,
    required this.newPath,
    required this.newAuto,
    required this.addPath,
    required this.addAuto,
  });

  Future<String> run(String name, Map<String, dynamic> input) async {
    switch (name) {
      case 'list_project':
        return _listProject();
      case 'read_item':
        return _readItem(input['kind'], input['name']);
      case 'check_project':
        return _checkProject();
      case 'create_path':
        return _createPath(input);
      case 'create_auto':
        return _createAuto(input);
      default:
        throw ArgumentError('Unknown tool "$name"');
    }
  }

  static String _point(Translation2d p) =>
      '(${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)})';

  String _listProject() {
    final size = fieldSize();
    return jsonEncode({
      'fieldSizeMeters': {
        'x': double.parse(size.width.toStringAsFixed(2)),
        'y': double.parse(size.height.toStringAsFixed(2)),
      },
      'defaultConstraints': defaultConstraints().toJson(),
      'namedCommands': events().toList()..sort(),
      'paths': [
        for (final p in paths())
          {
            'name': p.name,
            'folder': p.folder,
            'start': _point(p.waypoints.first.anchor),
            'end': _point(p.waypoints.last.anchor),
          },
      ],
      'autos': [
        for (final a in autos())
          {
            'name': a.name,
            'folder': a.folder,
            'paths': a.getAllPathNames(),
            if (a.choreoAuto) 'usesChoreoPaths': true,
          },
      ],
    });
  }

  String _readItem(dynamic kind, dynamic name) {
    if (kind == 'path') {
      for (final p in paths()) {
        if (p.name == name) return jsonEncode(p.toJson());
      }
    } else {
      for (final a in autos()) {
        if (a.name == name) return jsonEncode(a.toJson());
      }
    }
    throw ArgumentError('There is no $kind named "$name"');
  }

  String _checkProject() {
    final problems = <String>[];
    final size = fieldSize();

    for (final p in paths()) {
      if (p.waypoints.any((w) => !_onField(w.anchor, size))) {
        problems.add('Path "${p.name}" has a waypoint outside the field');
      }
      if (p.hasEmptyNamedCommand()) {
        problems.add('Path "${p.name}" has an event with no command selected');
      }
    }
    for (final a in autos()) {
      if (a.sequence.commands.isEmpty) {
        problems.add('Auto "${a.name}" is empty');
      }
      if (a.hasEmptyPathCommands()) {
        problems
            .add('Auto "${a.name}" has a path step with no path (deleted?)');
      }
      if (a.hasEmptyNamedCommand()) {
        problems
            .add('Auto "${a.name}" has a command step with nothing selected');
      }
      for (final gap in findAutoGaps(a, paths())) {
        problems.add('Auto "${a.name}": $gap');
      }
    }

    return problems.isEmpty ? 'No problems found.' : problems.join('\n');
  }

  static bool _onField(Translation2d p, Size size) =>
      p.x >= 0 && p.y >= 0 && p.x <= size.width && p.y <= size.height;

  String _newName(dynamic value, Iterable<String> taken) {
    final name = (value is String ? value : '').trim();
    if (name.isEmpty ||
        name.length > 80 ||
        name.startsWith('.') ||
        name.contains(RegExp(r'[\\/:*?"<>|\x00-\x1f]'))) {
      throw ArgumentError('"$name" is not a valid file name');
    }
    // Windows file names ignore case
    if (taken.any((t) => t.toLowerCase() == name.toLowerCase())) {
      throw ArgumentError('"$name" already exists, pick another name');
    }
    return name;
  }

  Future<String> _createPath(Map<String, dynamic> input) async {
    final name = _newName(input['name'], paths().map((p) => p.name));
    final raw = input['waypoints'];
    if (raw is! List || raw.length < 2) {
      throw ArgumentError('A path needs at least 2 waypoints');
    }

    final size = fieldSize();
    final anchors = <Translation2d>[];
    for (final w in raw) {
      final x = w['x'], y = w['y'];
      if (x is! num || y is! num) {
        throw ArgumentError('Every waypoint needs numbers for x and y');
      }
      final anchor = Translation2d(x, y);
      if (!_onField(anchor, size)) {
        throw ArgumentError('${_point(anchor)} is outside the field');
      }
      if (anchors.isNotEmpty && anchors.last.getDistance(anchor) < 0.1) {
        throw ArgumentError('Two waypoints are on top of each other');
      }
      anchors.add(anchor);
    }

    final waypoints = <Waypoint>[];
    for (int i = 0; i < anchors.length; i++) {
      final anchor = anchors[i];
      final before = i > 0 ? anchors[i - 1] : null;
      final after = i < anchors.length - 1 ? anchors[i + 1] : null;
      final given = raw[i]['heading'];
      final heading = given is num
          ? Rotation2d.fromDegrees(given)
          : ((after ?? anchor) - (before ?? anchor)).angle;

      waypoints.add(Waypoint(
        anchor: anchor,
        prevControl: before == null
            ? null
            : anchor -
                Translation2d.fromAngle(
                    anchor.getDistance(before) / 3, heading),
        nextControl: after == null
            ? null
            : anchor +
                Translation2d.fromAngle(anchor.getDistance(after) / 3, heading),
      ));
    }

    num rotation(dynamic v) => v is num ? v : 0;
    final path = newPath(name);
    path.waypoints = waypoints;
    path.idealStartingState = IdealStartingState(
        0, Rotation2d.fromDegrees(rotation(input['start_rotation'])));
    path.goalEndState = GoalEndState(
        0, Rotation2d.fromDegrees(rotation(input['end_rotation'])));
    addPath(path);

    return 'Created path "$name": ${anchors.map(_point).join(' -> ')}';
  }

  Future<String> _createAuto(Map<String, dynamic> input) async {
    final name = _newName(input['name'], autos().map((a) => a.name));
    final steps = input['steps'];
    if (steps is! List || steps.isEmpty) {
      throw ArgumentError('An auto needs at least one step');
    }

    final pathNames = paths().map((p) => p.name).toSet();
    final commands = <Command>[];
    final description = <String>[];

    for (final step in steps) {
      final stepName = step['name'];
      switch (step['type']) {
        case 'path':
          if (!pathNames.contains(stepName)) {
            throw ArgumentError('There is no path named "$stepName"');
          }
          commands.add(PathCommand(pathName: stepName));
          description.add('drive "$stepName"');
        case 'command':
          if (stepName is! String || stepName.isEmpty) {
            throw ArgumentError('A command step needs a name');
          }
          commands.add(NamedCommand(name: stepName));
          description.add(events().contains(stepName)
              ? 'run $stepName'
              : 'run $stepName (new name, the robot code must register it)');
        case 'wait':
          final seconds = step['seconds'];
          if (seconds is! num || seconds < 0 || seconds > 15) {
            throw ArgumentError('A wait step needs seconds between 0 and 15');
          }
          commands.add(WaitCommand(waitTime: seconds));
          description.add('wait $seconds s');
        default:
          throw ArgumentError('Unknown step type "${step['type']}"');
      }
    }

    final auto = newAuto(name);
    auto.sequence = SequentialCommandGroup(commands: commands);
    addAuto(auto);
    events().addAll(commands.whereType<NamedCommand>().map((c) => c.name!));

    final gaps = findAutoGaps(auto, paths());
    return gaps.isEmpty
        ? 'Created auto "$name": ${description.join(', ')}'
        : 'Created auto "$name". Warning: ${gaps.join('; ')}';
  }
}
