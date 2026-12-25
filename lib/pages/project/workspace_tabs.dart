import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/path/choreo_path.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:undo/undo.dart';

enum WorkspaceTabKind { path, auto, choreoPath }

/// One open editor. Every tab keeps its own undo history, so switching tabs never mixes up
/// what Ctrl+Z undoes.
class WorkspaceTab {
  final WorkspaceTabKind kind;
  Object item;
  final ChangeStack undoStack = ChangeStack();
  final Key key = UniqueKey();

  WorkspaceTab(this.kind, this.item);

  String get name {
    switch (kind) {
      case WorkspaceTabKind.path:
        return (item as PathPlannerPath).name;
      case WorkspaceTabKind.auto:
        return (item as PathPlannerAuto).name;
      case WorkspaceTabKind.choreoPath:
        return (item as ChoreoPath).name;
    }
  }

  IconData get icon {
    switch (kind) {
      case WorkspaceTabKind.path:
        return Icons.route_rounded;
      case WorkspaceTabKind.auto:
        return Icons.smart_toy_rounded;
      case WorkspaceTabKind.choreoPath:
        return Icons.timeline_rounded;
    }
  }

  bool matches(WorkspaceTabKind otherKind, Object otherItem) =>
      kind == otherKind && identical(item, otherItem);
}

/// The strip of tabs across the top of the project area.
/// Index 0 is always the project overview and cannot be closed.
class WorkspaceTabBar extends StatelessWidget {
  final List<WorkspaceTab> tabs;
  final int activeIndex;
  final ValueChanged<int> onSelected;
  final ValueChanged<int> onClosed;
  final ValueChanged<int> onCloseOthers;
  final VoidCallback onCloseAll;

  /// Shown before the first tab, e.g. a button that shows or hides the explorer
  final Widget? leading;

  /// Shown at the right end of the strip
  final Widget? trailing;

  const WorkspaceTabBar({
    super.key,
    required this.tabs,
    required this.activeIndex,
    required this.onSelected,
    required this.onClosed,
    required this.onCloseOthers,
    required this.onCloseAll,
    this.leading,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _buildStrip()),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }

  Widget _buildStrip() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (leading != null) leading!,
          _TabButton(
            key: const ValueKey('tab-project'),
            icon: Icons.dashboard_rounded,
            label: 'Project',
            active: activeIndex == 0,
            onTap: () => onSelected(0),
          ),
          for (int i = 0; i < tabs.length; i++)
            _TabButton(
              key: ValueKey('tab-${tabs[i].key}'),
              icon: tabs[i].icon,
              label: tabs[i].name,
              active: activeIndex == i + 1,
              onTap: () => onSelected(i + 1),
              onClose: () => onClosed(i + 1),
              onCloseOthers: () => onCloseOthers(i + 1),
              onCloseAll: onCloseAll,
            ),
        ],
      ),
    );
  }
}

class _TabButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClose;
  final VoidCallback? onCloseOthers;
  final VoidCallback? onCloseAll;

  const _TabButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.onClose,
    this.onCloseOthers,
    this.onCloseAll,
  });

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
  bool _hovered = false;

  Future<void> _showMenu(BuildContext context, Offset globalPosition) async {
    if (widget.onClose == null) return;

    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPosition & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(value: 'close', child: Text('Close')),
        PopupMenuItem(value: 'others', child: Text('Close Others')),
        PopupMenuItem(value: 'all', child: Text('Close All')),
      ],
    );

    switch (choice) {
      case 'close':
        widget.onClose?.call();
      case 'others':
        widget.onCloseOthers?.call();
      case 'all':
        widget.onCloseAll?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final foreground =
        widget.active ? colorScheme.onSurface : colorScheme.onSurfaceVariant;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: Listener(
        onPointerDown: (event) {
          if (event.buttons == kMiddleMouseButton) {
            widget.onClose?.call();
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapDown: (details) =>
              _showMenu(context, details.globalPosition),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            constraints: const BoxConstraints(maxWidth: 230),
            padding: const EdgeInsets.only(left: 14, right: 6),
            decoration: BoxDecoration(
              color: widget.active
                  ? colorScheme.surface
                  : _hovered
                      ? colorScheme.surfaceContainerHigh
                      : Colors.transparent,
              border: Border(
                top: BorderSide(
                  color:
                      widget.active ? colorScheme.primary : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon,
                    size: 18,
                    color: widget.active
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontWeight:
                          widget.active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (widget.onClose != null) ...[
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Close (Ctrl+W)',
                    waitDuration: const Duration(milliseconds: 600),
                    child: InkResponse(
                      onTap: widget.onClose,
                      radius: 14,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: (widget.active || _hovered)
                              ? foreground
                              : Colors.transparent,
                        ),
                      ),
                    ),
                  ),
                ] else
                  const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Slim title row used instead of a separate app bar when an editor is shown inside a tab
class EditorHeader extends StatelessWidget {
  final IconData icon;
  final Widget title;

  const EditorHeader({super.key, required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colorScheme.primary),
          const SizedBox(width: 10),
          Flexible(child: title),
        ],
      ),
    );
  }
}
