import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:pathplanner/services/ai/ai_session.dart';
import 'package:pathplanner/services/ai/ai_tools.dart';
import 'package:pathplanner/services/voice_input.dart';

/// Keeps the assistant of one project alive while the user looks at other pages,
/// so an answer or a simulation is not lost by switching the page.
class AssistantHost extends ChangeNotifier {
  static AssistantHost? _current;
  static AppLifecycleListener? _exitListener;

  final Object _owner;
  late final AiSession session;
  late final AiTools tools;
  final List<({String label, void Function() undo})> _undo = [];
  bool visible = false;

  AssistantHost._(this._owner);

  /// The assistant for [owner], which replaces the one of an earlier project
  static AssistantHost of(Object owner, void Function(AssistantHost) setUp) {
    final current = _current;
    if (current != null && current._owner == owner) return current;
    current?._close();
    final host = AssistantHost._(owner);
    setUp(host);
    // Don't leave the simulator or the microphone running when the app closes
    _exitListener ??= AppLifecycleListener(onExitRequested: () async {
      VoiceInput.instance.cancel();
      await _current?.tools.sim.stop();
      return AppExitResponse.exit;
    });
    return _current = host;
  }

  void _close() {
    session.dispose();
    tools.sim.stop();
    dispose();
  }

  String? get undoLabel => _undo.isEmpty ? null : _undo.last.label;

  void addUndo(String label, void Function() undo) {
    _undo.add((label: label, undo: undo));
    notifyListeners();
  }

  /// Undoes the last change of the assistant. Returns a message if that did not work.
  String? undoLast() {
    if (_undo.isEmpty) return null;
    final last = _undo.removeLast();
    notifyListeners();
    try {
      last.undo();
      return null;
    } on StateError catch (ex) {
      return ex.message;
    } on ArgumentError catch (ex) {
      return '${ex.message}';
    }
  }
}
