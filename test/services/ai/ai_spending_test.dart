import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/services/ai/ai_spending.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('adds up each month separately, and keeps a year', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    AiSpending.add(prefs, 0.25, now: DateTime(2026, 12, 1));
    AiSpending.add(prefs, 0.5, now: DateTime(2026, 12, 31));
    AiSpending.add(prefs, 1, now: DateTime(2027, 1, 1));
    expect(AiSpending.inMonth(prefs, DateTime(2026, 12)), 0.75);
    expect(AiSpending.inMonth(prefs, DateTime(2027, 1)), 1);

    for (int m = 2; m <= 12; m++) {
      AiSpending.add(prefs, 1, now: DateTime(2027, m));
    }
    expect(AiSpending.inMonth(prefs, DateTime(2026, 12)), 0);
    expect(AiSpending.inMonth(prefs, DateTime(2027, 1)), 1);
  });

  test('survives damaged data', () async {
    SharedPreferences.setMockInitialValues({PrefsKeys.aiSpending: 'x'});
    final prefs = await SharedPreferences.getInstance();
    AiSpending.add(prefs, 0.004);
    expect(AiSpending.format(AiSpending.inMonth(prefs, DateTime.now())),
        '< \$0.01');
  });
}
