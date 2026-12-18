import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:function_tree/function_tree.dart';

class NumberTextField extends StatelessWidget {
  /// Show lengths and speeds in feet instead of meters. Values are always stored in
  /// meters, this only changes what is shown and how plain numbers are read.
  static bool imperial = false;
  static const double _feet = 0.3048;

  final num initialValue;
  final String label;
  final double height;
  final bool enabled;
  final ValueChanged<num?>? onSubmitted;
  final num arrowKeyIncrement;
  final num? minValue;
  final num? maxValue;
  final int precision;
  final String? tooltip;

  late final TextEditingController _controller;

  NumberTextField({
    super.key,
    required this.initialValue,
    required this.label,
    this.height = 42,
    this.onSubmitted,
    this.enabled = true,
    this.arrowKeyIncrement = 0.01,
    this.minValue,
    this.maxValue,
    this.precision = 3,
    this.tooltip,
    TextEditingController? controller,
  }) {
    _controller = controller ?? TextEditingController();
    _controller.text = (initialValue / _scale).toStringAsFixed(precision);
  }

  @override
  Widget build(BuildContext context) {
    final field = _buildField(context);
    final unitHint = _isLength
        ? 'You can also type units, like 2in, 5ft or 30cm.'
        : _isMass
            ? 'You can also type units, like 150lb.'
            : null;
    final message =
        [if (tooltip != null) tooltip, unitHint].nonNulls.join('\n');
    if (message.isEmpty) return field;
    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 400),
      constraints: const BoxConstraints(maxWidth: 340),
      child: field,
    );
  }

  Widget _buildField(BuildContext context) {
    return SizedBox(
      height: height,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp): () {
            _submitIncrement(_controller.text);
          },
          const SingleActivator(LogicalKeyboardKey.arrowDown): () {
            _submitDecrement(_controller.text);
          },
        },
        child: Focus(
          skipTraversal: true,
          onFocusChange: (hasFocus) {
            if (!hasFocus) {
              _onSubmitted(_controller.text);
            }
          },
          child: TextField(
            enabled: enabled,
            controller: _controller,
            inputFormatters: [
              FilteringTextInputFormatter.allow(_isLength || _isMass
                  ? RegExp(
                      r'(^(-?)\d*\.?\d*\s*[a-zA-Z]{0,3})([+/\*\-](-?)\d*\.?\d*\s*[a-zA-Z]{0,3})*')
                  : RegExp(r'(^(-?)\d*\.?\d*)([+/\*\-](-?)\d*\.?\d*)*')),
            ],
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              contentPadding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              labelText: _displayLabel,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
      ),
    );
  }

  bool get _isLength => label.contains('(M)');

  /// How many meters one displayed unit is (1 when showing meters)
  double get _scale =>
      imperial && (_isLength || label.contains('(M/S')) ? _feet : 1.0;

  String get _displayLabel => _scale == 1.0
      ? label
      : label
          .replaceAll('(M/S²)', '(FT/S²)')
          .replaceAll('(M/S)', '(FT/S)')
          .replaceAll('(M)', '(FT)');
  bool get _isMass => label.contains('(KG)');

  static const Map<String, double> _lengthUnits = {
    'mm': 0.001,
    'cm': 0.01,
    'in': 0.0254,
    'ft': 0.3048,
    'yd': 0.9144,
  };
  static const Map<String, double> _massUnits = {
    'oz': 0.028349523125,
    'lbs': 0.45359237,
    'lb': 0.45359237,
  };

  /// Turns text like `2in+1ft` into plain metric numbers, then evaluates it.
  /// Falls back to the field's previous value if the text can't be understood.
  num _parse(String val) {
    try {
      String text = val.trim().toLowerCase();
      final units = <String, double>{
        if (_isLength)
          for (final e in _lengthUnits.entries) e.key: e.value / _scale,
        if (_isMass) ..._massUnits,
      };
      if (units.isNotEmpty) {
        final names = units.keys.toList()
          ..sort((a, b) => b.length.compareTo(a.length));
        text = text.replaceAllMapped(
          RegExp(r'(\d*\.?\d+)\s*(' + names.join('|') + r')\b'),
          (m) => '(${m.group(1)}*${units[m.group(2)]})',
        );
      }
      // Plain numbers are in the displayed unit, the result is always meters
      return text.interpret() * _scale;
    } catch (_) {
      return initialValue;
    }
  }

  void _onSubmitted(String val) {
    if (val.isEmpty) {
      onSubmitted?.call(null);
    } else {
      num parsed = _parse(val);
      num clamped = min(max(parsed, minValue ?? double.negativeInfinity),
          maxValue ?? double.infinity);
      onSubmitted?.call(clamped);
    }
  }

  void _submitIncrement(String val) {
    if (val.isNotEmpty) {
      num parsed = _parse(val);

      // Doing this dumb thing cuz dart modulo has insane floating point errors
      num n = (parsed / arrowKeyIncrement).round() * arrowKeyIncrement;
      num remainder = parsed - n;

      num clamped;
      if (remainder.abs() > 1E-3) {
        if (remainder < 0) {
          clamped = min(
              max(parsed + remainder.abs(),
                  minValue ?? double.negativeInfinity),
              maxValue ?? double.infinity);
        } else {
          clamped = min(
              max(parsed + (arrowKeyIncrement - remainder.abs()),
                  minValue ?? double.negativeInfinity),
              maxValue ?? double.infinity);
        }
      } else {
        clamped = min(
            max(parsed + arrowKeyIncrement,
                minValue ?? double.negativeInfinity),
            maxValue ?? double.infinity);
      }
      onSubmitted?.call(clamped);
    }
  }

  void _submitDecrement(String val) {
    if (val.isNotEmpty) {
      num parsed = _parse(val);

      // Doing this dumb thing cuz dart modulo has insane floating point errors
      num n = (parsed / arrowKeyIncrement).round() * arrowKeyIncrement;
      num remainder = parsed - n;

      num clamped;
      if (remainder.abs() > 1E-3) {
        if (remainder < 0) {
          clamped = min(
              max(parsed - (arrowKeyIncrement - remainder.abs()),
                  minValue ?? double.negativeInfinity),
              maxValue ?? double.infinity);
        } else {
          clamped = min(
              max(parsed - remainder.abs(),
                  minValue ?? double.negativeInfinity),
              maxValue ?? double.infinity);
        }
      } else {
        clamped = min(
            max(parsed - arrowKeyIncrement,
                minValue ?? double.negativeInfinity),
            maxValue ?? double.infinity);
      }
      onSubmitted?.call(clamped);
    }
  }
}
