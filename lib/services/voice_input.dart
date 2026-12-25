import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pathplanner/services/log.dart';

enum VoiceState { idle, downloading, listening, writing }

/// Speech to text on this computer, with Whisper. It is free, and nothing that is said
/// leaves the computer. The speech model is downloaded once.
class VoiceInput extends ChangeNotifier {
  static final VoiceInput instance = VoiceInput._();

  static const String downloadSize = '200 MB';
  static const Duration longestRecording = Duration(minutes: 2);

  static const _program = (
    url:
        'https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-x64.zip',
    size: 9168428,
    sha256: 'ecca07b277d943e9b9f4712856a144b857271a6b333104e511e1988e80db582b',
  );
  static const _model = (
    url:
        'https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small.en-q5_1.bin',
    size: 190098681,
    sha256: 'bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30',
  );

  VoiceInput._();

  VoiceState state = VoiceState.idle;

  /// Of the download, 0 to 1
  double progress = 0;
  Timer? _limit;

  static bool get available => Platform.isWindows;

  static Future<Directory> _folder() async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'speech'));

  static Future<bool> isInstalled() async {
    final dir = (await _folder()).path;
    return File(p.join(dir, 'whisper-cli.exe')).existsSync() &&
        File(p.join(dir, 'model.bin')).existsSync();
  }

  void _set(VoiceState value) {
    state = value;
    notifyListeners();
  }

  /// Downloads the speech model. Throws a [StateError] with a message for the user.
  Future<void> install() async {
    if (state != VoiceState.idle) return;
    progress = 0;
    _set(VoiceState.downloading);
    try {
      final dir = await _folder();
      dir.createSync(recursive: true);

      final zip = File(p.join(dir.path, 'program.zip'));
      await _download(_program, zip, 0);
      final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
      for (final file in archive) {
        final name = p.basename(file.name);
        if (name.startsWith('ggml') || name == 'whisper.dll') {
          File(p.join(dir.path, name)).writeAsBytesSync(file.content);
        }
      }

      final model = File(p.join(dir.path, 'model.part'));
      await _download(_model, model, _program.size);
      model.renameSync(p.join(dir.path, 'model.bin'));

      // Last, because it marks a complete installation
      final exe =
          archive.firstWhere((f) => p.basename(f.name) == 'whisper-cli.exe');
      File(p.join(dir.path, 'whisper-cli.exe')).writeAsBytesSync(exe.content);
      zip.deleteSync();
    } catch (ex, stack) {
      Log.error('Speech download failed', ex, stack);
      throw StateError(
          'The speech download did not work. Check your internet and try again.');
    } finally {
      _set(VoiceState.idle);
    }
  }

  Future<void> _download(({String url, int size, String sha256}) source,
      File target, int before) async {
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
            final now = (before + received) / (_program.size + _model.size);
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

  /// Starts to listen. [onLimit] is called when it was going on for too long.
  void start({VoidCallback? onLimit}) {
    if (state != VoiceState.idle) return;
    _mci('close cypher_voice');
    if (_mci('open new type waveaudio alias cypher_voice') != 0) {
      throw StateError('No microphone was found.');
    }
    // 16 kHz, 16 bit, one channel: what Whisper needs
    if (_mci('set cypher_voice time format ms format tag pcm bitspersample 16 channels 1 samplespersec 16000 bytespersec 32000 alignment 2') !=
            0 ||
        _mci('record cypher_voice') != 0) {
      _mci('close cypher_voice');
      throw StateError(
          'The microphone could not be used. Check that it is connected, and allowed in the privacy settings of Windows.');
    }
    _limit = Timer(longestRecording, () => onLimit?.call());
    _set(VoiceState.listening);
  }

  /// Stops listening without writing anything
  void cancel() {
    if (state != VoiceState.listening) return;
    _limit?.cancel();
    _mci('close cypher_voice');
    _set(VoiceState.idle);
  }

  /// Stops listening and returns what was said. [names] are words it should know.
  Future<String> finish({Iterable<String> names = const []}) async {
    if (state != VoiceState.listening) return '';
    _limit?.cancel();
    final wav =
        File(p.join(Directory.systemTemp.path, 'cypher_voice_$pid.wav'));
    try {
      _set(VoiceState.writing);
      _mci('stop cypher_voice');
      final saved = _mci('save cypher_voice "${wav.path}"') == 0;
      _mci('close cypher_voice');
      if (!saved) throw StateError('The recording could not be saved.');
      return await transcribe(wav, names: names);
    } finally {
      if (wav.existsSync()) wav.deleteSync();
      _set(VoiceState.idle);
    }
  }

  @visibleForTesting
  static Future<String> transcribe(File wav,
      {Iterable<String> names = const []}) async {
    if (isSilent(wav.readAsBytesSync())) {
      throw StateError('I didn\'t hear anything. Check your microphone.');
    }

    final dir = (await _folder()).path;
    final process = await Process.start(
      p.join(dir, 'whisper-cli.exe'),
      [
        '-m', p.join(dir, 'model.bin'), //
        '-f', wav.path,
        '-t', '${(Platform.numberOfProcessors ~/ 2).clamp(1, 8)}',
        '-nt', '-np',
        '--prompt', hint(names),
      ],
      // The C++ runtime of Microsoft is next to the app on computers without it
      environment: {
        'PATH':
            '${p.dirname(Platform.resolvedExecutable)};${Platform.environment['PATH'] ?? ''}'
      },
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

  /// Whisper makes up words when it hears nothing, so don't give it silence
  @visibleForTesting
  static bool isSilent(Uint8List wav) {
    if (wav.length < 44 + 8000) return true; // Under a quarter of a second
    final samples = ByteData.sublistView(wav, 44);
    int loudest = 0;
    for (int i = 0; i + 1 < samples.lengthInBytes; i += 2) {
      loudest = max(loudest, samples.getInt16(i, Endian.little).abs());
    }
    return loudest < 250;
  }

  /// Runs a command of the sound recorder that is part of Windows. 0 means it worked.
  static int _mci(String command) {
    final send = DynamicLibrary.open('winmm.dll').lookupFunction<
        Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32, IntPtr),
        int Function(
            Pointer<Utf16>, Pointer<Utf16>, int, int)>('mciSendStringW');
    final text = command.toNativeUtf16();
    try {
      return send(text, nullptr, 0, 0);
    } finally {
      malloc.free(text);
    }
  }
}
