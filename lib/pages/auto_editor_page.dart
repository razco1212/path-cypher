import 'package:flutter/material.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/pages/project/workspace_tabs.dart';
import 'package:pathplanner/path/choreo_path.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/services/pplib_telemetry.dart';
import 'package:pathplanner/widgets/conditional_widget.dart';
import 'package:pathplanner/widgets/custom_appbar.dart';
import 'package:pathplanner/widgets/editor/split_auto_editor.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:pathplanner/widgets/keyboard_shortcuts.dart';
import 'package:pathplanner/widgets/renamable_title.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';

class AutoEditorPage extends StatefulWidget {
  final SharedPreferences prefs;
  final PathPlannerAuto auto;
  final List<PathPlannerPath> allPaths;
  final List<ChoreoPath> allChoreoPaths;
  final List<String> allPathNames;
  final FieldImage fieldImage;
  final ValueChanged<String> onRenamed;
  final ChangeStack undoStack;
  final bool shortcuts;
  final PPLibTelemetry? telemetry;
  final bool hotReload;

  /// Shown inside a tab: no app bar of its own
  final bool embedded;

  /// Only the visible tab reacts to keyboard shortcuts such as undo
  final bool isActive;

  /// Called with a path name when the user asks to edit one of the auto's paths.
  /// When this is null the page closes itself and returns the name instead.
  final ValueChanged<String>? onEditPath;

  const AutoEditorPage({
    super.key,
    required this.prefs,
    required this.auto,
    required this.allPaths,
    required this.allChoreoPaths,
    required this.allPathNames,
    required this.fieldImage,
    required this.onRenamed,
    required this.undoStack,
    this.shortcuts = true,
    this.telemetry,
    this.hotReload = false,
    this.embedded = false,
    this.isActive = true,
    this.onEditPath,
  });

  @override
  State<AutoEditorPage> createState() => _AutoEditorPageState();
}

class _AutoEditorPageState extends State<AutoEditorPage> {
  @override
  Widget build(BuildContext context) {
    ColorScheme colorScheme = Theme.of(context).colorScheme;

    List<String> autoPathNames = widget.auto.getAllPathNames();
    List<PathPlannerPath> autoPaths = widget.auto.choreoAuto
        ? []
        : [
            // Skip paths that no longer exist (for example one deleted while this auto is open)
            for (final name in autoPathNames)
              ...widget.allPaths.where((path) => path.name == name).take(1),
          ];
    List<ChoreoPath> autoChoreoPaths = widget.auto.choreoAuto
        ? [
            for (final name in autoPathNames)
              ...widget.allChoreoPaths
                  .where((path) => path.name == name)
                  .take(1),
          ]
        : [];

    final editorWidget = SplitAutoEditor(
      prefs: widget.prefs,
      auto: widget.auto,
      autoPaths: autoPaths,
      autoChoreoPaths: autoChoreoPaths,
      allPathNames: widget.allPathNames,
      fieldImage: widget.fieldImage,
      undoStack: widget.undoStack,
      onAutoChanged: () {
        setState(() {
          widget.auto.saveFile();
        });

        if (widget.hotReload) {
          widget.telemetry?.hotReloadAuto(widget.auto);
        }
      },
      onEditPathPressed: (pathName) {
        if (pathName == null) return;
        if (widget.onEditPath != null) {
          widget.onEditPath!(pathName);
        } else {
          widget.undoStack.clearHistory();
          Navigator.of(context).pop(pathName);
        }
      },
    );

    final title = RenamableTitle(
      title: widget.auto.name,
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
            EditorHeader(icon: Icons.smart_toy_rounded, title: title),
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
}
