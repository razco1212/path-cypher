import 'dart:io';

import 'package:file/file.dart';

/// Writes [content] to [file], retrying a few times if the file is briefly locked
/// (OneDrive / antivirus / another program reading it on Windows). Without this a
/// failed write silently lost the edit ("Cannot open file" when dragging sliders).
/// Rethrows the last error if every attempt fails.
void writeStringWithRetry(File file, String content,
    {int attempts = 4, Duration delay = const Duration(milliseconds: 30)}) {
  for (int i = 1;; i++) {
    try {
      file.writeAsStringSync(content);
      return;
    } on FileSystemException {
      if (i >= attempts) rethrow;
      sleep(delay * i);
    }
  }
}
