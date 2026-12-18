/// Sanity checks for the robot config values. They don't block anything, they only
/// point out values that are almost always a unit or typing mistake.
List<String> robotConfigWarnings({
  required num massKg,
  required num moi,
  required num wheelRadiusM,
  required num maxDriveSpeed,
  required num wheelCOF,
  required num trackwidthM,
}) {
  final warnings = <String>[];

  if (wheelRadiusM > 0.075) {
    warnings.add(
        'Wheel radius is ${(wheelRadiusM * 100).toStringAsFixed(1)} cm. Is that the diameter, or inches? Typical swerve wheels have a radius of about 3.8-5 cm (1.5-2 in).');
  } else if (wheelRadiusM < 0.02) {
    warnings.add(
        'Wheel radius is only ${(wheelRadiusM * 100).toStringAsFixed(1)} cm. Check it is in meters.');
  }

  if (massKg > 75) {
    warnings.add(
        'Robot mass is ${massKg.toStringAsFixed(1)} kg. Is that pounds? (Type 120lb to convert.)');
  } else if (massKg < 15) {
    warnings.add(
        'Robot mass is only ${massKg.toStringAsFixed(1)} kg, which is very light for an FRC robot.');
  }

  if (moi > 15 || moi < 1) {
    warnings.add(
        'Robot MOI is ${moi.toStringAsFixed(2)} kg*m². Most FRC robots are between about 3 and 8. A SysID angular result is the most accurate source.');
  }

  if (maxDriveSpeed > 7 || maxDriveSpeed < 1.5) {
    warnings.add(
        'True max drive speed is ${maxDriveSpeed.toStringAsFixed(1)} m/s. Most swerve robots measure about 3.5-5.5 m/s under load.');
  }

  if (wheelCOF > 2.0 || wheelCOF < 0.8) {
    warnings.add(
        'Wheel friction (COF) is ${wheelCOF.toStringAsFixed(2)}. Carpet is usually about 1.0-1.5.');
  }

  if (trackwidthM > 1.5) {
    warnings.add(
        'Trackwidth is ${trackwidthM.toStringAsFixed(2)} m, which is wider than most robots. Check it is in meters.');
  }

  return warnings;
}
