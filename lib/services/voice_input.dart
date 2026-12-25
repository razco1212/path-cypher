import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pathplanner/services/log.dart';
import 'package:pathplanner/services/microphone.dart';

enum VoiceState { idle, downloading, listening, writing }

typedef _Download = ({String url, int size, String sha256});

/// Speech to text on this computer, with Whisper. It is free, and nothing that is said
/// leaves the computer. The speech models are downloaded once.
///
/// While the user talks, a small and quick model writes down everything so far, again
/// and again. At the end a bigger one listens to it all once more and corrects it.
class VoiceInput extends ChangeNotifier {
  static final VoiceInput instance = VoiceInput._();

  static const Duration longestRecording = Duration(minutes: 2);

  static const _models =
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1';
  static const _server = 'whisper-server.exe';

  /// File that shows that it is there -> what to download for it
  static const Map<String, _Download> _parts = {
    _server: (
      url:
          'https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-x64.zip',
      size: 9168428,
      sha256:
          'ecca07b277d943e9b9f4712856a144b857271a6b333104e511e1988e80db582b',
    ),
    'model.bin': (
      url: '$_models/ggml-small.en-q5_1.bin',
      size: 190098681,
      sha256:
          'bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30',
    ),
    'live.bin': (
      url: '$_models/ggml-base.en-q5_1.bin',
      size: 59721011,
      sha256:
          '4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f',
    ),
  };

  VoiceInput._();

  VoiceState state = VoiceState.idle;

  /// Of the download, 0 to 1
  double progress = 0;

  /// What was understood until now, while listening
  String liveText = '';

  /// Whether the microphone gives any sound at all
  bool hearsSomething = true;

  @visibleForTesting
  Microphone Function() openMicrophone = Microphone.start;
  Microphone? _microphone;
  Timer? _limit;

  /// Changes with every recording, so work for an older one can tell that it is over
  int _recording = 0;
  Process? _liveProcess;

  static bool get available => Platform.isWindows;

  static Future<Directory> _folder() async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'speech'));

  static Future<List<String>> _missing() async {
    final dir = (await _folder()).path;
    return [
      for (final name in _parts.keys)
        if (!File(p.join(dir, name)).existsSync()) name
    ];
  }

  /// How much still has to be downloaded, in MB. 0 when it is ready.
  static Future<int> downloadSize() async =>
      ((await _missing()).fold(0, (sum, name) => sum + _parts[name]!.size) /
              1e6)
          .ceil();

  void _set(VoiceState value) {
    state = value;
    notifyListeners();
  }

  /// Downloads what is missing. Throws a [StateError] with a message for the user.
  Future<void> install() async {
    if (state != VoiceState.idle) return;
    progress = 0;
    _set(VoiceState.downloading);
    try {
      final dir = (await _folder())..createSync(recursive: true);
      final missing = await _missing();
      final total = missing.fold(0, (sum, name) => sum + _parts[name]!.size);
      int before = 0;
      for (final name in missing) {
        final part = File(p.join(dir.path, '$name.part'));
        await _download(_parts[name]!, part, before, total);
        before += _parts[name]!.size;
        if (name == _server) {
          _unpackProgram(part, dir.path);
          part.deleteSync();
        } else {
          part.renameSync(p.join(dir.path, name));
        }
      }
    } catch (ex, stack) {
      Log.error('Speech download failed', ex, stack);
      throw StateError(
          'The speech download did not work. Check your internet and try again.');
    } finally {
      _set(VoiceState.idle);
    }
  }

  static void _unpackProgram(File zip, String dir) {
    final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
    // The server is last, because it marks a complete installation
    for (final isServer in [false, true]) {
      for (final file in archive) {
        final name = p.basename(file.name);
        final wanted = isServer
            ? name == _server
            : name.startsWith('ggml') ||
                name == 'whisper.dll' ||
                name == 'whisper-cli.exe';
        if (wanted) File(p.join(dir, name)).writeAsBytesSync(file.content);
      }
    }
  }

  Future<void> _download(
      _Download source, File target, int before, int total) async {
    final client = http.Client();
    final out = target.openWrite();
    try {
      final response =
          await client.send(http.Request('GET', Uri.parse(source.url)));
      if (response.statusCode != 200) {
        throw HttpException('Status ${response.statusCode}');
      }
      int received = 0;
      final hash = await sha256
          .bind(
              response.stream.timeout(const Duration(minutes: 1)).map((bytes) {
            out.add(bytes);
            received += bytes.length;
            final now = (before + received) / total;
            if (now - progress > 0.01) {
              progress = now;
              notifyListeners();
            }
            return bytes;
          }))
          .first;
      if ('$hash' != source.sha256) {
        throw const FormatException(
            'The downloaded file is not the expected one');
      }
    } finally {
      client.close();
      await out.close();
    }
  }

  /// Starts to listen. [names] are words it should know, [onLimit] is called when it
  /// was going on for too long.
  void start({Iterable<String> names = const [], VoidCallback? onLimit}) {
    if (state != VoiceState.idle) return;
    _microphone = openMicrophone();
    _recording++;
    liveText = '';
    hearsSomething = true;
    _limit = Timer(longestRecording, () => onLimit?.call());
    _set(VoiceState.listening);
    _writeLive(_recording, _microphone!, hint(names));
  }

  void _endRecording() {
    _recording++;
    _limit?.cancel();
    _microphone = null;
    _liveProcess?.kill();
    _liveProcess = null;
  }

  /// Stops listening without writing anything
  void cancel() {
    if (state != VoiceState.listening) return;
    _microphone?.stop();
    _endRecording();
    liveText = '';
    _set(VoiceState.idle);
  }

  /// Stops listening and returns the corrected text of everything that was said
  Future<String> finish({Iterable<String> names = const []}) async {
    if (state != VoiceState.listening) return '';
    final sound = _microphone!.stop();
    _endRecording();
    final wav =
        File(p.join(Directory.systemTemp.path, 'cypher_voice_$pid.wav'));
    try {
      _set(VoiceState.writing);
      if (isSilent(sound)) {
        throw StateError('I didn\'t hear anything. Check your microphone.');
      }
      wav.writeAsBytesSync(toWav(sound));
      return await transcribe(wav, names: names);
    } on StateError {
      // The quick text is better than nothing
      if (liveText.isEmpty) rethrow;
      return liveText;
    } finally {
      if (wav.existsSync()) wav.deleteSync();
      liveText = '';
      _set(VoiceState.idle);
    }
  }

  // The C++ runtime of Microsoft is next to the app on computers without it
  static Map<String, String> get _environment => {
        'PATH':
            '${p.dirname(Platform.resolvedExecutable)};${Platform.environment['PATH'] ?? ''}'
      };

  static String get _threads =>
      '${(Platform.numberOfProcessors ~/ 2).clamp(1, 8)}';

  /// Keeps [liveText] up to date until the recording ends
  Future<void> _writeLive(int recording, Microphone mic, String hint) async {
    bool over() => recording != _recording;
    final client = http.Client();
    try {
      final dir = (await _folder()).path;
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      if (over()) return;
      final process = await Process.start(
        p.join(dir, _server),
        [
          '-m', p.join(dir, 'live.bin'), //
          '--host', '127.0.0.1', '--port', '$port',
          '-t', _threads, '-nt',
        ],
        environment: _environment,
      );
      if (over()) {
        process.kill();
        return;
      }
      _liveProcess = process;
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());

      const second = Microphone.bytesPerSecond;
      String done = '';
      int from = 0, seen = 0, failures = 0;
      while (!over()) {
        await Future.delayed(const Duration(milliseconds: 100));
        if (over()) return;
        if (mic.length - seen < second ~/ 4 || mic.length - from < second) {
          continue;
        }
        final sound = mic.sound;
        seen = sound.length;

        final hears = !isSilent(sound);
        if (hears != hearsSomething && (hears || seen > 3 * second)) {
          hearsSomething = hears;
          notifyListeners();
        }

        // Whisper listens to 30 seconds at once. Before that is full, keep the text of
        // the first part and go on after a quiet moment.
        final cut = seen - from > 20 * second
            ? quietestMoment(sound, seen - 8 * second, seen - second)
            : null;
        final piece = Uint8List.sublistView(sound, from, cut ?? seen);
        String text = '';
        if (!isSilent(piece)) {
          try {
            text = await _askServer(client, port, piece, hint);
            failures = 0;
          } on Exception {
            // It needs a moment to load the model
            if (++failures > 100) rethrow;
            seen = 0;
            continue;
          }
        }
        if (over()) return;
        final all = '$done $text'.trim();
        if (cut != null) {
          done = all;
          from = cut;
        }
        if (all != liveText) {
          liveText = all;
          notifyListeners();
        }
      }
    } catch (ex, stack) {
      // The text still comes at the end
      if (!over()) Log.warning('Live speech stopped', ex, stack);
    } finally {
      client.close();
    }
  }

  static Future<String> _askServer(
      http.Client client, int port, Uint8List sound, String hint) async {
    final request = http.MultipartRequest(
        'POST', Uri.parse('http://127.0.0.1:$port/inference'))
      ..fields.addAll({
        'response_format': 'text',
        'temperature': '0',
        // Don't try again and again when it is unsure, more sound is coming
        'temperature_inc': '0',
        'prompt': hint,
      })
      ..files.add(http.MultipartFile.fromBytes('file', toWav(sound),
          filename: 'voice.wav'));
    final response =
        await client.send(request).timeout(const Duration(seconds: 20));
    final body = await response.stream.toBytes();
    if (response.statusCode != 200) {
      throw HttpException('Status ${response.statusCode}');
    }
    return clean(utf8.decode(body, allowMalformed: true));
  }

  @visibleForTesting
  static Future<String> transcribe(File wav,
      {Iterable<String> names = const []}) async {
    final dir = (await _folder()).path;
    final process = await Process.start(
      p.join(dir, 'whisper-cli.exe'),
      [
        '-m', p.join(dir, 'model.bin'), //
        '-f', wav.path,
        '-t', _threads,
        '-nt', '-np',
        '--prompt', hint(names),
      ],
      environment: _environment,
    );
    final output = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final errors = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final code = await process.exitCode.timeout(const Duration(minutes: 2),
        onTimeout: () {
      process.kill();
      return -1;
    });
    if (code != 0) {
      Log.error('Whisper failed ($code): ${await errors}');
      throw StateError('The speech could not be written down.');
    }
    final text = clean(await output);
    if (text.isEmpty) throw StateError('I didn\'t hear any words.');
    return text;
  }

  /// Whisper writes names the way they are spelled in this text
  @visibleForTesting
  static String hint(Iterable<String> names) {
    final text = StringBuffer('Cypher Planner, FRC robot autonomous. ');
    for (final name in names.toSet()) {
      if (text.length + name.length > 600) break;
      text.write('$name, ');
    }
    return text.toString();
  }

  /// Without notes like [BLANK_AUDIO] or (music)
  @visibleForTesting
  static String clean(String output) => output
      .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static int _loudest(Uint8List sound, int from, int to) {
    final samples = ByteData.sublistView(sound);
    int loudest = 0;
    for (int i = from; i + 1 < to; i += 2) {
      loudest = max(loudest, samples.getInt16(i, Endian.little).abs());
    }
    return loudest;
  }

  /// Whisper makes up words when it hears nothing, so don't give it silence
  @visibleForTesting
  static bool isSilent(Uint8List sound) =>
      sound.length < Microphone.bytesPerSecond ~/ 4 ||
      _loudest(sound, 0, sound.length) < 250;

  /// The middle of the quietest 0.3 seconds, which is most likely between two words
  @visibleForTesting
  static int quietestMoment(Uint8List sound, int from, int to) {
    const window = Microphone.bytesPerSecond * 3 ~/ 10;
    const step = Microphone.bytesPerSecond ~/ 10;
    int best = from, least = 1 << 20;
    for (int i = from; i + window <= to; i += step) {
      final loud = _loudest(sound, i, i + window);
      if (loud < least) {
        least = loud;
        best = i + window ~/ 2;
      }
    }
    return best & ~1; // Between two samples
  }

  @visibleForTesting
  static Uint8List toWav(Uint8List sound) {
    final wav = Uint8List(44 + sound.length)
      ..setAll(0, ascii.encode('RIFF'))
      ..setAll(8, ascii.encode('WAVEfmt '))
      ..setAll(36, ascii.encode('data'))
      ..setAll(44, sound);
    ByteData.sublistView(wav)
      ..setUint32(4, 36 + sound.length, Endian.little)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, 16000, Endian.little)
      ..setUint32(28, Microphone.bytesPerSecond, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(40, sound.length, Endian.little);
    return wav;
  }
}
