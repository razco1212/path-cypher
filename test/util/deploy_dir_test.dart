import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:pathplanner/util/deploy_dir.dart';

void main() {
  late MemoryFileSystem fs;
  const project = '/proj';

  setUp(() => fs = MemoryFileSystem());

  String resolve() => resolveDeployDirectory(fs, project).path;

  test('gradle project defaults to src/main/deploy', () {
    fs.file(join(project, 'build.gradle')).createSync(recursive: true);
    fs.directory(join(project, 'src', 'main')).createSync(recursive: true);
    expect(resolve(), join(project, 'src', 'main', 'deploy'));
  });

  test('gradle project with deploy in the root uses it', () {
    fs.file(join(project, 'build.gradle')).createSync(recursive: true);
    fs.directory(join(project, 'deploy')).createSync(recursive: true);
    expect(resolve(), join(project, 'deploy'));
  });

  test('an existing pathplanner folder wins over layout guesses', () {
    fs.file(join(project, 'build.gradle')).createSync(recursive: true);
    fs.directory(join(project, 'src', 'main')).createSync(recursive: true);
    fs
        .directory(join(project, 'deploy', 'pathplanner'))
        .createSync(recursive: true);
    expect(resolve(), join(project, 'deploy'));
  });

  test('src/main/deploy/pathplanner wins when both exist', () {
    fs
        .directory(join(project, 'src', 'main', 'deploy', 'pathplanner'))
        .createSync(recursive: true);
    fs
        .directory(join(project, 'deploy', 'pathplanner'))
        .createSync(recursive: true);
    expect(resolve(), join(project, 'src', 'main', 'deploy'));
  });

  test('non gradle project uses deploy in the root', () {
    fs.directory(project).createSync(recursive: true);
    expect(resolve(), join(project, 'deploy'));
  });
}
