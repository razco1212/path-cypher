import 'dart:convert';

import 'package:pathplanner/util/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Adds up what the assistant costs per month, on this computer
class AiSpending {
  static String _key(DateTime month) =>
      '${month.year}-${month.month.toString().padLeft(2, '0')}';

  static Map<String, double> _read(SharedPreferences prefs) {
    try {
      final Map<String, dynamic> saved =
          jsonDecode(prefs.getString(PrefsKeys.aiSpending) ?? '{}');
      return saved.map((k, v) => MapEntry(k, (v as num).toDouble()));
    } catch (_) {
      return {};
    }
  }

  static void add(SharedPreferences prefs, double dollars, {DateTime? now}) {
    if (dollars <= 0) return;
    final months = _read(prefs);
    final key = _key(now ?? DateTime.now());
    months[key] = (months[key] ?? 0) + dollars;
    // A year is enough
    final old = months.keys.toList()..sort();
    old.take(old.length > 12 ? old.length - 12 : 0).forEach(months.remove);
    prefs.setString(PrefsKeys.aiSpending, jsonEncode(months));
  }

  static double inMonth(SharedPreferences prefs, DateTime month) =>
      _read(prefs)[_key(month)] ?? 0;

  static String format(double dollars) => dollars > 0 && dollars < 0.01
      ? '< \$0.01'
      : '\$${dollars.toStringAsFixed(2)}';
}
