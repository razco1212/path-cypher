import 'package:file/file.dart';
import 'package:path/path.dart';

/// Finds the deploy folder that holds the `pathplanner` and `choreo` folders for a
/// project. Prefers a folder that already holds PathPlanner files, so projects that keep
/// `deploy` in the project root (common with C++) are not forced into `src/main/deploy`.
Directory resolveDeployDirectory(FileSystem fs, String projectDir) {
  final srcDeploy = fs.directory(join(projectDir, 'src', 'main', 'deploy'));
  final rootDeploy = fs.directory(join(projectDir, 'deploy'));

  if (fs.directory(join(srcDeploy.path, 'pathplanner')).existsSync()) {
    return srcDeploy;
  }
  if (fs.directory(join(rootDeploy.path, 'pathplanner')).existsSync()) {
    return rootDeploy;
  }

  final isGradleProject =
      fs.file(join(projectDir, 'build.gradle')).existsSync();
  if (isGradleProject) {
    final hasSrcMain =
        fs.directory(join(projectDir, 'src', 'main')).existsSync();
    if (!hasSrcMain && rootDeploy.existsSync()) {
      return rootDeploy;
    }
    return srcDeploy;
  }
  return rootDeploy;
}
