import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/util/config_checks.dart';

List<String> _check({
  num mass = 52,
  num moi = 6.8,
  num wheel = 0.0508,
  num speed = 4.5,
  num cof = 1.2,
  num track = 0.55,
}) =>
    robotConfigWarnings(
      massKg: mass,
      moi: moi,
      wheelRadiusM: wheel,
      maxDriveSpeed: speed,
      wheelCOF: cof,
      trackwidthM: track,
    );

void main() {
  test('normal values give no warnings', () {
    expect(_check(), isEmpty);
  });

  test('wheel diameter or inches instead of radius is flagged', () {
    expect(_check(wheel: 0.1016), hasLength(1)); // 4 in diameter in meters
    expect(_check(wheel: 2.0).single, contains('Wheel radius'));
  });

  test('mass in pounds is flagged', () {
    expect(_check(mass: 120).single, contains('pounds'));
  });

  test('unusual MOI, speed, friction and trackwidth are flagged', () {
    expect(_check(moi: 60).single, contains('MOI'));
    expect(_check(speed: 12).single, contains('drive speed'));
    expect(_check(cof: 3).single, contains('friction'));
    expect(_check(track: 2).single, contains('Trackwidth'));
  });
}
