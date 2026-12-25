import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/services/voice_input.dart';

void main() {
  test('leaves out notes that are not words', () {
    expect(VoiceInput.clean('\n [BLANK_AUDIO]\n'), '');
    expect(VoiceInput.clean(' Check LeftOut2.\n (music) Then stop.\n'),
        'Check LeftOut2. Then stop.');
  });

  test('gives the names as a hint, without repeating or growing forever', () {
    expect(VoiceInput.hint(['A1', 'A1', 'B2']), contains('A1, B2, '));
    expect('A1'.allMatches(VoiceInput.hint(['A1', 'A1'])).length, 1);
    expect(VoiceInput.hint([for (int i = 0; i < 999; i++) 'Path$i']).length,
        lessThan(700));
  });

  test('knows silence from sound', () {
    final sound = Uint8List(32000);
    expect(VoiceInput.isSilent(sound), isTrue);
    ByteData.sublistView(sound).setInt16(20000, -4000, Endian.little);
    expect(VoiceInput.isSilent(sound), isFalse);
    expect(VoiceInput.isSilent(Uint8List(50)), isTrue);
  });

  test('cuts long speech at a quiet moment', () {
    // Loud, except for half a second that starts at 2 seconds
    final sound = Uint8List(4 * 32000);
    final samples = ByteData.sublistView(sound);
    for (int i = 0; i < sound.length; i += 2) {
      if (i < 64000 || i >= 80000) samples.setInt16(i, 5000, Endian.little);
    }
    final cut = VoiceInput.quietestMoment(sound, 0, sound.length);
    expect(cut, inInclusiveRange(64000, 80000));
    expect(cut.isEven, isTrue);
  });

  test('writes a sound file with the right header', () {
    final wav = VoiceInput.toWav(Uint8List.fromList([1, 2, 3, 4]));
    final data = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(data.getUint32(24, Endian.little), 16000);
    expect(data.getUint32(40, Endian.little), 4);
    expect(wav.sublist(44), [1, 2, 3, 4]);
  });
}
