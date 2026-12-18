import 'package:flutter/material.dart';
import 'package:multi_split_view/multi_split_view.dart';
import 'package:pathplanner/path/choreo_path.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/widgets/dialogs/trajectory_render_dialog.dart';
import 'package:pathplanner/widgets/editor/path_painter.dart';
import 'package:pathplanner/widgets/editor/preview_seekbar.dart';
import 'package:pathplanner/widgets/editor/tree_widgets/choreo_path_tree.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';

class SplitChoreoPathEditor extends StatefulWidget {
  final SharedPreferences prefs;
  final ChoreoPath path;
  final FieldImage fieldImage;
  final ChangeStack undoStack;
  final bool simulate;

  const SplitChoreoPathEditor({
    required this.prefs,
    required this.path,
    required this.fieldImage,
    required this.undoStack,
    this.simulate = false,
    super.key,
  });

  @override
  State<SplitChoreoPathEditor> createState() => _SplitChoreoPathEditorState();
}

class _SplitChoreoPathEditorState extends State<SplitChoreoPathEditor>
    with SingleTickerProviderStateMixin {
  final MultiSplitViewController _controller = MultiSplitViewController();
  late bool _treeOnRight;
  bool _paused = false;

  late AnimationController _previewController;

  @override
  void initState() {
    super.initState();

    _previewController = AnimationController(vsync: this);

    _treeOnRight =
        widget.prefs.getBool(PrefsKeys.treeOnRight) ?? Defaults.treeOnRight;

    double treeWeight = widget.prefs.getDouble(PrefsKeys.editorTreeWeight) ??
        Defaults.editorTreeWeight;
    _controller.areas = [
      Area(
        weight: _treeOnRight ? (1.0 - treeWeight) : treeWeight,
        minimalWeight: 0.3,
      ),
      Area(
        weight: _treeOnRight ? treeWeight : (1.0 - treeWeight),
        minimalWeight: 0.3,
      ),
    ];

    _simulatePath();
  }

  @override
  void dispose() {
    _previewController.dispose();
    super.dispose();
  }

  /// The field fills only the space beside the side panel instead of being centered
  /// under it, so it is not cropped / hidden behind the panel on wide windows.
  Widget _fieldArea({required Widget child}) {
    return LayoutBuilder(builder: (context, constraints) {
      final areas = _controller.areas;
      final w0 = areas[0].weight ?? 0.5;
      final w1 = areas[1].weight ?? 0.5;
      final total = (w0 + w1) <= 0 ? 1.0 : (w0 + w1);
      final treeFraction = (_treeOnRight ? w1 : w0) / total;
      final inset = constraints.maxWidth * treeFraction;
      return Padding(
        padding: EdgeInsets.only(
          left: _treeOnRight ? 0 : inset,
          right: _treeOnRight ? inset : 0,
        ),
        child: Center(child: child),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Stack(
      children: [
        _fieldArea(
          child: InteractiveViewer(
            child: Padding(
              padding: const EdgeInsets.all(48),
              child: Stack(
                children: [
                  widget.fieldImage.getWidget(),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: PathPainter(
                        colorScheme: colorScheme,
                        paths: [],
                        choreoPaths: [widget.path],
                        fieldImage: widget.fieldImage,
                        simulatedPath: widget.path.trajectory,
                        animation: _previewController.view,
                        prefs: widget.prefs,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        MultiSplitViewTheme(
          data: MultiSplitViewThemeData(
            dividerPainter: DividerPainters.grooved1(
              color: colorScheme.surfaceContainerHighest,
              highlightedColor: colorScheme.primary,
            ),
          ),
          child: MultiSplitView(
            axis: Axis.horizontal,
            controller: _controller,
            onWeightChange: () {
              setState(() {});
              double? newWeight = _treeOnRight
                  ? _controller.areas[1].weight
                  : _controller.areas[0].weight;
              widget.prefs
                  .setDouble(PrefsKeys.editorTreeWeight, newWeight ?? 0.5);
            },
            children: [
              if (_treeOnRight)
                PreviewSeekbar(
                  previewController: _previewController,
                  onPauseStateChanged: (value) => _paused = value,
                  totalPathTime: widget.path.trajectory.states.last.timeSeconds,
                ),
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  border: Border(
                    left: _treeOnRight
                        ? BorderSide(color: colorScheme.outlineVariant)
                        : BorderSide.none,
                    right: _treeOnRight
                        ? BorderSide.none
                        : BorderSide(color: colorScheme.outlineVariant),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                  child: ChoreoPathTree(
                    path: widget.path,
                    pathRuntime: widget.path.trajectory.states.isNotEmpty
                        ? widget.path.trajectory.states.last.timeSeconds
                        : null,
                    undoStack: widget.undoStack,
                    onSideSwapped: () => setState(() {
                      _treeOnRight = !_treeOnRight;
                      widget.prefs.setBool(PrefsKeys.treeOnRight, _treeOnRight);
                      _controller.areas = _controller.areas.reversed.toList();
                    }),
                    onRenderPath: () {
                      showDialog(
                          context: context,
                          builder: (context) {
                            return TrajectoryRenderDialog(
                              fieldImage: widget.fieldImage,
                              prefs: widget.prefs,
                              trajectory: widget.path.trajectory,
                            );
                          });
                    },
                  ),
                ),
              ),
              if (!_treeOnRight)
                PreviewSeekbar(
                  previewController: _previewController,
                  onPauseStateChanged: (value) => _paused = value,
                  totalPathTime: widget.path.trajectory.states.isNotEmpty
                      ? widget.path.trajectory.states.last.timeSeconds
                      : 1.0,
                ),
            ],
          ),
        ),
      ],
    );
  }

  // marked as async so it can be called from initState
  void _simulatePath() async {
    if (widget.simulate) {
      if (!_paused) {
        _previewController.stop();
        _previewController.reset();
        _previewController.duration = Duration(
            milliseconds:
                (widget.path.trajectory.states.last.timeSeconds * 1000)
                    .toInt());
        _previewController.repeat();
      }
    }
  }
}
