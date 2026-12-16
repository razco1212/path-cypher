import 'package:flutter/material.dart';
import 'package:pathplanner/pages/project/workspace_tabs.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/services/pplib_telemetry.dart';
import 'package:pathplanner/widgets/conditional_widget.dart';
import 'package:pathplanner/widgets/custom_appbar.dart';
import 'package:pathplanner/widgets/editor/split_path_editor.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:pathplanner/widgets/keyboard_shortcuts.dart';
import 'package:pathplanner/widgets/renamable_title.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';

class PathEditorPage extends StatefulWidget {
  final SharedPreferences prefs;
  final PathPlannerPath path;
  final FieldImage fieldImage;
  final ValueChanged<String> onRenamed;
  final ChangeStack undoStack;
  final bool shortcuts;
  final PPLibTelemetry? telemetry;
  final bool hotReload;
  final bool simulatePath;
  final VoidCallback? onPathChanged;

  /// Names of the autos that use this path, so the user knows what an edit will affect
  final List<String> usedByAutos;

  /// Shown inside a tab: no app bar of its own
  final bool embedded;

  /// Only the visible tab reacts to keyboard shortcuts such as undo
  final bool isActive;

  const PathEditorPage({
    super.key,
    required this.prefs,
    required this.path,
    required this.fieldImage,
    required this.onRenamed,
    required this.undoStack,
    this.shortcuts = true,
    this.telemetry,
    this.hotReload = false,
    this.simulatePath = false,
    this.onPathChanged,
    this.usedByAutos = const [],
    this.embedded = false,
    this.isActive = true,
  });

  @override
  State<PathEditorPage> createState() => _PathEditorPageState();
}

class _PathEditorPageState extends State<PathEditorPage> {
  @override
  Widget build(BuildContext context) {
    ColorScheme colorScheme = Theme.of(context).colorScheme;

    final editorWidget = SplitPathEditor(
      prefs: widget.prefs,
      path: widget.path,
      fieldImage: widget.fieldImage,
      undoStack: widget.undoStack,
      telemetry: widget.telemetry,
      hotReload: widget.hotReload,
      simulate: widget.simulatePath,
      onPathChanged: widget.onPathChanged,
    );

    final title = RenamableTitle(
      title: widget.path.name,
      textStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w500,
        color: colorScheme.onSurface,
      ),
      onRename: (value) {
        widget.onRenamed.call(value);
        setState(() {});
      },
    );

    return Scaffold(
      appBar: widget.embedded
          ? null
          : CustomAppBar(
              titleWidget: title,
              leading: BackButton(
                onPressed: () {
                  widget.undoStack.clearHistory();
                  Navigator.of(context).pop();
                },
              ),
            ),
      body: Column(
        children: [
          if (widget.embedded)
            EditorHeader(icon: Icons.route_rounded, title: title),
          if (widget.usedByAutos.isNotEmpty) _buildUsedByBanner(colorScheme),
          Expanded(
            child: ConditionalWidget(
              condition: widget.shortcuts,
              trueChild: KeyBoardShortcuts(
                keysToPress: shortCut(BasicShortCuts.undo),
                onKeysPressed: widget.isActive ? widget.undoStack.undo : null,
                child: KeyBoardShortcuts(
                  keysToPress: shortCut(BasicShortCuts.redo),
                  onKeysPressed: widget.isActive ? widget.undoStack.redo : null,
                  child: editorWidget,
                ),
              ),
              falseChild: editorWidget,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUsedByBanner(ColorScheme colorScheme) {
    final shared = widget.usedByAutos.length > 1;
    final names = widget.usedByAutos.join(', ');
    final background =
        shared ? colorScheme.errorContainer : colorScheme.secondaryContainer;
    final foreground = shared
        ? colorScheme.onErrorContainer
        : colorScheme.onSecondaryContainer;

    return Container(
      width: double.infinity,
      color: background,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(shared ? Icons.warning_amber_rounded : Icons.info_outline,
              color: foreground, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              shared
                  ? 'This path is shared by ${widget.usedByAutos.length} autos: $names. '
                      'Any change here changes all of them.'
                  : 'This path is used by the auto: $names. '
                      'Changes here also change that auto.',
              style: TextStyle(color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}
