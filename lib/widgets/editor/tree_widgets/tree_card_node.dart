import 'package:flutter/material.dart';

/// One section of the editor side panel. Flat rows separated by thin lines,
/// with an accent bar on the left while a section is open (like the
/// collapsible sections of a code editor), instead of a stack of raised cards.
class TreeCardNode extends StatefulWidget {
  final Widget title;
  final Widget? leading;
  final double elevation;
  final List<Widget> children;
  final VoidCallback? onHoverStart;
  final VoidCallback? onHoverEnd;
  final double indent;
  final bool initiallyExpanded;
  final ExpansibleController? controller;
  final ValueChanged<bool?>? onExpansionChanged;
  final Widget? trailing;

  const TreeCardNode({
    super.key,
    required this.title,
    this.leading,
    this.elevation = 2,
    required this.children,
    this.onHoverStart,
    this.onHoverEnd,
    this.indent = 16,
    this.initiallyExpanded = false,
    this.controller,
    this.onExpansionChanged,
    this.trailing,
  });

  @override
  State<TreeCardNode> createState() => _TreeCardNodeState();
}

class _TreeCardNodeState extends State<TreeCardNode> {
  late bool _expanded = widget.initiallyExpanded;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    ColorScheme cs = Theme.of(context).colorScheme;

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: MouseRegion(
        onEnter: (event) {
          setState(() => _hovered = true);
          widget.onHoverStart?.call();
        },
        onExit: (event) {
          setState(() => _hovered = false);
          widget.onHoverEnd?.call();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 1),
          decoration: BoxDecoration(
            color: _expanded
                ? cs.primary.withValues(alpha: 0.06)
                : (_hovered
                    ? cs.onSurface.withValues(alpha: 0.05)
                    : Colors.transparent),
            border: Border(
              left: BorderSide(
                  width: 3, color: _expanded ? cs.primary : Colors.transparent),
              bottom: BorderSide(
                  width: 1, color: cs.outlineVariant.withValues(alpha: 0.4)),
            ),
          ),
          child: ExpansionTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.only(left: 6, right: 10),
            title: Row(
              children: [
                if (widget.leading != null)
                  IconTheme(
                    data: IconThemeData(
                        size: 18,
                        color: _expanded ? cs.primary : cs.onSurfaceVariant),
                    child: widget.leading!,
                  ),
                if (widget.leading != null) const SizedBox(width: 8),
                Expanded(child: widget.title),
              ],
            ),
            trailing: widget.trailing,
            controller: widget.controller,
            maintainState: false,
            onExpansionChanged: (v) {
              setState(() => _expanded = v);
              widget.onExpansionChanged?.call(v);
            },
            initiallyExpanded: widget.initiallyExpanded,
            controlAffinity: ListTileControlAffinity.leading,
            childrenPadding: EdgeInsets.fromLTRB(widget.indent, 4, 8, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: widget.children,
          ),
        ),
      ),
    );
  }
}
