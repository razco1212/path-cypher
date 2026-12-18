import 'package:flutter/material.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:pathplanner/widgets/mini_path_preview.dart';
import 'package:pathplanner/widgets/renamable_title.dart';

class ProjectItemCard extends StatefulWidget {
  final String name;
  final FieldImage fieldImage;
  final List<List<Translation2d>> paths;
  final VoidCallback onOpened;
  final VoidCallback? onDuplicated;
  final VoidCallback? onMirrored;
  final VoidCallback? onDeleted;
  final ValueChanged<String>? onRenamed;
  final bool compact;
  final String? warningMessage;
  final bool showOptions;
  final bool choreoItem;

  /// Locked items can not be opened, renamed or deleted until unlocked.
  /// Null [onLockToggled] hides the lock button.
  final bool locked;
  final VoidCallback? onLockToggled;

  const ProjectItemCard({
    super.key,
    required this.name,
    required this.fieldImage,
    required this.paths,
    required this.onOpened,
    this.onDuplicated,
    this.onMirrored,
    this.onDeleted,
    this.onRenamed,
    this.compact = false,
    this.warningMessage,
    this.showOptions = true,
    this.choreoItem = false,
    this.locked = false,
    this.onLockToggled,
  });

  @override
  State<ProjectItemCard> createState() => _ProjectItemCardState();
}

class _ProjectItemCardState extends State<ProjectItemCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    ColorScheme cs = Theme.of(context).colorScheme;

    final actions = AnimatedOpacity(
      opacity: (_hovering || widget.locked) ? 1.0 : 0.25,
      duration: const Duration(milliseconds: 150),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showOptions && widget.onDuplicated != null)
            IconButton(
              tooltip: 'Duplicate',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: widget.onDuplicated,
              icon: const Icon(Icons.copy_rounded),
            ),
          if (widget.showOptions && widget.onMirrored != null)
            IconButton(
              tooltip: 'Mirrored copy',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: widget.onMirrored,
              icon: const Icon(Icons.flip_rounded),
            ),
          if (widget.showOptions && widget.onLockToggled != null)
            IconButton(
              tooltip: widget.locked ? 'Unlock' : 'Lock',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: widget.locked ? cs.primary : null,
              onPressed: widget.onLockToggled,
              icon: Icon(
                  widget.locked ? Icons.lock_rounded : Icons.lock_open_rounded),
            ),
          if (widget.showOptions && !widget.locked)
            IconButton(
              tooltip: 'Delete',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: cs.error,
              onPressed: _showDeleteDialog,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
    );

    final title = RenamableTitle(
      title: widget.name,
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      onRename: widget.locked ? null : widget.onRenamed,
    );

    final footer = Container(
      height: 44,
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: title,
            ),
          ),
          if (widget.warningMessage != null)
            Tooltip(
              message: widget.warningMessage,
              child: Icon(Icons.warning_amber_rounded,
                  size: 22, color: Colors.orange[300]),
            ),
          if (widget.choreoItem)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Image.asset('images/choreo.png',
                  filterQuality: FilterQuality.medium, width: 22),
            ),
          actions,
        ],
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _hovering
                ? cs.primary.withValues(alpha: 0.8)
                : cs.outlineVariant.withValues(alpha: 0.5),
            width: _hovering ? 1.5 : 1,
          ),
        ),
        child: widget.compact
            ? InkWell(onTap: widget.onOpened, child: footer)
            : Column(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: widget.onOpened,
                      child: Container(
                        color: cs.surfaceContainerLowest,
                        padding: const EdgeInsets.all(10),
                        child: Stack(
                          children: [
                            MiniPathsPreview(
                              paths: widget.paths,
                              fieldImage: widget.fieldImage,
                            ),
                            Positioned.fill(
                              child: AnimatedOpacity(
                                opacity: _hovering ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 150),
                                child: Container(
                                  color: cs.surface.withValues(alpha: 0.55),
                                  alignment: Alignment.center,
                                  child: FilledButton.tonalIcon(
                                    onPressed: widget.onOpened,
                                    icon: const Icon(Icons.edit_rounded,
                                        size: 18),
                                    label: const Text('Open'),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Divider(
                      height: 1,
                      color: cs.outlineVariant.withValues(alpha: 0.5)),
                  footer,
                ],
              ),
      ),
    );
  }

  void _showDeleteDialog() {
    showDialog(
      context: context,
      builder: (context) {
        ColorScheme colorScheme = Theme.of(context).colorScheme;
        return AlertDialog(
          backgroundColor: colorScheme.surface,
          surfaceTintColor: colorScheme.surfaceTint,
          title: const Text('Delete File'),
          content: Text(
              'Are you sure you want to delete the file: ${widget.name}? This cannot be undone.\n\nIf this is a path, any autos using it will have their reference to it removed.'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: const Text('CANCEL'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onDeleted?.call();
              },
              child: const Text('DELETE'),
            ),
          ],
        );
      },
    );
  }
}
