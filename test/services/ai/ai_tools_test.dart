import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/path/path_constraints.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/path/waypoint.dart';
import 'package:pathplanner/services/ai/ai_tools.dart';
import 'package:pathplanner/services/ai/project_tools.dart';
import 'package:pathplanner/services/ai/robot_code.dart';
import 'package:pathplanner/services/ai/robot_sim.dart';
import 'package:pathplanner/services/ai/wpilog.dart';
import 'package:pathplanner/services/match_recorder.dart';

void main() {
  group('paths and autos', () {
    final fs = MemoryFileSystem();
    late List<PathPlannerPath> paths;
    late List<PathPlannerAuto> autos;
    late List<String> questions;
    late List<void Function()> undo;
    late bool approve;
    String? locked;

    ProjectTools tools() => ProjectTools(
          paths: () => paths,
          autos: () => autos,
          events: () => <String>{},
          fieldSize: () => const Size(16, 8),
          defaultConstraints: PathConstraints.new,
          newPath: (name) =>
              PathPlannerPath.defaultPath(pathDir: '/', fs: fs, name: name),
          newAuto: (name) =>
              PathPlannerAuto.defaultAuto(autoDir: '/', fs: fs, name: name),
          addPath: paths.add,
          addAuto: autos.add,
          confirm: (title, details) async {
            questions.add('$title $details');
            return approve;
          },
          onChanged: (_, u) => undo.add(u),
          deleteItems: (p, a) {
            p.forEach(paths.remove);
            a.forEach(autos.remove);
          },
          lockedReason: (_, __) => locked,
        );

    List<Map<String, num>> points(num x) => [
          {'x': 1, 'y': 1},
          {'x': x, 'y': 2},
        ];

    setUp(() {
      paths = [];
      autos = [];
      questions = [];
      undo = [];
      approve = true;
      locked = null;
      Waypoint.linked.clear();
    });

    test('creates only what is valid and approved', () async {
      await tools().run('create_path', {'name': 'A', 'waypoints': points(5)});
      expect(paths.single.waypoints.last.anchor.x, 5);
      await tools().run('create_auto', {
        'name': 'Auto',
        'steps': [
          {'type': 'path', 'name': 'A'},
          {'type': 'wait', 'seconds': 1},
        ],
      });
      expect(autos.single.getAllPathNames(), ['A']);

      for (final bad in [
        {'name': '../x', 'waypoints': points(5)},
        {'name': 'B', 'waypoints': points(50)},
        {'name': 'a', 'waypoints': points(5)},
      ]) {
        await expectLater(tools().run('create_path', bad), throwsArgumentError);
      }
      approve = false;
      await tools().run('create_path', {'name': 'C', 'waypoints': points(5)});
      expect(paths.length, 1);
    });

    test('deletes only when approved, and can undo it', () async {
      await tools().run('create_path', {'name': 'A', 'waypoints': points(5)});
      await tools().run('create_auto', {
        'name': 'Auto',
        'steps': [
          {'type': 'path', 'name': 'A'},
        ],
      });
      const path = {'kind': 'path', 'name': 'A'};
      const auto = {'kind': 'auto', 'name': 'Auto'};

      // The auto still needs its path
      await expectLater(
          tools().run('delete_items', {
            'items': [path]
          }),
          throwsArgumentError);

      final both = {
        'items': [auto, path]
      };
      approve = false;
      await tools().run('delete_items', both);
      expect(paths.length + autos.length, 2);
      expect(questions.last, 'Delete these 2 items? Auto "Auto"\nPath "A"');

      approve = true;
      locked = 'locked';
      await expectLater(tools().run('delete_items', both), throwsArgumentError);
      locked = null;
      await tools().run('delete_items', both);
      expect(paths.length + autos.length, 0);

      undo.last();
      expect(paths.single.name, 'A');
      expect(autos.single.getAllPathNames(), ['A']);
      expect(undo.last, throwsStateError);
    });

    test('changes a path, shows what changes, and can undo it', () async {
      await tools().run('create_path', {'name': 'A', 'waypoints': points(5)});
      final path = paths.single;
      final before = jsonEncode(path);
      final edit = {
        'name': 'A',
        'waypoints': points(6),
        'max_velocity': 2,
        'end_rotation': 90,
        'add_events': [
          {'command': 'Shoot', 'position': 0.5}
        ],
      };

      approve = false;
      await tools().run('edit_path', edit);
      expect(jsonEncode(path), before);
      expect(questions.last, contains('(5.00, 2.00) to (6.00, 2.00)'));

      approve = true;
      await tools().run('edit_path', edit);
      expect(path.waypoints.last.anchor.x, 6);
      expect(path.globalConstraints.maxVelocityMPS, 2);
      expect(path.useDefaultConstraints, isFalse);
      expect(path.goalEndState.rotation.degrees, closeTo(90, 0.01));
      expect(path.eventMarkers.single.name, 'Shoot');

      undo.single();
      expect(jsonEncode(path), before);
    });

    test('keeps events by refusing another number of points', () async {
      await tools().run('create_path', {'name': 'A', 'waypoints': points(5)});
      await tools().run('edit_path', {
        'name': 'A',
        'add_events': [
          {'command': 'Shoot', 'position': 1}
        ],
      });
      await expectLater(
          tools().run('edit_path', {
            'name': 'A',
            'waypoints': [
              ...points(5),
              {'x': 7, 'y': 3}
            ],
          }),
          throwsArgumentError);
    });

    test('a refused change does not move linked points', () async {
      await tools().run('create_path', {'name': 'A', 'waypoints': points(5)});
      final path = paths.single;
      path.waypoints.last.linkedName = 'pickup';
      final edit = {'name': 'A', 'waypoints': points(6)};
      approve = false;
      await tools().run('edit_path', edit);
      expect(Waypoint.linked['pickup']!.translation.x, 5);
      expect(questions.last, contains('pickup'));
      approve = true;
      await tools().run('edit_path', edit);
      expect(Waypoint.linked['pickup']!.translation.x, 6);
    });

    test('does not touch locked items', () async {
      await tools().run('create_path', {'name': 'A', 'waypoints': points(5)});
      locked = 'locked';
      await expectLater(
          tools().run('edit_path', {'name': 'A', 'max_velocity': 1}),
          throwsStateError);
    });
  });

  group('robot code', () {
    late MemoryFileSystem fs;
    late bool approve;
    final undo = <void Function()>[];
    RobotCode code() => RobotCode(
        fs: fs,
        root: '/robot',
        confirm: (_, __) async => approve,
        onChanged: (_, u) => undo.add(u));

    setUp(() {
      fs = MemoryFileSystem();
      approve = true;
      undo.clear();
      fs.file('/robot/src/main/java/A.java')
        ..createSync(recursive: true)
        ..writeAsStringSync('class A {\r\n  int x = 1; // \$1\r\n}\r\n');
      fs.file('/secret.java').writeAsStringSync('secret');
      fs.file('/robot/.env').writeAsStringSync('secret');
    });

    test('finds the project folder', () {
      expect(RobotCode.rootOf('/robot/src/main/deploy/pathplanner', fs.path),
          '/robot');
      expect(RobotCode.rootOf('/robot/deploy/pathplanner', fs.path), '/robot');
    });

    test('reads only the code of the robot', () {
      expect(code().list(), startsWith('src/main/java/A.java'));
      expect(code().read('src/main/java/A.java', from: 2, to: 2),
          contains('int x'));
      expect(code().search('INT X'), contains('A.java:2'));
      for (final other in ['../secret.java', '/secret.java', '.env']) {
        expect(() => code().read(other), throwsArgumentError);
      }
    });

    test('changes code only when approved, and can undo it', () async {
      const file = 'src/main/java/A.java';
      final before = fs.file('/robot/$file').readAsStringSync();
      String now() => fs.file('/robot/$file').readAsStringSync();

      approve = false;
      await code().edit(file, 'int x = 1;', 'int x = 2;');
      expect(now(), before);
      approve = true;
      await code().edit(file, 'class A {\n  int x = 1;',
          'class A {\n  // costs \$5\n  int x = 2;');
      expect(
          now(), 'class A {\r\n  // costs \$5\r\n  int x = 2; // \$1\r\n}\r\n');
      undo.single();
      expect(now(), before);

      await expectLater(code().edit(file, 'nope', 'x'), throwsArgumentError);
    });
  });

  group('robot log', () {
    final out = BytesBuilder();
    void record(int entry, int micros, List<int> data) {
      final head = ByteData(17)
        ..setUint8(0, 0x7f)
        ..setUint32(1, entry, Endian.little)
        ..setUint32(5, data.length, Endian.little)
        ..setUint64(9, micros, Endian.little);
      out
        ..add(head.buffer.asUint8List())
        ..add(data);
    }

    List<int> int32(int v) =>
        (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
    void start(int id, String name, String type) => record(0, 0, [
          0,
          ...int32(id),
          ...int32(name.length),
          ...utf8.encode(name),
          ...int32(type.length),
          ...utf8.encode(type),
          ...int32(0),
        ]);
    List<int> floats(List<double> v) =>
        Float32List.fromList(v).buffer.asUint8List();

    setUpAll(() {
      out.add([...ascii.encode('WPILOG'), 0, 1, 0, 0, 0, 0]);
      start(1, 'DS:enabled', 'boolean');
      start(2, 'DS:autonomous', 'boolean');
      start(3, 'Drive: Speed, Volts | Gyro: yaw', 'float[]');
      start(4, 'messages', 'string');
      record(2, 1000000, [1]);
      record(1, 1000000, [0]);
      record(1, 2000000, [1]);
      for (int i = 0; i < 200; i++) {
        record(3, 2000000 + i * 10000, floats([i == 100 ? 9 : 1, 12, 90]));
      }
      record(4, 3000000, utf8.encode('CAN error on motor 5'));
      record(1, 4000000, [0]);
    });

    test('reads signals, modes and messages', () {
      final log = WpiLog.parse(out.toBytes());
      expect(log.signals['Drive/Speed']!.values.length, 200);
      expect(log.signals['Gyro/yaw']!.values.first, 90);
      final period = log.enabledPeriods().single;
      expect(period.mode, 'autonomous');
      expect(period.end - period.start, closeTo(2, 0.001));
      expect(describeLog(log), contains('CAN error on motor 5'));
      expect(describeTexts(log, 'can', null, null), contains('motor 5'));
      // A short spike must stay visible when the values are thinned out
      expect(describeSignals(log, ['Drive/Speed'], null, null),
          contains('1 to 9'));
    });

    test('survives a log that was cut off, refuses other files', () {
      final bytes = out.toBytes();
      final cut = WpiLog.parse(bytes.sublist(0, bytes.length - 5));
      expect(cut.signals, isNotEmpty);
      expect(() => WpiLog.parse(Uint8List(100)), throwsFormatException);
    });
  });

  test('the enable packet has the bits of the driver station protocol', () {
    expect(driverStationPacket(258, autoEnabled: true), [1, 2, 1, 6, 0, 3]);
    expect(driverStationPacket(0, autoEnabled: false)[3] & 0x04, 0);
  });

  test('tells when the simulated robot did not move', () {
    final text = describeRun(
        [for (int i = 0; i < 50; i++) RunSample(i * 0.1, i * 0.1, 0, 0, 0)]);
    expect(text, contains('did not move at all'));
  });

  test('every tool has a unique name and a description for the chat', () {
    final names = aiToolDefinitions.map((t) => t['name'] as String).toList();
    expect(names.toSet().length, names.length);
    for (final name in names) {
      expect(AiTools.describe(name, {'name': 'x'}), isNot(contains('_')));
    }
  });
}
