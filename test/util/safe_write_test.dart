import 'dart:convert';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:pathplanner/util/safe_write.dart';

class _FlakyFile extends Mock implements File {
  int calls = 0;
  final int failures;
  _FlakyFile(this.failures);

  @override
  void writeAsStringSync(String contents,
      {FileMode mode = FileMode.write,
      Encoding encoding = utf8,
      bool flush = false}) {
    calls++;
    if (calls <= failures) throw const FileSystemException('locked');
  }
}

void main() {
  test('writes normally', () {
    final fs = MemoryFileSystem();
    final f = fs.file('a.txt');
    writeStringWithRetry(f, 'hello');
    expect(f.readAsStringSync(), 'hello');
  });

  test('retries a locked file then succeeds', () {
    final f = _FlakyFile(2);
    writeStringWithRetry(f, 'x', delay: Duration.zero);
    expect(f.calls, 3);
  });

  test('gives up after all attempts', () {
    final f = _FlakyFile(10);
    expect(() => writeStringWithRetry(f, 'x', delay: Duration.zero),
        throwsA(isA<FileSystemException>()));
    expect(f.calls, 4);
  });
}
