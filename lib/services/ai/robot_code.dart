import 'dart:convert';
import 'dart:io' show Platform, Process, ProcessResult;

import 'package:file/file.dart';
import 'package:path/path.dart' as p;
import 'package:pathplanner/util/safe_write.dart';

/// Reads and changes the robot's source code, and builds it
class RobotCode {
  static const Set<String> _sourceTypes = {
    '.java',
    '.kt',
    '.py',
    '.cpp',
    '.h',
  };
  static const int _maxFileSize = 1024 * 1024;

  final FileSystem fs;

  /// The robot project folder
  final String root;
  final Future<bool> Function(String title, String details) confirm;
  final void Function(String label, void Function() undo) onChanged;

  RobotCode({
    required this.fs,
    required this.root,
    required this.confirm,
    required this.onChanged,
  });

  /// The project folder of ".../src/main/deploy/pathplanner" (or ".../deploy/pathplanner")
  static String rootOf(String pathplannerDir, p.Context path) {
    final deploy = path.dirname(path.normalize(pathplannerDir));
    final above = path.dirname(deploy);
    return path.basename(above) == 'main' &&
            path.basename(path.dirname(above)) == 'src'
        ? path.dirname(path.dirname(above))
        : above;
  }

  p.Context get _path => fs.path;

  List<File> _files() {
    final src = fs.directory(_path.join(root, 'src'));
    // Python projects keep their code next to the deploy folder
    final dir = src.existsSync() ? src : fs.directory(root);
    if (!dir.existsSync()) return [];

    final files = <File>[];
    void walk(Directory d, int depth) {
      for (final e in d.listSync(followLinks: false)) {
        final name = _path.basename(e.path);
        if (e is File && _sourceTypes.contains(_path.extension(name))) {
          files.add(e);
        } else if (e is Directory &&
            depth < 20 &&
            !name.startsWith('.') &&
            !const {
              'build',
              'bin',
              'node_modules',
              'deploy',
              'logs',
              '__pycache__'
            }.contains(name)) {
          walk(e, depth + 1);
        }
      }
    }

    walk(dir, 0);
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  String _relative(File f) =>
      _path.relative(f.path, from: root).replaceAll('\\', '/');

  /// Only files that [list] shows can be opened, so nothing outside the robot code can be
  File _file(String name) {
    final wanted = name.replaceAll('\\', '/');
    for (final f in _files()) {
      if (_relative(f) == wanted) {
        if (f.lengthSync() > _maxFileSize) {
          throw ArgumentError('That file is too big');
        }
        return f;
      }
    }
    throw ArgumentError('There is no code file "$name". Use list_code.');
  }

  String list() {
    final files = _files();
    if (files.isEmpty) return 'No robot code found in this project.';
    return [
      for (final f in files.take(600))
        '${_relative(f)} (${(f.lengthSync() / 1024).toStringAsFixed(1)} KB)'
    ].join('\n');
  }

  String read(String name, {int from = 1, int? to}) {
    final lines = const LineSplitter().convert(_file(name).readAsStringSync());
    final end = to == null || to > lines.length ? lines.length : to;
    if (from < 1 || from > end) {
      throw ArgumentError('The file has ${lines.length} lines');
    }
    return [for (int i = from; i <= end; i++) '$i\t${lines[i - 1]}'].join('\n');
  }

  String search(String text) {
    if (text.trim().isEmpty) throw ArgumentError('Nothing to search for');
    final wanted = text.toLowerCase();
    final hits = <String>[];
    for (final f in _files()) {
      if (f.lengthSync() > _maxFileSize) continue;
      final List<String> lines;
      try {
        lines = const LineSplitter().convert(f.readAsStringSync());
      } on FileSystemException {
        continue; // Not text
      }
      for (int i = 0; i < lines.length; i++) {
        if (!lines[i].toLowerCase().contains(wanted)) continue;
        hits.add('${_relative(f)}:${i + 1}: ${lines[i].trim()}');
        if (hits.length >= 150) {
          return '${hits.join('\n')}\nThere are more, search for something longer.';
        }
      }
    }
    return hits.isEmpty ? 'Not found.' : hits.join('\n');
  }

  Future<String> edit(String name, String oldText, String newText) async {
    final file = _file(name);

    // Compare with plain line ends, but keep the ones the file uses
    String edited() {
      final content = file.readAsStringSync();
      final windows = content.contains('\r\n');
      String fit(String s) {
        final plain = s.replaceAll('\r\n', '\n');
        return windows ? plain.replaceAll('\n', '\r\n') : plain;
      }

      final old = fit(oldText);
      final count = old.isEmpty ? 0 : old.allMatches(content).length;
      if (count != 1) {
        throw ArgumentError(count == 0
            ? 'old_text was not found in the file. Read the file again and copy it exactly.'
            : 'old_text is in the file $count times. Include more lines around it.');
      }
      return content.replaceFirst(old, fit(newText));
    }

    edited();
    String mark(String text, String sign) =>
        const LineSplitter().convert(text).map((l) => '$sign $l').join('\n');
    final approved = await confirm(
        'Change the robot code in ${_relative(file)}?',
        '${mark(oldText, '-')}\n\n${mark(newText, '+')}');
    if (!approved) return 'The user said no. Nothing was changed.';

    final before = file.readAsStringSync();
    final after = edited();
    writeStringWithRetry(file, after);
    onChanged('code in ${_path.basename(file.path)}', () {
      if (file.readAsStringSync() != after) {
        throw StateError(
            'The file was changed again since, so it was left alone.');
      }
      writeStringWithRetry(file, before);
    });
    return 'Changed ${_relative(file)}. Run build_code to check that it compiles.';
  }

  /// The settings and command to run Gradle with, or null if this is not a Gradle project
  static ({String command, Map<String, String> environment})? gradle(
      FileSystem fs, String root) {
    final script =
        fs.path.join(root, Platform.isWindows ? 'gradlew.bat' : 'gradlew');
    if (!fs.file(script).existsSync()) return null;

    // Robot projects need the Java that came with the WPILib of that year
    String? year;
    final prefs =
        fs.file(fs.path.join(root, '.wpilib', 'wpilib_preferences.json'));
    if (prefs.existsSync()) {
      try {
        year = jsonDecode(prefs.readAsStringSync())['projectYear']?.toString();
      } catch (_) {
        // Use the Java that is installed
      }
    }
    final home = Platform.environment['HOME'] ?? '';
    final jdk = year == null || !RegExp(r'^\w+$').hasMatch(year)
        ? null
        : Platform.isWindows
            ? 'C:\\Users\\Public\\wpilib\\$year\\jdk'
            : '$home/wpilib/$year/jdk';
    return (
      command: script,
      environment: {
        if (jdk != null && fs.directory(jdk).existsSync()) 'JAVA_HOME': jdk,
      },
    );
  }

  Future<String> build() async {
    final setup = gradle(fs, root);
    if (setup == null) {
      throw StateError(
          'This project has no gradlew, so it cannot be built here.');
    }
    final ProcessResult result = await Process.run(
      setup.command,
      ['compileJava', '--console=plain'],
      workingDirectory: root,
      environment: setup.environment,
      runInShell: Platform.isWindows,
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    final output = '${result.stdout}\n${result.stderr}'.trim();
    final tail =
        output.length > 8000 ? output.substring(output.length - 8000) : output;
    return result.exitCode == 0
        ? 'The robot code compiles.'
        : 'The build failed:\n$tail';
  }
}
