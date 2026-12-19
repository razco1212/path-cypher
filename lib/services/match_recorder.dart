import 'dart:async';
import 'dart:convert';

import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the robot should have been and where it was, at one moment
class RunSample {
  final double time;
  final double targetX, targetY, x, y;

  const RunSample(this.time, this.targetX, this.targetY, this.x, this.y);

  Translation2d get target => Translation2d(targetX, targetY);

  Translation2d get actual => Translation2d(x, y);

  double get miss => actual.getDistance(target).toDouble();

  List<double> toJson() => [
        for (final v in [time, targetX, targetY, x, y])
          (v * 1000).roundToDouble() / 1000
      ];

  factory RunSample.fromJson(List<dynamic> json) {
    final v = [for (final n in json) (n as num).toDouble()];
    return RunSample(v[0], v[1], v[2], v[3], v[4]);
  }
}

/// One recorded autonomous run
class MatchRun {
  final DateTime started;
  final List<RunSample> samples;

  MatchRun(this.started, this.samples);

  double get seconds => samples.last.time;

  double get averageMiss =>
      samples.fold(0.0, (sum, s) => sum + s.miss) / samples.length;

  RunSample get worst => samples.reduce((a, b) => b.miss > a.miss ? b : a);

  Map<String, dynamic> toJson() => {
        'started': started.toIso8601String(),
        'samples': [for (final s in samples) s.toJson()],
      };

  factory MatchRun.fromJson(Map<String, dynamic> json) => MatchRun(
        DateTime.parse(json['started']),
        [for (final s in json['samples']) RunSample.fromJson(s)],
      );
}

/// Records what PathPlannerLib publishes while the robot follows paths.
/// A run ends when nothing has been followed for [quiet].
class MatchRecorder {
  static const Duration quiet = Duration(seconds: 10);
  static const int minSamples = 15;
  static const int maxRuns = 15;
  static const int maxSamples = 3000;

  final DateTime Function() now;
  SharedPreferences? _prefs;
  Pose2d? _pose;
  Timer? _timer;
  DateTime? _lastSample;
  MatchRun? _current;
  final List<MatchRun> _saved = [];

  MatchRecorder({this.now = DateTime.now});

  /// Loads earlier runs, and keeps saving new ones
  void attach(SharedPreferences prefs) {
    _prefs = prefs;
    _saved.clear();
    for (final text in prefs.getStringList(PrefsKeys.matchRuns) ?? []) {
      try {
        _saved.add(MatchRun.fromJson(jsonDecode(text)));
      } catch (_) {
        // Skip a damaged entry
      }
    }
  }

  /// Newest first, including the one being recorded
  List<MatchRun> get runs => [
        if (_current != null && _current!.samples.length >= minSamples)
          _current!,
        ..._saved,
      ];

  void addPose(Pose2d? pose) => _pose = pose;

  void addTarget(Pose2d? target) {
    final pose = _pose;
    if (target == null || pose == null) return;

    final time = now();
    if (_lastSample != null && time.difference(_lastSample!) >= quiet) {
      finish();
    }
    _lastSample = time;
    final run = _current ??= MatchRun(time, []);
    if (run.samples.length < maxSamples) {
      run.samples.add(RunSample(
        time.difference(run.started).inMilliseconds / 1000,
        target.translation.x.toDouble(),
        target.translation.y.toDouble(),
        pose.translation.x.toDouble(),
        pose.translation.y.toDouble(),
      ));
    }

    _timer?.cancel();
    _timer = Timer(quiet, finish);
  }

  /// Ends the current run and saves it
  void finish() {
    _timer?.cancel();
    final run = _current;
    _current = null;
    // A few samples are just the old value NetworkTables sends on connecting
    if (run == null || run.samples.length < minSamples) return;

    _saved.insert(0, run);
    if (_saved.length > maxRuns) _saved.removeRange(maxRuns, _saved.length);
    _save();
  }

  void clear() {
    _timer?.cancel();
    _current = null;
    _saved.clear();
    _save();
  }

  void _save() {
    _prefs?.setStringList(
        PrefsKeys.matchRuns, [for (final r in _saved) jsonEncode(r.toJson())]);
  }
}
