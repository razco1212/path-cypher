import 'dart:convert';
import 'dart:ui';

import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/commands/path_command.dart';
import 'package:pathplanner/commands/wait_command.dart';
import 'package:pathplanner/path/event_marker.dart';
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

  /// Saves an existing item that was changed and refreshes it in the app
  final void Function(PathPlannerPath path)? savePath;
  final void Function(PathPlannerAuto auto)? saveAuto;

  /// Deletes items and their files. Null means that nothing can be deleted.
  final void Function(List<PathPlannerPath> paths, List<PathPlannerAuto> autos)?
      deleteItems;

  /// Asks the user whether something may be changed. Null means no question is needed.
  final Future<bool> Function(String title, String details)? confirm;

  /// Remembers how to undo a change
  final void Function(String label, void Function() undo)? onChanged;

  /// Why an item may not be changed (locked), or null
  final String? Function(String kind, String name)? lockedReason;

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
    this.savePath,
    this.saveAuto,
    this.deleteItems,
    this.confirm,
    this.onChanged,
    this.lockedReason,
  });

  static const String declined =
      'The user said no. Nothing was changed. Ask what they want instead.';

  Future<bool> _approved(String title, String details) async =>
      await confirm?.call(title, details) ?? true;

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
      case 'edit_path':
        return _editPath(input);
      case 'edit_auto':
        return _editAuto(input);
      case 'delete_items':
        return _deleteItems(input['items']);
      default:
        throw ArgumentError('Unknown tool "$name"');
    }
  }

  Future<String> _deleteItems(dynamic items) async {
    final delete = deleteItems;
    if (delete == null) throw ArgumentError('Nothing can be deleted here');
    if (items is! List || items.isEmpty) {
      throw ArgumentError('Give at least one item');
    }

    final oldPaths = <PathPlannerPath>{};
    final oldAutos = <PathPlannerAuto>{};
    for (final item in items) {
      final kind = item is Map ? item['kind'] : null;
      final name = item is Map ? item['name'] : null;
      final reason = lockedReason?.call('$kind', '$name');
      if (reason != null) throw ArgumentError(reason);
      final foundPath = paths().where((p) => kind == 'path' && p.name == name);
      final foundAuto = autos().where((a) => kind == 'auto' && a.name == name);
      if (foundPath.isEmpty && foundAuto.isEmpty) {
        throw ArgumentError('There is no $kind named "$name"');
      }
      oldPaths.addAll(foundPath);
      oldAutos.addAll(foundAuto);
    }

    // Checked again after the question, because the user may have changed something
    void checkUse() {
      for (final auto in autos()) {
        if (auto.choreoAuto || oldAutos.contains(auto)) continue;
        for (final path in oldPaths) {
          if (auto.getAllPathNames().contains(path.name)) {
            throw ArgumentError(
                'The path "${path.name}" is used by the auto "${auto.name}". Take it out of that auto first, or delete the auto too.');
          }
        }
      }
    }

    checkUse();
    final names = [
      for (final a in oldAutos) 'Auto "${a.name}"',
      for (final p in oldPaths) 'Path "${p.name}"',
    ];
    if (!await _approved(
        names.length == 1
            ? 'Delete this ${oldPaths.isEmpty ? 'auto' : 'path'}?'
            : 'Delete these ${names.length} items?',
        names.join('\n'))) {
      return declined;
    }
    checkUse();
    delete(oldPaths.toList(), oldAutos.toList());

    onChanged?.call(
        names.length == 1 ? names.single : '${names.length} deleted items', () {
      for (final p in oldPaths) {
        if (paths().any((o) => o.name.toLowerCase() == p.name.toLowerCase())) {
          throw StateError('There is a new path named "${p.name}" now.');
        }
      }
      for (final a in oldAutos) {
        if (autos().any((o) => o.name.toLowerCase() == a.name.toLowerCase())) {
          throw StateError('There is a new auto named "${a.name}" now.');
        }
      }
      oldPaths.forEach(addPath);
      oldAutos.forEach(addAuto);
    });
    return 'Deleted: ${names.join(', ')}. The user can undo it with the button in the chat.';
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

  List<Translation2d> _readPoints(dynamic raw) {
    if (raw is! List || raw.length < 2) {
      throw ArgumentError('A path needs at least 2 waypoints');
    }

    final size = fieldSize();
    final anchors = <Translation2d>[];
    for (final w in raw) {
      final x = w is Map ? w['x'] : null, y = w is Map ? w['y'] : null;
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
    return anchors;
  }

  List<Waypoint> _buildWaypoints(List<Translation2d> anchors, List raw) {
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
    return waypoints;
  }

  Future<String> _createPath(Map<String, dynamic> input) async {
    final name = _newName(input['name'], paths().map((p) => p.name));
    final raw = input['waypoints'];
    final anchors = _readPoints(raw);
    final waypoints = _buildWaypoints(anchors, raw);

    if (!await _approved(
        'Create the path "$name"?', anchors.map(_point).join('  to  '))) {
      return declined;
    }
    _newName(name, paths().map((p) => p.name));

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
    final (commands, description) = _readSteps(input['steps']);

    if (!await _approved('Create the auto "$name"?', _numbered(description))) {
      return declined;
    }
    _newName(name, autos().map((a) => a.name));

    final auto = newAuto(name);
    auto.sequence = SequentialCommandGroup(commands: commands);
    addAuto(auto);
    return _autoResult('Created', auto, commands, description);
  }

  static String _numbered(List<String> lines) => [
        for (int i = 0; i < lines.length; i++) '${i + 1}. ${lines[i]}'
      ].join('\n');

  (List<Command>, List<String>) _readSteps(dynamic steps) {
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

    return (commands, description);
  }

  String _autoResult(String verb, PathPlannerAuto auto, List<Command> commands,
      List<String> description) {
    events().addAll(commands.whereType<NamedCommand>().map((c) => c.name!));

    final gaps = findAutoGaps(auto, paths());
    return gaps.isEmpty
        ? '$verb auto "${auto.name}": ${description.join(', ')}'
        : '$verb auto "${auto.name}". Warning: ${gaps.join('; ')}';
  }

  void _checkLock(String kind, String name) {
    final reason = lockedReason?.call(kind, name);
    if (reason != null) throw StateError(reason);
  }

  static void _copyInto(PathPlannerPath target, PathPlannerPath source) {
    target.waypoints = source.waypoints;
    target.globalConstraints = source.globalConstraints;
    target.useDefaultConstraints = source.useDefaultConstraints;
    target.goalEndState = source.goalEndState;
    target.idealStartingState = source.idealStartingState;
    target.eventMarkers = source.eventMarkers;
    // Linked points follow this position in every path that uses them
    for (final w in target.waypoints) {
      if (w.linkedName case final String link) {
        Waypoint.linked[link] = Pose2d(
            w.anchor, Waypoint.linked[link]?.rotation ?? const Rotation2d());
      }
    }
  }

  Future<String> _editPath(Map<String, dynamic> input) async {
    final String name = input['name'];
    PathPlannerPath find() => paths().firstWhere((p) => p.name == name,
        orElse: () => throw ArgumentError('There is no path named "$name"'));
    final path = find();
    _checkLock('path', name);

    // Work on a copy, so nothing changes unless everything is valid and approved
    final edited = path.duplicate(name);
    final notes = <String>[];

    if (input['waypoints'] != null) {
      final raw = input['waypoints'] as List;
      final anchors = _readPoints(raw);
      if (anchors.length == path.waypoints.length) {
        for (int i = 0; i < anchors.length; i++) {
          final w = edited.waypoints[i];
          final old = w.anchor;
          if (old.getDistance(anchors[i]) > 0.001) {
            final linkedName = w.linkedName;
            w.linkedName = null; // Not approved yet, so don't move the link
            w.move(anchors[i].x, anchors[i].y);
            w.linkedName = linkedName;
            notes.add('Point ${i + 1}: ${_point(old)} to ${_point(anchors[i])}'
                '${linkedName == null ? '' : ' (linked as "$linkedName": moves in every path that uses it)'}');
          }
          final heading = raw[i]['heading'];
          if (heading is num) {
            w.setHeading(Rotation2d.fromDegrees(heading));
            notes.add('Point ${i + 1}: heading $heading°');
          }
        }
      } else {
        if (path.eventMarkers.isNotEmpty ||
            path.constraintZones.isNotEmpty ||
            path.rotationTargets.isNotEmpty ||
            path.pointTowardsZones.isNotEmpty ||
            path.waypoints.any((w) => w.linkedName != null)) {
          throw ArgumentError(
              'This path has events, zones, rotation targets or linked points that are tied to its '
              '${path.waypoints.length} points. Keep the same number of points, or create a new path.');
        }
        edited.waypoints = _buildWaypoints(anchors, raw);
        notes.add('New route: ${anchors.map(_point).join('  to  ')}');
      }
    }

    num? limit(String key) {
      final value = input[key] as num?;
      if (value != null && (value <= 0 || value > 2000)) {
        throw ArgumentError('"$key" is out of range');
      }
      return value;
    }

    final constraints = edited.globalConstraints.clone();
    void change(String key, String label, num old, void Function(num) apply) {
      final value = limit(key);
      if (value == null || value == old) return;
      apply(value);
      notes.add('$label: ${old.toStringAsFixed(2)} to $value');
    }

    change('max_velocity', 'Max speed (m/s)', constraints.maxVelocityMPS,
        (v) => constraints.maxVelocityMPS = v);
    change(
        'max_acceleration',
        'Max acceleration (m/s²)',
        constraints.maxAccelerationMPSSq,
        (v) => constraints.maxAccelerationMPSSq = v);
    change(
        'max_angular_velocity',
        'Max turning speed (deg/s)',
        constraints.maxAngularVelocityDeg,
        (v) => constraints.maxAngularVelocityDeg = v);
    change(
        'max_angular_acceleration',
        'Max turning acceleration (deg/s²)',
        constraints.maxAngularAccelerationDeg,
        (v) => constraints.maxAngularAccelerationDeg = v);
    if (constraints != edited.globalConstraints) {
      edited.globalConstraints = constraints;
      edited.useDefaultConstraints = false;
    }

    final startRotation = input['start_rotation'] as num?;
    if (startRotation != null) {
      notes.add(
          'Start rotation: ${edited.idealStartingState.rotation.degrees.toStringAsFixed(0)}° to $startRotation°');
      edited.idealStartingState = IdealStartingState(
          edited.idealStartingState.velocityMPS,
          Rotation2d.fromDegrees(startRotation));
    }
    final endRotation = input['end_rotation'] as num?;
    final endVelocity = input['end_velocity'] as num?;
    if (endVelocity != null && (endVelocity < 0 || endVelocity > 10)) {
      throw ArgumentError('"end_velocity" is out of range');
    }
    if (endRotation != null || endVelocity != null) {
      final old = edited.goalEndState;
      if (endRotation != null) {
        notes.add(
            'End rotation: ${old.rotation.degrees.toStringAsFixed(0)}° to $endRotation°');
      }
      if (endVelocity != null) {
        notes.add('End speed: ${old.velocityMPS} to $endVelocity m/s');
      }
      edited.goalEndState = GoalEndState(
          endVelocity ?? old.velocityMPS,
          endRotation == null
              ? old.rotation
              : Rotation2d.fromDegrees(endRotation));
    }

    for (final event in (input['add_events'] as List?) ?? const []) {
      final command = event is Map ? event['command'] : null;
      final position = event is Map ? event['position'] : null;
      if (command is! String ||
          command.isEmpty ||
          position is! num ||
          position < 0 ||
          position > edited.waypoints.length - 1) {
        throw ArgumentError(
            'An event needs a command and a position from 0 to ${edited.waypoints.length - 1}');
      }
      edited.eventMarkers.add(EventMarker(
        name: command,
        waypointRelativePos: position,
        command: NamedCommand(name: command),
      ));
      notes.add('Run $command at position $position');
    }

    if (notes.isEmpty) return 'That is how the path already is.';
    if (!await _approved('Change the path "$name"?', notes.join('\n'))) {
      return declined;
    }

    // The project may have been reloaded while the question was open
    final current = find();
    final before = current.duplicate(name);
    _copyInto(current, edited);
    savePath?.call(current);
    events().addAll([
      for (final m in edited.eventMarkers)
        if (m.command case NamedCommand(name: final String n)) n
    ]);
    onChanged?.call('path "$name"', () {
      final target = find();
      _copyInto(target, before);
      savePath?.call(target);
    });
    return 'Changed "$name":\n${notes.join('\n')}';
  }

  Future<String> _editAuto(Map<String, dynamic> input) async {
    final String name = input['name'];
    PathPlannerAuto find() => autos().firstWhere((a) => a.name == name,
        orElse: () => throw ArgumentError('There is no auto named "$name"'));
    final auto = find();
    _checkLock('auto', name);
    if (auto.choreoAuto) {
      throw ArgumentError('Autos that use Choreo paths cannot be changed here');
    }
    if (auto.sequence.commands.any((c) => c is CommandGroup)) {
      throw ArgumentError(
          'This auto has command groups (things that run at the same time), which would be lost. '
          'Tell the user what to change by hand, or create a new auto.');
    }

    final (commands, description) = _readSteps(input['steps']);
    if (!await _approved(
        'Change the auto "$name"?', 'New steps:\n${_numbered(description)}')) {
      return declined;
    }

    final current = find();
    final before = current.sequence;
    current.sequence = SequentialCommandGroup(commands: commands);
    saveAuto?.call(current);
    onChanged?.call('auto "$name"', () {
      final target = find();
      target.sequence = before;
      saveAuto?.call(target);
    });
    return _autoResult('Changed', current, commands, description);
  }
}
