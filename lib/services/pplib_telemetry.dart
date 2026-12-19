import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:nt4/nt4.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/services/match_recorder.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';

/// One NT4 connection to a single address.
class _Conn {
  final String address;
  late final NT4Client client;
  late final NT4Subscription vel;
  late final NT4Subscription currentPose;
  late final NT4Subscription activePath;
  late final NT4Subscription targetPose;
  late final NT4Topic hotReloadPath;
  late final NT4Topic hotReloadAuto;
  bool connected = false;

  _Conn(this.address, void Function(_Conn, bool) onStatus) {
    client = NT4Client(
      serverBaseAddress: address,
      onConnect: () {
        connected = true;
        onStatus(this, true);
      },
      onDisconnect: () {
        connected = false;
        onStatus(this, false);
      },
    );
    vel = client.subscribePeriodic('/PathPlanner/vel', 0.033);
    currentPose = client.subscribePeriodic('/PathPlanner/currentPose', 0.033);
    activePath = client.subscribeAllSamples('/PathPlanner/activePath');
    targetPose = client.subscribePeriodic('/PathPlanner/targetPose', 0.033);
    hotReloadPath = client.publishNewTopic(
        '/PathPlanner/HotReload/hotReloadPath', NT4TypeStr.typeStr);
    hotReloadAuto = client.publishNewTopic(
        '/PathPlanner/HotReload/hotReloadAuto', NT4TypeStr.typeStr);
  }
}

class PPLibTelemetry {
  // The NT4 client can hang for a long time when its address is changed while it is
  // still trying to reach an unreachable host (e.g. Simulator -> Robot -> Simulator
  // left the page loading forever). So instead of re-pointing one client, there is one
  // client per address and switching only changes which one is active.
  final Map<String, _Conn> _conns = {};
  late _Conn _active;

  /// Records autos for the match reports, whatever page is open
  final MatchRecorder recorder = MatchRecorder();

  final StreamController<bool> _statusController =
      StreamController<bool>.broadcast();
  final StreamController<List<num>> _velController =
      StreamController<List<num>>.broadcast();
  final StreamController<Pose2d?> _poseController =
      StreamController<Pose2d?>.broadcast();
  final StreamController<List<Pose2d>?> _pathController =
      StreamController<List<Pose2d>?>.broadcast();
  final StreamController<Pose2d?> _targetController =
      StreamController<Pose2d?>.broadcast();

  PPLibTelemetry({required String serverBaseAddress}) {
    _active = _connFor(serverBaseAddress);
  }

  _Conn _connFor(String address) {
    return _conns.putIfAbsent(address, () {
      final conn = _Conn(address, (c, connected) {
        if (identical(c, _active)) {
          _statusController.add(connected);
        }
      });
      bool isActive() => identical(conn, _active);

      conn.vel.stream().listen((vels) {
        if (isActive()) {
          _velController.add(
              (vels as List?)?.map((e) => e as num).toList() ?? [0, 0, 0, 0]);
        }
      });
      conn.currentPose.stream().listen((pose) {
        if (isActive()) {
          final decoded = (pose is List<int>)
              ? Pose2d.fromBytes(Uint8List.fromList(pose))
              : null;
          recorder.addPose(decoded);
          _poseController.add(decoded);
        }
      });
      conn.activePath.stream().listen((poses) {
        if (isActive()) {
          _pathController.add((poses is List<int>)
              ? Pose2d.listFromBytes(Uint8List.fromList(poses))
              : null);
        }
      });
      conn.targetPose.stream().listen((pose) {
        if (isActive()) {
          final decoded = (pose is List<int>)
              ? Pose2d.fromBytes(Uint8List.fromList(pose))
              : null;
          recorder.addTarget(decoded);
          _targetController.add(decoded);
        }
      });
      return conn;
    });
  }

  void setServerAddress(String serverAddress) {
    if (serverAddress == _active.address) return;
    _active = _connFor(serverAddress);
    _statusController.add(_active.connected);
  }

  String getServerAddress() {
    return _active.address;
  }

  void hotReloadPath(PathPlannerPath path) {
    String pathName = path.name;

    Map<String, dynamic> msgJson = {
      'name': pathName,
      'path': path.toJson(),
    };

    _active.client.addSample(_active.hotReloadPath, jsonEncode(msgJson));
  }

  void hotReloadAuto(PathPlannerAuto auto) {
    String autoName = auto.name;

    Map<String, dynamic> msgJson = {
      'name': autoName,
      'auto': auto.toJson(),
    };

    _active.client.addSample(_active.hotReloadAuto, jsonEncode(msgJson));
  }

  Stream<List<num>> velocitiesStream() => _velController.stream;

  Stream<Pose2d?> currentPoseStream() => _poseController.stream;

  Stream<List<Pose2d>?> currentPathStream() => _pathController.stream;

  Stream<Pose2d?> targetPoseStream() => _targetController.stream;

  Stream<bool> connectionStatusStream() async* {
    yield _active.connected;
    yield* _statusController.stream;
  }

  bool get isConnected => _active.connected;
}
