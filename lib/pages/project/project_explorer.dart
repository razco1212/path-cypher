import 'package:flutter/material.dart';
import 'package:pathplanner/pages/project/workspace_tabs.dart';

/// One file shown in the explorer
class ExplorerItem {
  final WorkspaceTabKind kind;
  final Object item;
  final String name;
  final String? folder;
  final bool locked;

  const ExplorerItem(this.kind, this.item, this.name, this.folder,
      {this.locked = false});
}

/// A VS Code style side bar listing every path and auto in the project, grouped by folder.
/// Clicking an item opens it in a tab.
class ProjectExplorer extends StatefulWidget {
  final List<ExplorerItem> paths;
  final List<String> pathFolders;
  final List<ExplorerItem> autos;
  final List<String> autoFolders;
  final List<ExplorerItem> choreoPaths;

  /// The item whose tab is in front, if any
  final Object? activeItem;

  /// Items that have a tab open
  final bool Function(Object item) isOpen;

  final void Function(WorkspaceTabKind kind, Object item) onOpen;
  final void Function(String? folder) onNewPath;
  final void Function(String? folder) onNewAuto;
  final VoidCallback onHide;

  const ProjectExplorer({
    super.key,
    required this.paths,
    required this.pathFolders,
    required this.autos,
    required this.autoFolders,
    required this.choreoPaths,
    required this.activeItem,
    required this.isOpen,
    required this.onOpen,
    required this.onNewPath,
    required this.onNewAuto,
    required this.onHide,
  });

  @override
  State<ProjectExplorer> createState() => _ProjectExplorerState();
}

class _ProjectExplorerState extends State<ProjectExplorer> {
  final Set<String> _collapsedSections = {};
  final Set<String> _expandedFolders = {};

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          right: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'EXPLORER',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Tooltip(
                  message: 'Hide explorer (Ctrl+B)',
                  child: InkResponse(
                    onTap: widget.onHide,
                    radius: 16,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.keyboard_double_arrow_left_rounded,
                          size: 18, color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                _buildSection(
                  id: 'paths',
                  title: 'PATHS',
                  icon: Icons.route_rounded,
                  items: widget.paths,
                  folders: widget.pathFolders,
                  onAdd: widget.onNewPath,
                  addLabel: 'New Path',
                ),
                _buildSection(
                  id: 'autos',
                  title: 'AUTOS',
                  icon: Icons.smart_toy_rounded,
                  items: widget.autos,
                  folders: widget.autoFolders,
                  onAdd: widget.onNewAuto,
                  addLabel: 'New Auto',
                ),
                if (widget.choreoPaths.isNotEmpty)
                  _buildSection(
                    id: 'choreo',
                    title: 'CHOREO',
                    icon: Icons.timeline_rounded,
                    items: widget.choreoPaths,
                    folders: const [],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSection({
    required String id,
    required String title,
    required IconData icon,
    required List<ExplorerItem> items,
    required List<String> folders,
    void Function(String? folder)? onAdd,
    String addLabel = '',
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final collapsed = _collapsedSections.contains(id);

    int byName(ExplorerItem a, ExplorerItem b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());

    final sortedFolders = List.of(folders)
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final rootItems = items
        .where((i) => i.folder == null || !folders.contains(i.folder))
        .toList()
      ..sort(byName);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Row(
          depth: 0,
          height: 30,
          leading: Icon(
            collapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
          label: title,
          labelStyle: TextStyle(
            fontSize: 11,
            letterSpacing: 1.0,
            fontWeight: FontWeight.w700,
            color: colorScheme.onSurfaceVariant,
          ),
          count: items.length,
          onTap: () => setState(() {
            collapsed
                ? _collapsedSections.remove(id)
                : _collapsedSections.add(id);
          }),
          trailing: onAdd == null
              ? null
              : Tooltip(
                  message: addLabel,
                  child: InkResponse(
                    onTap: () => onAdd(null),
                    radius: 14,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(Icons.add_rounded,
                          size: 18, color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
        ),
        if (!collapsed) ...[
          for (final folder in sortedFolders)
            _buildFolder(
              id: id,
              folder: folder,
              items: (items.where((i) => i.folder == folder).toList()
                ..sort(byName)),
              onAdd: onAdd,
              addLabel: addLabel,
            ),
          for (final item in rootItems) _buildItemRow(item, depth: 1),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 4, 12, 8),
              child: Text(
                'Nothing here yet',
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: colorScheme.onSurfaceVariant.withAlpha(160),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildFolder({
    required String id,
    required String folder,
    required List<ExplorerItem> items,
    required void Function(String? folder)? onAdd,
    required String addLabel,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final key = '$id/$folder';
    // A folder that holds the file you are looking at stays open
    final holdsActive = items.any((i) => identical(i.item, widget.activeItem));
    final expanded = _expandedFolders.contains(key) || holdsActive;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Row(
          depth: 1,
          leading: Icon(
            expanded ? Icons.folder_open_rounded : Icons.folder_rounded,
            size: 18,
            color: colorScheme.secondary,
          ),
          label: folder,
          count: items.length,
          onTap: () => setState(() {
            expanded ? _expandedFolders.remove(key) : _expandedFolders.add(key);
          }),
          onSecondaryTap: onAdd == null
              ? null
              : (position) async {
                  final choice = await showMenu<bool>(
                    context: context,
                    position: RelativeRect.fromLTRB(
                        position.dx, position.dy, position.dx, position.dy),
                    items: [
                      PopupMenuItem(
                          value: true, child: Text('$addLabel in "$folder"')),
                    ],
                  );
                  if (choice == true) onAdd(folder);
                },
        ),
        if (expanded)
          for (final item in items) _buildItemRow(item, depth: 2),
      ],
    );
  }

  Widget _buildItemRow(ExplorerItem item, {required int depth}) {
    final colorScheme = Theme.of(context).colorScheme;
    final active = identical(item.item, widget.activeItem);
    final open = widget.isOpen(item.item);

    IconData icon;
    switch (item.kind) {
      case WorkspaceTabKind.path:
        icon = Icons.route_rounded;
      case WorkspaceTabKind.auto:
        icon = Icons.smart_toy_rounded;
      case WorkspaceTabKind.choreoPath:
        icon = Icons.timeline_rounded;
    }

    return _Row(
      depth: depth,
      active: active,
      leading: Icon(icon,
          size: 16,
          color: active ? colorScheme.primary : colorScheme.onSurfaceVariant),
      label: item.name,
      labelStyle: TextStyle(
        fontWeight: open ? FontWeight.w600 : FontWeight.w400,
        color: active ? colorScheme.onSurface : colorScheme.onSurfaceVariant,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.locked)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.lock_rounded,
                  size: 12, color: colorScheme.primary),
            ),
          if (open)
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
      onTap: () => widget.onOpen(item.kind, item.item),
    );
  }
}

class _Row extends StatefulWidget {
  final int depth;
  final double height;
  final bool active;
  final Widget leading;
  final String label;
  final TextStyle? labelStyle;
  final int? count;
  final Widget? trailing;
  final VoidCallback onTap;
  final void Function(Offset position)? onSecondaryTap;

  const _Row({
    required this.depth,
    required this.leading,
    required this.label,
    required this.onTap,
    this.height = 28,
    this.active = false,
    this.labelStyle,
    this.count,
    this.trailing,
    this.onSecondaryTap,
  });

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapDown: widget.onSecondaryTap == null
            ? null
            : (details) => widget.onSecondaryTap!(details.globalPosition),
        child: Container(
          height: widget.height,
          padding: EdgeInsets.only(left: 6.0 + widget.depth * 14.0, right: 8),
          decoration: BoxDecoration(
            color: widget.active
                ? colorScheme.primary.withAlpha(40)
                : _hovered
                    ? colorScheme.onSurface.withAlpha(14)
                    : Colors.transparent,
            border: Border(
              left: BorderSide(
                color: widget.active ? colorScheme.primary : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Row(
            children: [
              widget.leading,
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.label,
                  overflow: TextOverflow.ellipsis,
                  style: widget.labelStyle ?? const TextStyle(fontSize: 13),
                ),
              ),
              if (widget.count != null && widget.trailing == null)
                Text(
                  '${widget.count}',
                  style: TextStyle(
                    fontSize: 11,
                    color: colorScheme.onSurfaceVariant.withAlpha(170),
                  ),
                ),
              if (widget.trailing != null) ...[
                if (widget.count != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      '${widget.count}',
                      style: TextStyle(
                        fontSize: 11,
                        color: colorScheme.onSurfaceVariant.withAlpha(170),
                      ),
                    ),
                  ),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
