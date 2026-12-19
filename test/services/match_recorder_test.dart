import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/services/match_recorder.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/dialogs/match_report_dialog.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

Pose2d at(num x, num y) => Pose2d(Translation2d(x, y), const Rotation2d());

/// Records a straight run where the robot is once [off] meters to the side
void drive(MatchRecorder recorder, void Function(Duration) wait,
    {int samples = 20, double off = 0.3}) {
  for (int i = 0; i < samples; i++) {
    wait(const Duration(milliseconds: 100));
    recorder.addPose(at(1 + i * 0.1, 2 + (i == 10 ? off : 0)));
    recorder.addTarget(at(1 + i * 0.1, 2));
  }
}

void main() {
  late DateTime time;
  void wait(Duration d) => time = time.add(d);
  setUp(() => time = DateTime(2026, 12, 19, 20));

  test('records runs, splits them after a pause and keeps them', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final recorder = MatchRecorder(now: () => time)..attach(prefs);

    drive(recorder, wait);
    wait(const Duration(seconds: 30));
    drive(recorder, wait, off: 0.05);
    wait(const Duration(seconds: 30));
    // The single old value sent on connecting is not a run
    drive(recorder, wait, samples: 1);
    recorder.finish();

    expect(recorder.runs.length, 2);
    final first = recorder.runs.last;
    expect(first.worst.miss, closeTo(0.3, 0.001));
    expect(first.worst.time, closeTo(1.0, 0.001));
    expect(first.seconds, closeTo(1.9, 0.001));

    final reloaded = MatchRecorder()..attach(prefs);
    expect(reloaded.runs.length, 2);
    expect(reloaded.runs.last.worst.miss, closeTo(0.3, 0.001));
  });

  testWidgets('report shows the biggest miss', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final recorder = MatchRecorder(now: () => time);
    drive(recorder, wait);
    recorder.finish();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MatchReportDialog(
            recorder: recorder, fieldImage: FieldImage.defaultField),
      ),
    ));
    await tester.pump();

    expect(find.textContaining('biggest miss 30 cm'), findsOneWidget);
  });
}
