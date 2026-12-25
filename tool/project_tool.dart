// Lists, checks, creates and edits paths and autos from the command line, without the app.
// It runs through `flutter test` because the path code needs Flutter. See README.md.
import 'dart:convert';
import 'dart:io';

import 'package:file/local.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/pages/project/project_page.dart';
import 'package:pathplanner/path/path_constraints.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/services/ai/project_tools.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/widgets/field_image.dart';

void main() {
  test('project tool', () async {
    final env = Platform.environment;
    final command = jsonDecode(env['PP_COMMAND'] ?? '{"tool":"list_project"}')
        as Map<String, dynamic>;
    final projectDir = env['PP_PROJECT'];
    if (projectDir == null) {
      fail('Set PP_PROJECT to the robot project folder');
    }

    const fs = LocalFileSystem();
    var deploy = join(projectDir, 'src', 'main', 'deploy', 'pathplanner');
    if (!fs.directory(deploy).existsSync()) {
      deploy = join(projectDir, 'deploy', 'pathplanner');
    }
    if (!fs.directory(deploy).existsSync()) {
      fail('No PathPlanner files in $projectDir');
    }

    final settingsFile = fs.file(join(deploy, 'settings.json'));
    final Map<String, dynamic> settings = settingsFile.existsSync()
        ? jsonDecode(settingsFile.readAsStringSync())
        : {};
    num setting(String key, num fallback) => settings[key] ?? fallback;

    final pathsDir = join(deploy, 'paths');
    final autosDir = join(deploy, 'autos');
    final paths = await PathPlannerPath.loadAllPathsInDir(pathsDir, fs);
    final autos = await PathPlannerAuto.loadAllAutosInDir(autosDir, fs);

    PathConstraints constraints() => PathConstraints(
          maxVelocityMPS:
              setting(PrefsKeys.defaultMaxVel, Defaults.defaultMaxVel),
          maxAccelerationMPSSq:
              setting(PrefsKeys.defaultMaxAccel, Defaults.defaultMaxAccel),
          maxAngularVelocityDeg:
              setting(PrefsKeys.defaultMaxAngVel, Defaults.defaultMaxAngVel),
          maxAngularAccelerationDeg: setting(
              PrefsKeys.defaultMaxAngAccel, Defaults.defaultMaxAngAccel),
          nominalVoltage: setting(
              PrefsKeys.defaultNominalVoltage, Defaults.defaultNominalVoltage),
        );

    // An optional "folder" for new items, which must already exist
    String? folder(String key) {
      final wanted = command['input']?['folder'] as String?;
      if (wanted != null && !(settings[key] ?? []).contains(wanted)) {
        throw ArgumentError('There is no folder "$wanted"');
      }
      return wanted;
    }

    final tools = ProjectTools(
      paths: () => paths,
      autos: () => autos,
      events: () => ProjectPage.events,
      fieldSize: () => FieldImage.defaultField.getFieldSizeMeters(),
      defaultConstraints: constraints,
      newPath: (name) => PathPlannerPath.defaultPath(
        pathDir: pathsDir,
        name: name,
        fs: fs,
        folder: folder('pathFolders'),
        constraints: constraints(),
      ),
      newAuto: (name) => PathPlannerAuto.defaultAuto(
        autoDir: autosDir,
        name: name,
        fs: fs,
        folder: folder('autoFolders'),
      ),
      addPath: (path) {
        path.generateAndSavePath();
        paths.add(path);
      },
      addAuto: (auto) {
        auto.saveFile();
        autos.add(auto);
      },
    );

    final result = await tools.run(command['tool'],
        Map<String, dynamic>.from(command['input'] as Map? ?? {}));
    // ignore: avoid_print
    print('RESULT: $result');
  });
}
