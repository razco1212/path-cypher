import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file/file.dart' show FileSystem;
import 'package:nt4/nt4.dart';
import 'package:pathplanner/services/ai/robot_code.dart';
import 'package:pathplanner/services/match_recorder.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';

/// The Driver Station packet that enables or disables a robot
List<int> driverStationPacket(int sequence, {required bool autoEnabled}) => [
      sequence >> 8 & 0xff,
      sequence & 0xff,
      0x01,
      autoEnabled
          ? 0x06
          : 0x02, // Autonomous mode, with the enabled bit or without
      0x00,
      0x03, // Blue 1, because paths are drawn from the blue side
    ];

/// Robot projects include the driver station part of the simulator, but leave it switched
/// off (VS Code asks about it on each start). This turns it on for one start, without
/// changing the project.
const String _enableDriverStation = '''
allprojects { project ->
  project.afterEvaluate {
    project.extensions.findByName('wpi')?.sim?.halExtensions?.each {
      if (it.artifactId.get() == 'halsim_ds_socket') it.defaultEnabled.set(true)
    }
  }
}
''';

/// Runs the robot code in the WPILib simulator on this computer.
///
/// The enable signal only ever goes to this computer itself ([InternetAddress.loopbackIPv4]),
/// and only while a simulator started from here is running. A real robot can't be reached.
class RobotSim {
  static const int _ntPort = 5810;
  static const int _dsPort = 1110;

  // The client never stops reconnecting, so there is one for the whole app
  static NT4Client? _nt;
  static bool _ntConnected = false;
  static Uint8List? _pose, _target;
  static int _targetCount = 0;

  final FileSystem fs;
  final String root;

  Process? _process;
  final List<String> _output = [];
  bool _cancelRun = false;

  RobotSim(this.fs, this.root);

  bool get running => _process != null;

  static Future<bool> _portOpen() async {
    try {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, _ntPort,
          timeout: const Duration(milliseconds: 500));
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static NT4Client _connect() => _nt ??= () {
        final client = NT4Client(
          serverBaseAddress: '127.0.0.1',
          onConnect: () => _ntConnected = true,
          onDisconnect: () => _ntConnected = false,
        );
        client.subscribePeriodic('/SmartDashboard/', 0.1);
        client.subscribePeriodic('/FMSInfo/', 0.1);
        Uint8List? bytes(Object? v) =>
            v is List<int> ? Uint8List.fromList(v) : null;
        client
            .subscribePeriodic('/PathPlanner/currentPose', 0.02)
            .listen((v) => _pose = bytes(v));
        client.subscribePeriodic('/PathPlanner/targetPose', 0.02).listen((v) {
          _target = bytes(v);
          _targetCount++;
        });
        return client;
      }();

  Future<String> start() async {
    if (running) return 'The simulator is already running.';
    final setup = RobotCode.gradle(fs, root);
    if (setup == null) {
      throw StateError(
          'This project has no gradlew, so the simulator cannot be started from here.');
    }
    if (await _portOpen()) {
      throw StateError(
          'A simulator that was started outside this app is already running. Ask the user to close it first.');
    }

    _output.clear();
    final temp = await Directory.systemTemp.createTemp('cypher_planner_');
    final script = File('${temp.path}/driver_station.gradle')
      ..writeAsStringSync(_enableDriverStation);
    final process = _process = await Process.start(
      setup.command,
      ['simulateJava', '--console=plain', '--init-script', script.path],
      workingDirectory: root,
      environment: setup.environment,
      runInShell: Platform.isWindows,
    );
    void keep(Stream<List<int>> stream) => stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen((line) {
          _output.add(line);
          if (_output.length > 2000) _output.removeRange(0, 500);
        });
    keep(process.stdout);
    keep(process.stderr);
    process.exitCode.then((code) {
      _output.add('[the simulator closed, code $code]');
      if (identical(_process, process)) _process = null;
      temp.delete(recursive: true).ignore();
    });

    _connect();
    for (int i = 0; i < 180; i++) {
      await Future.delayed(const Duration(seconds: 1));
      if (!identical(_process, process)) {
        throw StateError('The simulator did not start:\n${output(80)}');
      }
      if (_ntConnected) {
        return 'The simulator is running, disabled. Last output:\n${output(25)}';
      }
    }
    await stop();
    throw StateError(
        'The simulator did not come up in 3 minutes:\n${output(60)}');
  }

  String output(int lines) => _output.isEmpty
      ? '(no output)'
      : _merge(_output.skip(max(0, _output.length - lines)));

  /// Robot code often prints the same line many times, so show it once with a count
  static String _merge(Iterable<String> lines) {
    final counts = <String, int>{};
    for (final line in lines) {
      if (line.trim().isNotEmpty) counts[line] = (counts[line] ?? 0) + 1;
    }
    return [
      for (final e in counts.entries.take(150))
        e.value == 1 ? e.key : '${e.key} (${e.value}x)'
    ].join('\n');
  }

  /// Stops an auto that is running, but leaves the simulator open
  void cancelRun() => _cancelRun = true;

  Future<String> stop() async {
    cancelRun();
    final process = _process;
    if (process == null) return 'The simulator is not running.';
    _process = null;
    // Gradle starts the simulator as a child, so close the whole tree
    if (Platform.isWindows) {
      await Process.run('taskkill', ['/PID', '${process.pid}', '/T', '/F']);
    } else {
      process.kill();
    }
    return 'The simulator was stopped.';
  }

  /// The dashboard list that offers [auto]
  String _findChooser(NT4Client client, String auto) {
    // Topic names can't be listed, so look for the ones the robot code publishes
    final names = <String>{'SendableChooser[0]', 'Auto Chooser', 'Auto Mode'};
    final code = RobotCode(
        fs: fs,
        root: root,
        confirm: (_, __) async => false,
        onChanged: (_, __) {});
    for (final line in code.search('putData').split('\n')) {
      for (final m in RegExp(r'"([^"]+)"').allMatches(line)) {
        names.add(m.group(1)!);
      }
    }

    final offered = <String>{};
    for (final name in names) {
      final options =
          client.getLastAnnouncedValueByName('/SmartDashboard/$name/options');
      if (options is! List) continue;
      if (options.contains(auto)) return name;
      offered.addAll(options.whereType<String>());
    }
    throw StateError(offered.isEmpty
        ? 'No list of autos was found on the dashboard. The robot code must publish an auto chooser with SmartDashboard.putData("name", chooser).'
        : 'The robot code does not offer "$auto". It offers: ${offered.join(', ')}. If it is new, restart the simulator.');
  }

  Future<String> runAuto(String auto, double seconds) async {
    if (!running) await start();
    final client = _connect();
    if (!_ntConnected) throw StateError('Not connected to the simulator yet.');

    // The lists arrive just after connecting
    String? chooser;
    for (int i = 0; chooser == null; i++) {
      try {
        chooser = _findChooser(client, auto);
      } on StateError {
        if (i >= 10) rethrow;
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }

    final topicName = '/SmartDashboard/$chooser/selected';
    final topic = client.publishNewTopic(topicName, NT4TypeStr.typeStr);
    final socket =
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    Timer? sender;
    final samples = <RunSample>[];
    final outputStart = _output.length;
    _cancelRun = false;
    bool stationAnswers = false;
    Object? red;

    try {
      bool enabled = false;
      int sequence = 0;
      sender = Timer.periodic(const Duration(milliseconds: 20), (_) {
        // Stop sending the moment our simulator is gone
        if (!running) return;
        socket.send(
            driverStationPacket(sequence++,
                autoEnabled: enabled && !_cancelRun),
            InternetAddress.loopbackIPv4,
            _dsPort);
      });

      await Future.delayed(const Duration(milliseconds: 300));
      client.addSample(topic, auto);
      for (int i = 0;; i++) {
        await Future.delayed(const Duration(milliseconds: 200));
        if (client.getLastAnnouncedValueByName(
                '/SmartDashboard/$chooser/active') ==
            auto) {
          break;
        }
        if (i >= 25) throw StateError('The auto could not be selected.');
        if (i % 5 == 4) client.addSample(topic, auto);
      }

      final targetsBefore = _targetCount;
      int lastCount = targetsBefore;
      enabled = true;
      final clock = Stopwatch()..start();
      double now() => clock.elapsedMilliseconds / 1000;
      while (now() < seconds && running && !_cancelRun) {
        await Future.delayed(const Duration(milliseconds: 20));
        final control =
            client.getLastAnnouncedValueByName('/FMSInfo/FMSControlData');
        if (control is int && control & 1 == 1) {
          stationAnswers = true;
          red = client.getLastAnnouncedValueByName('/FMSInfo/IsRedAlliance');
        }

        if (_targetCount != lastCount && _pose != null && _target != null) {
          lastCount = _targetCount;
          final pose = Pose2d.fromBytes(_pose!).translation;
          final target = Pose2d.fromBytes(_target!).translation;
          samples.add(RunSample(now(), target.x.toDouble(), target.y.toDouble(),
              pose.x.toDouble(), pose.y.toDouble()));
        }
      }
      enabled = false;
      await Future.delayed(const Duration(milliseconds: 300));
    } finally {
      sender?.cancel();
      socket.close();
      client.unpublishTopic(topic);
    }

    if (!stationAnswers) {
      throw StateError(
          'The simulator did not turn on. In build.gradle there must be the line "wpi.sim.addDriverstation()".');
    }
    final newOutput =
        _output.length >= outputStart ? _output.sublist(outputStart) : _output;
    return 'Ran as the ${red == true ? 'red' : 'blue'} alliance.\n${describeRun(samples)}\nOutput of the robot code during the run:\n'
        '${newOutput.isEmpty ? '(nothing)' : _merge(newOutput)}';
  }
}

/// How well a run followed its paths
String describeRun(List<RunSample> samples) {
  if (samples.length < 5) {
    return 'The auto ran, but the robot did not follow any path.';
  }
  final run = MatchRun(DateTime.now(), samples);
  double length(Translation2d Function(RunSample) point) {
    double sum = 0;
    for (int i = 1; i < samples.length; i++) {
      sum += point(samples[i]).getDistance(point(samples[i - 1]));
    }
    return sum;
  }

  final planned = length((s) => s.target), driven = length((s) => s.actual);
  final step = (samples.length / 40).ceil();
  return [
    'Followed paths from ${samples.first.time.toStringAsFixed(1)} s to ${samples.last.time.toStringAsFixed(1)} s.',
    'Planned distance ${planned.toStringAsFixed(2)} m, driven ${driven.toStringAsFixed(2)} m.',
    if (planned > 0.5 && driven < 0.1)
      'The simulated robot did not move at all: most likely the robot code does not simulate its drive. '
          'If so, the distances from the path below say nothing about the real robot.',
    'Distance from the path: average ${run.averageMiss.toStringAsFixed(2)} m, worst ${run.worst.miss.toStringAsFixed(2)} m '
        'at ${run.worst.time.toStringAsFixed(1)} s near (${run.worst.targetX.toStringAsFixed(2)}, ${run.worst.targetY.toStringAsFixed(2)}).',
    'time: planned x,y | driven x,y',
    for (int i = 0; i < samples.length; i += step)
      '${samples[i].time.toStringAsFixed(2)}: ${samples[i].targetX.toStringAsFixed(2)},${samples[i].targetY.toStringAsFixed(2)} | '
          '${samples[i].x.toStringAsFixed(2)},${samples[i].y.toStringAsFixed(2)}',
  ].join('\n');
}
