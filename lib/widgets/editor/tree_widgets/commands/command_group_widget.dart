import 'package:flutter/material.dart';
import 'package:pathplanner/commands/command.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/commands/path_command.dart';
import 'package:pathplanner/commands/wait_command.dart';
import 'package:pathplanner/widgets/conditional_widget.dart';
import 'package:pathplanner/widgets/editor/tree_widgets/commands/add_command_button.dart';
import 'package:pathplanner/widgets/editor/tree_widgets/commands/duplicate_command_button.dart';
import 'package:pathplanner/widgets/editor/tree_widgets/commands/named_command_widget.dart';
import 'package:pathplanner/widgets/editor/tree_widgets/commands/path_command_widget.dart';
import 'package:pathplanner/widgets/editor/tree_widgets/commands/wait_command_widget.dart';
import 'package:undo/undo.dart';

/// Carries a command that is being dragged from one group into another
class _CommandDragData {
  final CommandGroup sourceGroup;
  final int index;
  final VoidCallback? onSourceUpdated;

  const _CommandDragData(this.sourceGroup, this.index, this.onSourceUpdated);

  Command get command => sourceGroup.commands[index];
}

bool _groupContains(CommandGroup parent, CommandGroup target) {
  for (final cmd in parent.commands) {
    if (identical(cmd, target)) return true;
    if (cmd is CommandGroup && _groupContains(cmd, target)) return true;
  }
  return false;
}

String _commandLabel(Command cmd) {
  if (cmd is PathCommand) return 'Path: ${cmd.pathName ?? ''}';
  if (cmd is NamedCommand) return cmd.name ?? 'Named command';
  if (cmd is WaitCommand) return 'Wait';
  if (cmd is CommandGroup) return '${cmd.type} group';
  return cmd.type;
}

class CommandGroupWidget extends StatelessWidget {
  final CommandGroup command;
  final VoidCallback? onUpdated;
  final VoidCallback? onRemoved;
  final ValueChanged<String>? onGroupTypeChanged;
  final double subCommandElevation;
  final List<String>? allPathNames;
  final ValueChanged<String?>? onPathCommandHovered;
  final ChangeStack undoStack;
  final VoidCallback? onDuplicateCommand;
  final bool showEditPathButton;
  final Function(String?)? onEditPathPressed;

  const CommandGroupWidget({
    super.key,
    required this.command,
    this.onUpdated,
    this.onGroupTypeChanged,
    this.onRemoved,
    this.subCommandElevation = 4.0,
    this.allPathNames,
    this.onPathCommandHovered,
    required this.undoStack,
    this.onDuplicateCommand,
    this.showEditPathButton = true,
    this.onEditPathPressed,
  });

  @override
  Widget build(BuildContext context) {
    ColorScheme colorScheme = Theme.of(context).colorScheme;

    String type =
        '${command.type[0].toUpperCase()}${command.type.substring(1)}';

    return DragTarget<_CommandDragData>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        if (identical(data.sourceGroup, command)) return false;
        final moving = data.command;
        // Never drop a group into itself or into one of its own children
        if (moving is CommandGroup &&
            (identical(moving, command) || _groupContains(moving, command))) {
          return false;
        }
        return true;
      },
      onAcceptWithDetails: (details) => _moveInto(details.data),
      builder: (context, candidates, rejected) => Container(
        decoration: candidates.isEmpty
            ? null
            : BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colorScheme.primary, width: 2),
                color: colorScheme.primary.withAlpha(30),
              ),
        child: _isTimeoutCommand
            ? _buildTimeoutRow(context, colorScheme)
            : _buildGroup(context, colorScheme, type),
      ),
    );
  }

  /// A race of [named command, wait] is "run this command, stop it after N seconds".
  /// Show it as one short row instead of a full group with two cards.
  bool get _isTimeoutCommand =>
      onRemoved != null &&
      command is RaceCommandGroup &&
      command.commands.length == 2 &&
      command.commands[0] is NamedCommand &&
      command.commands[1] is WaitCommand;

  Widget _buildTimeoutRow(BuildContext context, ColorScheme colorScheme) {
    return Row(
      children: [
        Tooltip(
          message: 'Command with timeout: runs the command, then stops it '
              'after the given time (saved as a race group)',
          child: Icon(Icons.timer_outlined, color: colorScheme.primary),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: NamedCommandWidget(
            command: command.commands[0] as NamedCommand,
            onUpdated: onUpdated,
            undoStack: undoStack,
            showButtons: false,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 130,
          child: WaitCommandWidget(
            command: command.commands[1] as WaitCommand,
            onUpdated: onUpdated,
            undoStack: undoStack,
            showButtons: false,
            label: 'Stop after (S)',
          ),
        ),
        DuplicateCommandButton(onPressed: onDuplicateCommand),
        Tooltip(
          message: 'Remove Command',
          waitDuration: const Duration(milliseconds: 500),
          child: IconButton(
            onPressed: onRemoved,
            visualDensity: const VisualDensity(
                horizontal: VisualDensity.minimumDensity,
                vertical: VisualDensity.minimumDensity),
            icon: Icon(Icons.delete, color: colorScheme.error),
          ),
        ),
      ],
    );
  }

  Widget _buildGroup(
      BuildContext context, ColorScheme colorScheme, String type) {
    return Column(
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Material(
                color: Colors.transparent,
                child: ConditionalWidget(
                  condition: onGroupTypeChanged != null,
                  falseChild:
                      Text('$type Group', style: const TextStyle(fontSize: 16)),
                  trueChild: PopupMenuButton(
                    initialValue: command.type,
                    tooltip: '',
                    elevation: 12.0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onSelected: onGroupTypeChanged,
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'sequential',
                        child: Text('Sequential Group'),
                      ),
                      PopupMenuItem(
                        value: 'parallel',
                        child: Text('Parallel Group'),
                      ),
                      PopupMenuItem(
                        value: 'deadline',
                        child: Text('Deadline Group'),
                      ),
                      PopupMenuItem(
                        value: 'race',
                        child: Text('Race Group'),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('$type Group',
                              style: const TextStyle(fontSize: 16)),
                          const Icon(Icons.arrow_drop_down),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: Container()),
            AddCommandButton(
              allowPathCommand: allPathNames != null,
              onTypeChosen: (value) {
                undoStack.add(Change(
                  CommandGroup.cloneCommandsList(command.commands),
                  () {
                    final cmd = Command.fromType(value);
                    if (cmd != null) {
                      command.commands.add(cmd);
                      onUpdated?.call();
                    }
                  },
                  (oldValue) {
                    command.commands = CommandGroup.cloneCommandsList(oldValue);
                    onUpdated?.call();
                  },
                ));
              },
            ),
            Visibility(
                visible: onDuplicateCommand != null,
                child: DuplicateCommandButton(
                  onPressed: onDuplicateCommand,
                )),
            Visibility(
              visible: onRemoved != null,
              child: Tooltip(
                message: 'Remove Command',
                waitDuration: const Duration(seconds: 1),
                child: IconButton(
                  onPressed: onRemoved,
                  visualDensity: const VisualDensity(
                      horizontal: VisualDensity.minimumDensity,
                      vertical: VisualDensity.minimumDensity),
                  icon: Icon(Icons.delete, color: colorScheme.error),
                ),
              ),
            ),
          ],
        ),
        _buildReorderableList(context),
      ],
    );
  }

  Widget _buildReorderableList(BuildContext context) {
    ColorScheme colorScheme = Theme.of(context).colorScheme;

    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemBuilder: (context, index) {
        if (command.commands[index] is PathCommand) {
          return MouseRegion(
            onEnter: (event) => onPathCommandHovered
                ?.call((command.commands[index] as PathCommand).pathName),
            onExit: (event) => onPathCommandHovered?.call(null),
            key: Key('$index'),
            child: Card(
              elevation: 0,
              color: colorScheme.primary.withValues(alpha: 0.10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(
                    color: colorScheme.primary.withValues(alpha: 0.55)),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 10.0),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: index,
                      child: const Icon(Icons.drag_handle),
                    ),
                    _buildMoveHandle(index),
                    const SizedBox(width: 8),
                    Expanded(
                      child: PathCommandWidget(
                        command: command.commands[index] as PathCommand,
                        allPathNames: allPathNames ?? [],
                        onUpdated: onUpdated,
                        onRemoved: () {
                          onPathCommandHovered?.call(null);
                          _removeCommand(index);
                        },
                        undoStack: undoStack,
                        onDuplicateCommand: () => _duplicateCommand(index),
                        showEditButton: showEditPathButton,
                        onEditPathPressed: onEditPathPressed,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        } else {
          return Card(
            elevation: 0,
            color: colorScheme.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            key: Key('$index'),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 10.0),
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_handle),
                  ),
                  _buildMoveHandle(index),
                  const SizedBox(width: 8),
                  Expanded(child: _buildSubCommand(index)),
                ],
              ),
            ),
          );
        }
      },
      itemCount: command.commands.length,
      onReorder: (oldIndex, newIndex) {
        if (oldIndex < newIndex) {
          newIndex -= 1;
        }

        undoStack.add(Change(
          CommandGroup.cloneCommandsList(command.commands),
          () {
            List<Command> cmds = List.of(command.commands);
            Command temp = cmds.removeAt(oldIndex);
            cmds.insert(newIndex, temp);
            command.commands = cmds;
            onUpdated?.call();
          },
          (oldValue) {
            command.commands = CommandGroup.cloneCommandsList(oldValue);
            onUpdated?.call();
          },
        ));
      },
    );
  }

  /// Drag this onto another group to move the command there
  Widget _buildMoveHandle(int index) {
    return Draggable<_CommandDragData>(
      data: _CommandDragData(command, index, onUpdated),
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(_commandLabel(command.commands[index])),
        ),
      ),
      child: const Tooltip(
        message: 'Drag onto another group to move this command into it',
        waitDuration: Duration(milliseconds: 500),
        child: Padding(
          padding: EdgeInsets.only(left: 4),
          child: Icon(Icons.open_with, size: 18),
        ),
      ),
    );
  }

  void _moveInto(_CommandDragData data) {
    final source = data.sourceGroup;
    final index = data.index;
    if (index >= source.commands.length) return;

    undoStack.add(Change(
      (
        CommandGroup.cloneCommandsList(source.commands),
        CommandGroup.cloneCommandsList(command.commands),
      ),
      () {
        final moved = source.commands.removeAt(index);
        command.commands.add(moved);
        data.onSourceUpdated?.call();
        onUpdated?.call();
      },
      (oldValue) {
        source.commands = CommandGroup.cloneCommandsList(oldValue.$1);
        command.commands = CommandGroup.cloneCommandsList(oldValue.$2);
        data.onSourceUpdated?.call();
        onUpdated?.call();
      },
    ));
  }

  Widget _buildSubCommand(int cmdIndex) {
    if (command.commands[cmdIndex] is NamedCommand) {
      return NamedCommandWidget(
        command: command.commands[cmdIndex] as NamedCommand,
        onUpdated: onUpdated,
        onRemoved: () => _removeCommand(cmdIndex),
        undoStack: undoStack,
        onDuplicateCommand: () => _duplicateCommand(cmdIndex),
      );
    } else if (command.commands[cmdIndex] is WaitCommand) {
      return WaitCommandWidget(
        command: command.commands[cmdIndex] as WaitCommand,
        onUpdated: onUpdated,
        onRemoved: () => _removeCommand(cmdIndex),
        undoStack: undoStack,
        onDuplicateCommand: () => _duplicateCommand(cmdIndex),
      );
    } else if (command.commands[cmdIndex] is CommandGroup) {
      return CommandGroupWidget(
        command: command.commands[cmdIndex] as CommandGroup,
        undoStack: undoStack,
        subCommandElevation: (subCommandElevation == 1.0) ? 4.0 : 1.0,
        onUpdated: onUpdated,
        onRemoved: () => _removeCommand(cmdIndex),
        allPathNames: allPathNames,
        onPathCommandHovered: onPathCommandHovered,
        showEditPathButton: showEditPathButton,
        onEditPathPressed: onEditPathPressed,
        onGroupTypeChanged: (value) {
          undoStack.add(Change(
            command.commands[cmdIndex].type,
            () {
              List<Command> cmds =
                  (command.commands[cmdIndex] as CommandGroup).commands;
              final cmd = Command.fromType(value, commands: cmds);
              if (cmd != null) {
                command.commands[cmdIndex] = cmd;
                onUpdated?.call();
              }
            },
            (oldValue) {
              List<Command> cmds =
                  (command.commands[cmdIndex] as CommandGroup).commands;
              final cmd = Command.fromType(oldValue, commands: cmds);
              if (cmd != null) {
                command.commands[cmdIndex] = cmd;
                onUpdated?.call();
              }
            },
          ));
        },
        onDuplicateCommand: () => _duplicateCommand(cmdIndex),
      );
    }

    return Container();
  }

  void _removeCommand(int idx) {
    undoStack.add(Change(
      CommandGroup.cloneCommandsList(command.commands),
      () {
        command.commands.removeAt(idx);
        onUpdated?.call();
      },
      (oldValue) {
        command.commands = CommandGroup.cloneCommandsList(oldValue);
        onUpdated?.call();
      },
    ));
  }

  void _duplicateCommand(int idx) {
    undoStack.add(Change(
      CommandGroup.cloneCommandsList(command.commands),
      () {
        Command commandToDuplicate = command.commands.elementAt(idx).clone();
        command.commands.insert(idx + 1, commandToDuplicate);
        onUpdated?.call();
      },
      (oldValue) {
        command.commands = CommandGroup.cloneCommandsList(oldValue);
        onUpdated?.call();
      },
    ));
  }
}
