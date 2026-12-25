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
    final wav = Uint8List(44 + 32000);
    expect(VoiceInput.isSilent(wav), isTrue);
    ByteData.sublistView(wav).setInt16(20000, -4000, Endian.little);
    expect(VoiceInput.isSilent(wav), isFalse);
    expect(VoiceInput.isSilent(Uint8List(50)), isTrue);
  });
}
