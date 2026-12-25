import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// The numbers of one signal in a robot log. Times are seconds since the log started.
class LogSignal {
  final String name;
  final List<double> times = [];
  final List<double> values = [];

  LogSignal(this.name);
}

class LogText {
  final double time;
  final String signal;
  final String text;

  const LogText(this.time, this.signal, this.text);
}

/// A part of the log in which the robot was enabled
class LogPeriod {
  final String mode;
  final double start, end;

  const LogPeriod(this.mode, this.start, this.end);
}

class _Entry {
  final String name;
  final String type;

  /// Signal names for each value of an array, once known
  List<String>? channels;

  _Entry(this.name, this.type);
}

/// Reads WPILib robot logs (.wpilog)
class WpiLog {
  static const int maxBytes = 400 * 1024 * 1024;

  final Map<String, LogSignal> signals = {};
  final List<LogText> texts = [];
  double duration = 0;

  WpiLog.parse(Uint8List bytes) {
    if (bytes.length < 12 ||
        ascii.decode(bytes.sublist(0, 6), allowInvalid: true) != 'WPILOG') {
      throw const FormatException('This is not a WPILib log file');
    }
    final data = ByteData.sublistView(bytes);
    int pos = 12 + data.getUint32(8, Endian.little);
    final entries = <int, _Entry>{};
    int? first;

    int readInt(int at, int size) {
      int value = 0;
      for (int i = size - 1; i >= 0; i--) {
        value = value << 8 | bytes[at + i];
      }
      return value;
    }

    while (pos < bytes.length) {
      final head = bytes[pos];
      final idSize = (head & 3) + 1;
      final lenSize = (head >> 2 & 3) + 1;
      final timeSize = (head >> 4 & 7) + 1;
      final dataStart = pos + 1 + idSize + lenSize + timeSize;
      // The last record is often cut off when the robot loses power
      if (dataStart > bytes.length) break;
      final id = readInt(pos + 1, idSize);
      final length = readInt(pos + 1 + idSize, lenSize);
      final stamp = readInt(pos + 1 + idSize + lenSize, timeSize);
      pos = dataStart + length;
      if (pos > bytes.length) break;

      if (id == 0) {
        // Control record; 0 starts a new entry
        if (length < 9 || bytes[dataStart] != 0) continue;
        String text(int at, int size) =>
            utf8.decode(bytes.sublist(at, at + size), allowMalformed: true);
        final nameSize = readInt(dataStart + 5, 4);
        if (dataStart + 13 + nameSize > pos) continue;
        final typeAt = dataStart + 9 + nameSize;
        final typeSize = readInt(typeAt, 4);
        if (typeAt + 4 + typeSize > pos) continue;
        entries[readInt(dataStart + 1, 4)] =
            _Entry(text(dataStart + 9, nameSize), text(typeAt + 4, typeSize));
        continue;
      }

      final entry = entries[id];
      if (entry == null) continue;
      first ??= stamp;
      final time = (stamp - first) / 1e6;
      duration = max(duration, time);
      _addValue(entry, time, data, dataStart, length);
    }
  }

  factory WpiLog.read(String path) {
    final file = File(path);
    if (file.lengthSync() > maxBytes) {
      throw StateError('This log is too big to read');
    }
    return WpiLog.parse(file.readAsBytesSync());
  }

  void _addValue(_Entry entry, double time, ByteData data, int at, int length) {
    void add(String name, double value) {
      if (!value.isFinite) return;
      final signal = signals.putIfAbsent(name, () => LogSignal(name));
      signal.times.add(time);
      signal.values.add(value);
    }

    void addArray(int size, double Function(int at) read) {
      final count = length ~/ size;
      if (count > 256) return;
      if (entry.channels?.length != count) {
        entry.channels = channelNames(entry.name, count);
      }
      for (int i = 0; i < count; i++) {
        add(entry.channels![i], read(at + i * size));
      }
    }

    double float(int i) => data.getFloat32(i, Endian.little);
    double double_(int i) => data.getFloat64(i, Endian.little);
    double int_(int i) => data.getInt64(i, Endian.little).toDouble();
    double bool_(int i) => data.getUint8(i) == 0 ? 0 : 1;

    switch (entry.type) {
      case 'double' when length == 8:
        add(entry.name, double_(at));
      case 'float' when length == 4:
        add(entry.name, float(at));
      case 'int64' when length == 8:
        add(entry.name, int_(at));
      case 'boolean' when length == 1:
        add(entry.name, bool_(at));
      case 'double[]':
        addArray(8, double_);
      case 'float[]':
        addArray(4, float);
      case 'struct:Pose2d' when length == 24:
        add('${entry.name}/x', double_(at));
        add('${entry.name}/y', double_(at + 8));
        add('${entry.name}/degrees', double_(at + 16) * 180 / pi);
      case 'string':
        texts.add(LogText(
            time,
            entry.name,
            utf8.decode(Uint8List.sublistView(data, at, at + length),
                allowMalformed: true)));
    }
  }

  /// Some robot code logs many values as one array and describes them in the name:
  /// "Drive: Position, Velocity | Gyro: yaw". Split that into "Drive/Position" and so on.
  static List<String> channelNames(String name, int count) {
    final names = <String>[];
    for (final part in name.split(' | ')) {
      final colon = part.indexOf(': ');
      if (colon < 0) {
        names.add(part.trim());
      } else {
        for (final field in part.substring(colon + 2).split(',')) {
          names.add('${part.substring(0, colon).trim()}/${field.trim()}');
        }
      }
    }
    if (names.length != count || count == 1) {
      if (count == 1 && names.length == 1) return names;
      // Bundled names can be hundreds of characters long
      final short = name.length <= 80
          ? name
          : '${name.substring(0, 60)}... (${names.length} names)';
      return [for (int i = 0; i < count; i++) '$short[$i]'];
    }

    // Two devices can have the same name
    final seen = <String, int>{};
    return [
      for (final n in names)
        (seen[n] = (seen[n] ?? 0) + 1) == 1 ? n : '$n #${seen[n]}'
    ];
  }

  /// When the robot was enabled, and in which mode
  List<LogPeriod> enabledPeriods() {
    final enabled = signals['DS:enabled'];
    if (enabled == null) return [];
    double at(String name, double time) {
      final s = signals[name];
      double value = 0;
      if (s == null) return 0;
      for (int i = 0; i < s.times.length && s.times[i] <= time + 0.05; i++) {
        value = s.values[i];
      }
      return value;
    }

    final periods = <LogPeriod>[];
    double? start;
    void close(double end) {
      if (start == null) return;
      periods.add(LogPeriod(
          at('DS:autonomous', start!) == 1
              ? 'autonomous'
              : at('DS:test', start!) == 1
                  ? 'test'
                  : 'teleop',
          start!,
          end));
      start = null;
    }

    for (int i = 0; i < enabled.times.length; i++) {
      if (enabled.values[i] == 1) {
        start ??= enabled.times[i];
      } else {
        close(enabled.times[i]);
      }
    }
    close(duration);
    return periods;
  }
}

String _n(double v) => v == v.roundToDouble() && v.abs() < 1e6
    ? '${v.toInt()}'
    : v.toStringAsFixed(3);

final _problemWords = RegExp(
    r'error|exception|warn|fail|brownout|overrun|timeout|disconnect|stale|not found|crash',
    caseSensitive: false);

/// What happened in the log, short enough to send to the model
String describeLog(WpiLog log) {
  final out = StringBuffer(
      'Length: ${log.duration.toStringAsFixed(1)} s. Times below are seconds from the start.\n');

  final periods = log.enabledPeriods();
  out.writeln(periods.isEmpty
      ? 'The robot was never enabled.'
      : 'Enabled:\n${periods.map((p) => '  ${p.mode} ${p.start.toStringAsFixed(1)} to ${p.end.toStringAsFixed(1)}').join('\n')}');

  final problems = <String, List<double>>{};
  for (final t in log.texts) {
    if (t.signal.startsWith('NT:/') || !_problemWords.hasMatch(t.text)) {
      continue;
    }
    final text = t.text.trim();
    (problems[text.length > 300 ? text.substring(0, 300) : text] ??= [])
        .add(t.time);
  }
  out.writeln('Messages that look like problems: ${problems.length}');
  for (final e in problems.entries.take(40)) {
    out.writeln(
        '  [${e.value.first.toStringAsFixed(1)} s, ${e.value.length}x] ${e.key}');
  }

  out.writeln('Signals (min / average / max, number of samples):');
  final names = log.signals.keys
      .where((n) => !n.startsWith('DS:joystick') && n != 'systemTime')
      .toList()
    ..sort();
  for (final name in names.take(400)) {
    final v = log.signals[name]!.values;
    final low = v.reduce(min), high = v.reduce(max);
    out.writeln(low == high
        ? '  $name: always ${_n(low)} (${v.length})'
        : '  $name: ${_n(low)} / ${_n(v.reduce((a, b) => a + b) / v.length)} / ${_n(high)} (${v.length})');
  }
  if (names.length > 400) out.writeln('  and ${names.length - 400} more');
  return out.toString();
}

/// The values of a few signals over time. Long ones are split in [points] equal parts, and
/// each part shows its lowest and highest value so short spikes are not lost.
String describeSignals(
    WpiLog log, List<String> wanted, double? start, double? end,
    {int points = 60}) {
  final out = StringBuffer();
  for (final name in wanted) {
    final signal = log.signals[name];
    if (signal == null) {
      final close = log.signals.keys
          .where((n) => n.toLowerCase().contains(name.toLowerCase()))
          .take(8);
      out.writeln(
          'No signal "$name".${close.isEmpty ? '' : ' Similar: ${close.join(', ')}'}');
      continue;
    }

    final picked = [
      for (int i = 0; i < signal.times.length; i++)
        if (signal.times[i] >= (start ?? 0) &&
            signal.times[i] <= (end ?? double.infinity))
          i
    ];
    out.writeln('$name (${picked.length} samples):');
    if (picked.length <= points) {
      for (final i in picked) {
        out.writeln(
            '  ${signal.times[i].toStringAsFixed(2)} s: ${_n(signal.values[i])}');
      }
      continue;
    }
    final from = signal.times[picked.first], to = signal.times[picked.last];
    final step = max((to - from) / points, 1e-6);
    final parts = <int, List<double>>{};
    for (final i in picked) {
      (parts[min<int>((signal.times[i] - from) ~/ step, points - 1)] ??= [])
          .add(signal.values[i]);
    }
    for (final e in parts.entries) {
      final low = e.value.reduce(min), high = e.value.reduce(max);
      out.writeln(
          '  ${(from + e.key * step).toStringAsFixed(2)} s: ${low == high ? _n(low) : '${_n(low)} to ${_n(high)}'}');
    }
  }
  return out.toString();
}

String describeTexts(WpiLog log, String? contains, double? start, double? end) {
  final search = contains?.toLowerCase();
  final found = log.texts
      .where((t) =>
          t.time >= (start ?? 0) &&
          t.time <= (end ?? double.infinity) &&
          (search == null ||
              t.text.toLowerCase().contains(search) ||
              t.signal.toLowerCase().contains(search)))
      .toList();
  if (found.isEmpty) return 'No messages.';
  return [
    for (final t in found.take(300))
      '[${t.time.toStringAsFixed(2)} s] ${t.signal}: ${t.text.length > 600 ? t.text.substring(0, 600) : t.text}',
    if (found.length > 300)
      '${found.length - 300} more, narrow the time or text',
  ].join('\n');
}
