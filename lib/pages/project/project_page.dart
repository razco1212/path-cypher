import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:file/file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:pathplanner/util/event_usage.dart';
import 'package:pathplanner/util/mirror.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart';
import 'package:pathplanner/commands/command.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/pages/auto_editor_page.dart';
import 'package:pathplanner/pages/choreo_path_editor_page.dart';
import 'package:pathplanner/pages/path_editor_page.dart';
import 'package:pathplanner/pages/project/assistant_host.dart';
import 'package:pathplanner/pages/project/assistant_panel.dart';
import 'package:pathplanner/pages/project/project_item_card.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/path/choreo_path.dart';
import 'package:pathplanner/path/event_marker.dart';
import 'package:pathplanner/path/path_constraints.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/path/waypoint.dart';
import 'package:pathplanner/robot_features/outside_part.dart';
import 'package:pathplanner/services/ai/ai_answer.dart';
import 'package:pathplanner/services/ai/ai_session.dart';
import 'package:pathplanner/services/ai/ai_spending.dart';
import 'package:pathplanner/services/ai/ai_tools.dart';
import 'package:pathplanner/services/ai/project_tools.dart';
import 'package:pathplanner/services/ai/robot_code.dart';
import 'package:pathplanner/services/ai/robot_sim.dart';
import 'package:pathplanner/services/pplib_telemetry.dart';
import 'package:pathplanner/trajectory/auto_simulator.dart';
import 'package:pathplanner/trajectory/config.dart';
import 'package:pathplanner/util/config_checks.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/pages/project/project_explorer.dart';
import 'package:pathplanner/pages/project/project_home.dart';
import 'package:pathplanner/pages/project/workspace_tabs.dart';
import 'package:pathplanner/widgets/dialogs/management_dialog.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';
import 'package:watcher/watcher.dart';

class ProjectPage extends StatefulWidget {
  static Set<String> events = {};

  final SharedPreferences prefs;
  final FieldImage fieldImage;
  final Directory pathplannerDirectory;
  final Directory choreoDirectory;
  final FileSystem fs;
  final ChangeStack undoStack;
  final bool shortcuts;
  final PPLibTelemetry? telemetry;
  final bool hotReload;
  final VoidCallback? onFoldersChanged;
  final bool simulatePath;
  final bool watchChorDir;

  // Stupid workaround to get when settings are updated
  static bool settingsUpdated = false;

  /// Lets the mouse "back" button step back through open tabs. Returns true if it handled it.
  static bool Function()? backHandler;

  const ProjectPage({
    super.key,
    required this.prefs,
    required this.fieldImage,
    required this.pathplannerDirectory,
    required this.choreoDirectory,
    required this.fs,
    required this.undoStack,
    this.shortcuts = true,
    this.telemetry,
    this.hotReload = false,
    this.onFoldersChanged,
    this.simulatePath = false,
    this.watchChorDir = false,
  });

  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  List<PathPlannerPath> _paths = [];
  List<String> _pathFolders = [];
  List<PathPlannerAuto> _autos = [];
  List<String> _autoFolders = [];
  List<ChoreoPath> _choreoPaths = [];
  late Directory _pathsDirectory;
  late Directory _autosDirectory;
  late Directory _choreoDirectory;
  late String _pathSortValue;
  late String _autoSortValue;
  late bool _pathsCompact;
  late bool _autosCompact;
  DirectoryWatcher? _chorWatcher;
  StreamSubscription<WatchEvent>? _chorWatcherSub;

  late TextEditingController _pathSearchController;
  late TextEditingController _autoSearchController;

  bool _loading = true;

  // Open editors. _activeTab 0 is the project overview, tab i is _tabs[i - 1].
  final List<WorkspaceTab> _tabs = [];
  int _activeTab = 0;

  /// The tabs that were open when this page was left, to open them again
  static ({
    SharedPreferences prefs,
    String project,
    List<({WorkspaceTabKind kind, String name})> tabs,
    int active
  })? _leftOpen;

  // The tabs the user visited before the current one (null = project overview)
  final List<WorkspaceTab?> _tabHistory = [];

  // The explorer side bar
  late bool _explorerVisible;
  late double _explorerWidth;

  // The assistant outlives this page, and works on whichever page is shown now
  static _ProjectPageState? _shownPage;
  late final AssistantHost _assistant =
      AssistantHost.of(widget.pathplannerDirectory.path, _setUpAssistant);
  final GlobalKey _workspaceKey = GlobalKey();
  final GlobalKey<AssistantPanelState> _panelKey = GlobalKey();
  Pose2d? _livePose, _liveTarget;
  List<num>? _liveSpeeds;
  final List<StreamSubscription<dynamic>> _liveSubs = [];

  FileSystem get fs => widget.fs;

  @override
  void initState() {
    super.initState();
    _shownPage = this;
    _assistant.addListener(_onAssistantChanged);
    final telemetry = widget.telemetry;
    if (telemetry != null) {
      _liveSubs.addAll([
        telemetry.currentPoseStream().listen((p) => _livePose = p),
        telemetry.targetPoseStream().listen((p) => _liveTarget = p),
        telemetry.velocitiesStream().listen((v) => _liveSpeeds = v),
      ]);
    }

    _pathSearchController = TextEditingController();
    _autoSearchController = TextEditingController();

    _explorerVisible = widget.prefs.getBool(PrefsKeys.explorerVisible) ??
        Defaults.explorerVisible;
    _explorerWidth = widget.prefs.getDouble(PrefsKeys.explorerWidth) ??
        Defaults.explorerWidth;

    HardwareKeyboard.instance.addHandler(_onTabKeyEvent);
    ProjectPage.backHandler = _goBackOneTab;

    _pathSortValue = widget.prefs.getString(PrefsKeys.pathSortOption) ??
        Defaults.pathSortOption;
    _autoSortValue = widget.prefs.getString(PrefsKeys.autoSortOption) ??
        Defaults.autoSortOption;
    _pathsCompact = widget.prefs.getBool(PrefsKeys.pathsCompactView) ??
        Defaults.pathsCompactView;
    _autosCompact = widget.prefs.getBool(PrefsKeys.autosCompactView) ??
        Defaults.autosCompactView;

    _pathFolders = widget.prefs.getStringList(PrefsKeys.pathFolders) ??
        Defaults.pathFolders;
    _autoFolders = widget.prefs.getStringList(PrefsKeys.autoFolders) ??
        Defaults.autoFolders;

    // Set up choreo directory watcher
    if (widget.watchChorDir) {
      widget.choreoDirectory.exists().then((value) {
        if (value) {
          _chorWatcher = DirectoryWatcher(widget.choreoDirectory.path,
              pollingDelay: const Duration(seconds: 1));

          Timer? loadTimer;

          _chorWatcherSub = _chorWatcher!.events.listen((event) {
            loadTimer?.cancel();
            loadTimer = Timer(const Duration(milliseconds: 500), () {
              _load();
              if (mounted) {
                // The Choreo files changed on disk, so close any open Choreo editors
                setState(() {
                  for (final tab in List.of(_tabs)) {
                    if (tab.kind == WorkspaceTabKind.choreoPath) {
                      _closeTab(tab);
                    }
                  }
                });

                ScaffoldMessenger.of(this.context).showSnackBar(
                    const SnackBar(content: Text('Reloaded Choreo paths')));
              }
            });
          });
        }
      });
    }

    _load();
  }

  @override
  void dispose() {
    if (!_loading) {
      _leftOpen = (
        prefs: widget.prefs,
        project: widget.pathplannerDirectory.path,
        tabs: [for (final t in _tabs) (kind: t.kind, name: t.name)],
        active: _activeTab,
      );
    }
    HardwareKeyboard.instance.removeHandler(_onTabKeyEvent);
    if (ProjectPage.backHandler == _goBackOneTab) {
      ProjectPage.backHandler = null;
    }
    _chorWatcherSub?.cancel();
    if (identical(_shownPage, this)) _shownPage = null;
    _assistant.removeListener(_onAssistantChanged);
    for (final sub in _liveSubs) {
      sub.cancel();
    }

    _pathSearchController.dispose();
    _autoSearchController.dispose();
    super.dispose();
  }

  void _load() async {
    // Make sure dirs exist
    _pathsDirectory =
        fs.directory(join(widget.pathplannerDirectory.path, 'paths'));
    _pathsDirectory.createSync(recursive: true);
    _autosDirectory =
        fs.directory(join(widget.pathplannerDirectory.path, 'autos'));
    _autosDirectory.createSync(recursive: true);
    _choreoDirectory = fs.directory(widget.choreoDirectory);

    var paths =
        await PathPlannerPath.loadAllPathsInDir(_pathsDirectory.path, fs);
    var autos =
        await PathPlannerAuto.loadAllAutosInDir(_autosDirectory.path, fs);
    List<ChoreoPath> choreoPaths =
        await ChoreoPath.loadAllPathsInDir(_choreoDirectory.path, fs);

    List<String> allPathNames = [];
    for (PathPlannerPath path in paths) {
      allPathNames.add(path.name);
    }

    List<String> allChoreoPathNames = [];
    for (ChoreoPath path in choreoPaths) {
      allChoreoPathNames.add(path.name);
    }

    for (int i = 0; i < paths.length; i++) {
      if (!_pathFolders.contains(paths[i].folder)) {
        paths[i].folder = null;
      }
    }
    for (int i = 0; i < autos.length; i++) {
      if (!_autoFolders.contains(autos[i].folder)) {
        autos[i].folder = null;
      }

      autos[i].handleMissingPaths(
          autos[i].choreoAuto ? allChoreoPathNames : allPathNames);
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _paths = paths;
      _autos = autos;
      _choreoPaths = choreoPaths;

      if (_paths.isEmpty) {
        _paths.add(PathPlannerPath.defaultPath(
          pathDir: _pathsDirectory.path,
          name: 'Example Path',
          fs: fs,
          constraints: _getDefaultConstraints(),
        ));
      }

      _sortPaths(_pathSortValue);
      _sortAutos(_autoSortValue);

      if (_loading) _reopenTabs();
      _retargetTabs();

      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Update _pathSortValue from shared preferences
    _pathSortValue = widget.prefs.getString(PrefsKeys.pathSortOption) ??
        Defaults.pathSortOption;

    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    // Stupid workaround but it works
    if (ProjectPage.settingsUpdated) {
      PathConstraints defaultConstraints = _getDefaultConstraints();

      for (PathPlannerPath path in _paths) {
        if (path.useDefaultConstraints) {
          PathConstraints cloned = defaultConstraints.clone();
          cloned.unlimited = path.globalConstraints.unlimited;
          path.globalConstraints = cloned;
          path.generateAndSavePath();
        }
      }

      ProjectPage.settingsUpdated = false;
    }

    final projectView = ProjectHome(
      key: const ValueKey('project-home'),
      projectName: _projectName(),
      unreadableFiles: [
        ...PathPlannerPath.unreadableFiles,
        ...PathPlannerAuto.unreadableFiles,
      ],
      paths: _paths,
      pathFolders: _pathFolders,
      autos: _autos,
      autoFolders: _autoFolders,
      choreoPaths: _choreoPaths,
      buildPathCard: (path) =>
          _buildPathCard(_paths.indexOf(path), this.context),
      buildAutoCard: (auto) =>
          _buildAutoCard(_autos.indexOf(auto), this.context),
      buildChoreoCard: (path) =>
          _buildChoreoPathCard(_choreoPaths.indexOf(path), this.context),
      compact: _pathsCompact,
      sort: _pathSortValue,
      onCompactChanged: (value) {
        widget.prefs.setBool(PrefsKeys.pathsCompactView, value);
        setState(() {
          _pathsCompact = value;
          _autosCompact = value;
        });
      },
      onSortChanged: (value) {
        widget.prefs.setString(PrefsKeys.pathSortOption, value);
        widget.prefs.setString(PrefsKeys.autoSortOption, value);
        setState(() {
          _pathSortValue = value;
          _autoSortValue = value;
          _sortPaths(value);
          _sortAutos(value);
        });
      },
      onNewPath: (folder) => _createNewPath(folder: folder),
      onNewAuto: (folder, choreo) =>
          _createNewAutoIn(folder: folder, choreo: choreo),
      onNewFolder: _onNewFolder,
      onRenameFolder: _onRenameFolder,
      onDeleteFolder: _onDeleteFolder,
      onMoveToFolder: _onMoveToFolder,
      onManage: _showManagementDialog,
    );

    return _buildWorkspace(projectView);
  }

  void _replaceNamedCommand(
      String originalName, String? newName, Command command) {
    if (command is NamedCommand && command.name == originalName) {
      command.name = newName;
    } else if (command is CommandGroup) {
      for (Command cmd in command.commands) {
        _replaceNamedCommand(originalName, newName, cmd);
      }
    }
  }

  Widget _buildPathCard(int i, BuildContext context) {
    final pathCard = ProjectItemCard(
      name: _paths[i].name,
      compact: _pathsCompact,
      fieldImage: widget.fieldImage,
      paths: [_paths[i].pathPositions],
      warningMessage: _paths[i].hasEmptyNamedCommand()
          ? 'Contains a NamedCommand that does not have a command selected'
          : null,
      onDuplicated: () {
        List<String> pathNames = [];
        for (PathPlannerPath path in _paths) {
          pathNames.add(path.name);
        }
        String pathName = 'Copy of ${_paths[i].name}';
        while (pathNames.contains(pathName)) {
          pathName = 'Copy of $pathName';
        }

        setState(() {
          // Save right away so the copy exists on disk before the first edit
          final copy = _paths[i].duplicate(pathName);
          copy.generateAndSavePath();
          _paths.add(copy);
          _sortPaths(_pathSortValue);
        });
      },
      onMirrored: () => _mirrorPath(_paths[i]),
      locked: _isPathLocked(_paths[i].name),
      onLockToggled: () => _togglePathLock(_paths[i].name),
      onDeleted: () {
        _paths[i].deletePath();
        setState(() {
          _paths.removeAt(i);
        });

        List<String> allPathNames = _paths.map((e) => e.name).toList();
        for (PathPlannerAuto auto in _autos) {
          if (!auto.choreoAuto) {
            auto.handleMissingPaths(allPathNames);
          }
        }
      },
      onRenamed: (value) => _renamePath(_paths[i], value, context),
      onOpened: () => _openPath(_paths[i]),
    );

    return LayoutBuilder(builder: (context, constraints) {
      return Draggable<PathPlannerPath>(
        data: _paths[i],
        feedback: SizedBox(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: Opacity(
            opacity: 0.8,
            child: pathCard,
          ),
        ),
        childWhenDragging: Container(),
        child: pathCard,
      );
    });
  }

  Widget _buildChoreoPathCard(int i, BuildContext context) {
    final pathCard = ProjectItemCard(
      name: _choreoPaths[i].name,
      compact: _pathsCompact,
      fieldImage: widget.fieldImage,
      showOptions: false,
      paths: [_choreoPaths[i].pathPositions],
      choreoItem: true,
      onOpened: () => _openTab(WorkspaceTabKind.choreoPath, _choreoPaths[i]),
    );

    return LayoutBuilder(builder: (context, constraints) {
      return Draggable<ChoreoPath>(
        data: _choreoPaths[i],
        feedback: SizedBox(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: Opacity(
            opacity: 0.8,
            child: pathCard,
          ),
        ),
        childWhenDragging: Container(),
        child: pathCard,
      );
    });
  }

  void _openPath(PathPlannerPath path) => _openTab(WorkspaceTabKind.path, path);

  /// Called whenever a path is edited: keeps linked waypoints in sync across all paths
  void _onPathEdited(PathPlannerPath path) {
    // Update the linked rotation for the start/end states
    if (path.waypoints.first.linkedName != null) {
      Waypoint.linked[path.waypoints.first.linkedName!] =
          Pose2d(path.waypoints.first.anchor, path.idealStartingState.rotation);
    }
    if (path.waypoints.last.linkedName != null) {
      Waypoint.linked[path.waypoints.last.linkedName!] =
          Pose2d(path.waypoints.last.anchor, path.goalEndState.rotation);
    }

    // Make sure all paths with linked waypoints are updated
    for (PathPlannerPath p in _paths) {
      bool changed = false;

      for (int i = 0; i < p.waypoints.length; i++) {
        Waypoint w = p.waypoints[i];
        if (w.linkedName != null &&
            Waypoint.linked.containsKey(w.linkedName!)) {
          Pose2d link = Waypoint.linked[w.linkedName!]!;

          if (link.translation.getDistance(w.anchor) >= 0.01) {
            w.move(link.translation.x, link.translation.y);
            changed = true;
          }

          if (i == 0 &&
              (link.rotation - p.idealStartingState.rotation).degrees.abs() >
                  0.01) {
            p.idealStartingState.rotation = link.rotation;
            changed = true;
          } else if (i == p.waypoints.length - 1 &&
              (link.rotation - p.goalEndState.rotation).degrees.abs() > 0.01) {
            p.goalEndState.rotation = link.rotation;
            changed = true;
          }
        }
      }

      if (changed) {
        p.generateAndSavePath();

        if (widget.hotReload) {
          widget.telemetry?.hotReloadPath(p);
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Tabs
  // ---------------------------------------------------------------------------

  WorkspaceTab? get _currentTab =>
      (_activeTab == 0 || _activeTab > _tabs.length)
          ? null
          : _tabs[_activeTab - 1];

  /// Locks are remembered on this computer only, never in the path/auto files.
  /// A locked item can be opened and looked at, but not changed.
  List<String> get _lockedAutos =>
      widget.prefs.getStringList(PrefsKeys.lockedAutos) ?? [];

  List<String> get _lockedPaths =>
      widget.prefs.getStringList(PrefsKeys.lockedPaths) ?? [];

  bool _isAutoLocked(String name) => _lockedAutos.contains(name);

  /// The name of a locked auto that uses this path, if there is one
  String? _lockedAutoUsing(String pathName) {
    final locked = _lockedAutos;
    for (final auto in _autos) {
      if (!auto.choreoAuto &&
          locked.contains(auto.name) &&
          auto.getAllPathNames().contains(pathName)) {
        return auto.name;
      }
    }
    return null;
  }

  bool _isPathLocked(String name) =>
      _lockedPaths.contains(name) || _lockedAutoUsing(name) != null;

  void _toggle(String key, List<String> current, String name) {
    final list = [...current];
    if (!list.remove(name)) list.add(name);
    widget.prefs.setStringList(key, list);
    setState(() {});
  }

  void _toggleAutoLock(String name) =>
      _toggle(PrefsKeys.lockedAutos, _lockedAutos, name);

  void _togglePathLock(String name) {
    final byAuto = _lockedAutoUsing(name);
    if (byAuto != null) {
      ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
          content: Text(
              '"$name" is locked because the auto "$byAuto" is locked. Unlock the auto to unlock this path.')));
      return;
    }
    _toggle(PrefsKeys.lockedPaths, _lockedPaths, name);
  }

  /// Lets the editor be looked at but not changed while locked. The editor stays
  /// at the same place in the tree so no editing state is lost when toggling.
  Widget _lockGuard(
      {required Widget editor,
      required bool locked,
      String? message,
      VoidCallback? onUnlock}) {
    return Stack(
      children: [
        Positioned.fill(child: AbsorbPointer(absorbing: locked, child: editor)),
        if (locked)
          Positioned(
            left: 0,
            right: 0,
            bottom: 76,
            child: Center(
              child: Material(
                elevation: 6,
                color: Theme.of(this.context).colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_rounded,
                          size: 18,
                          color: Theme.of(this.context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Text(message ?? 'Locked: view only'),
                      if (onUnlock != null)
                        TextButton(
                            onPressed: onUnlock, child: const Text('Unlock')),
                      if (onUnlock == null) const SizedBox(width: 10),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Opens the item in a tab, or switches to its tab if it is already open
  /// Shows what was open before the user went to another page of the app
  void _reopenTabs() {
    final left = _leftOpen;
    if (left == null ||
        !identical(left.prefs, widget.prefs) ||
        left.project != widget.pathplannerDirectory.path) {
      return;
    }
    for (int i = 0; i < left.tabs.length; i++) {
      final item = _findItem(left.tabs[i].kind, left.tabs[i].name);
      if (item == null) continue;
      _tabs.add(WorkspaceTab(left.tabs[i].kind, item));
      if (left.active == i + 1) _activeTab = _tabs.length;
    }
  }

  void _openTab(WorkspaceTabKind kind, Object item) {
    setState(() {
      var tab = _tabs.firstWhereOrNull((t) => t.matches(kind, item));
      if (tab == null) {
        tab = WorkspaceTab(kind, item);
        _tabs.add(tab);
      }
      _activate(_tabs.indexOf(tab) + 1);
    });
  }

  /// Switch to a tab, remembering where we came from. Call inside setState.
  void _activate(int index) {
    if (index == _activeTab) return;

    final previous = _currentTab;
    if (_tabHistory.isEmpty || !identical(_tabHistory.last, previous)) {
      _tabHistory.add(previous);
      if (_tabHistory.length > 30) _tabHistory.removeAt(0);
    }
    _activeTab = index;
    _refreshOrderIfOverview();
  }

  /// Switch straight to a tab without adding to the history. Call inside setState.
  void _switchTo(WorkspaceTab? target) {
    _activeTab = target == null ? 0 : _tabs.indexOf(target) + 1;
    _refreshOrderIfOverview();
  }

  /// Edited items move to the top of "recent" sorting, so refresh when returning to the overview
  void _refreshOrderIfOverview() {
    if (_activeTab == 0) {
      _sortPaths(_pathSortValue);
      _sortAutos(_autoSortValue);
    }
  }

  /// Closes a tab. Call inside setState (or during build).
  void _closeTab(WorkspaceTab tab) {
    final idx = _tabs.indexOf(tab);
    if (idx < 0) return;

    final wasActive = _activeTab == idx + 1;
    tab.undoStack.clearHistory();
    _tabs.removeAt(idx);
    _tabHistory.removeWhere((t) => identical(t, tab));

    if (wasActive) {
      // Go back to the tab the user was on before, or the overview
      final target = _tabHistory.isNotEmpty ? _tabHistory.removeLast() : null;
      _switchTo(target);
    } else if (_activeTab > idx + 1) {
      _activeTab--;
    }
  }

  void _closeOtherTabs(int keepIndex) {
    setState(() {
      final keep = _tabs[keepIndex - 1];
      for (final tab in List.of(_tabs)) {
        if (!identical(tab, keep)) _closeTab(tab);
      }
      _switchTo(keep);
    });
  }

  void _closeAllTabs() {
    setState(() {
      for (final tab in List.of(_tabs)) {
        _closeTab(tab);
      }
      _activeTab = 0;
      _refreshOrderIfOverview();
    });
  }

  Object? _findItem(WorkspaceTabKind kind, String name) {
    switch (kind) {
      case WorkspaceTabKind.path:
        return _paths.firstWhereOrNull((p) => p.name == name);
      case WorkspaceTabKind.auto:
        return _autos.firstWhereOrNull((a) => a.name == name);
      case WorkspaceTabKind.choreoPath:
        return _choreoPaths.firstWhereOrNull((p) => p.name == name);
    }
  }

  bool _itemExists(WorkspaceTab tab) {
    switch (tab.kind) {
      case WorkspaceTabKind.path:
        return _paths.any((p) => identical(p, tab.item));
      case WorkspaceTabKind.auto:
        return _autos.any((a) => identical(a, tab.item));
      case WorkspaceTabKind.choreoPath:
        return _choreoPaths.any((p) => identical(p, tab.item));
    }
  }

  /// After the files are reloaded from disk the objects are new, so point each tab at the new
  /// object with the same name. Tabs whose file is gone are closed.
  void _retargetTabs() {
    for (final tab in List.of(_tabs)) {
      final found = _findItem(tab.kind, tab.name);
      if (found == null) {
        _closeTab(tab);
      } else {
        tab.item = found;
      }
    }
  }

  /// Close tabs whose path or auto was deleted
  void _pruneTabs() {
    for (final tab in List.of(_tabs)) {
      if (!_itemExists(tab)) {
        _closeTab(tab);
      }
    }
  }

  void _openPathByName(String name) {
    final path = _paths.firstWhereOrNull((p) => p.name == name);
    if (path != null) _openPath(path);
  }

  /// Mouse "back" button: go to the tab we were on before. Returns true if handled.
  bool _goBackOneTab() {
    if (!mounted || _activeTab == 0) return false;

    setState(() {
      WorkspaceTab? target;
      while (_tabHistory.isNotEmpty) {
        final candidate = _tabHistory.removeLast();
        if (candidate == null || _tabs.contains(candidate)) {
          target = candidate;
          break;
        }
      }
      _switchTo(target);
    });
    return true;
  }

  /// Ctrl+D talks to the assistant, Ctrl+W closes the current tab, Ctrl+Tab / Ctrl+Shift+Tab switch between tabs
  bool _onTabKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (!(ModalRoute.of(this.context)?.isCurrent ?? true)) return false;

    final keyboard = HardwareKeyboard.instance;
    final modifier =
        Platform.isMacOS ? keyboard.isMetaPressed : keyboard.isControlPressed;
    if (!modifier) return false;

    if (event.physicalKey == PhysicalKeyboardKey.keyB) {
      _setExplorerVisible(!_explorerVisible);
      return true;
    }

    if (event.physicalKey == PhysicalKeyboardKey.keyD) {
      _startVoice();
      return true;
    }

    if (_tabs.isEmpty) return false;

    if (event.physicalKey == PhysicalKeyboardKey.keyW) {
      final tab = _currentTab;
      if (tab == null) return false;
      setState(() => _closeTab(tab));
      return true;
    }

    if (event.physicalKey == PhysicalKeyboardKey.tab) {
      final count = _tabs.length + 1;
      final next = keyboard.isShiftPressed
          ? (_activeTab - 1 + count) % count
          : (_activeTab + 1) % count;
      setState(() => _activate(next));
      return true;
    }

    return false;
  }

  void _setExplorerVisible(bool visible) {
    setState(() => _explorerVisible = visible);
    widget.prefs.setBool(PrefsKeys.explorerVisible, visible);
  }

  void _createNewPath({String? folder}) {
    final names = _paths.map((p) => p.name).toSet();
    String pathName = 'New Path';
    while (names.contains(pathName)) {
      pathName = 'New $pathName';
    }

    final path = PathPlannerPath.defaultPath(
      pathDir: _pathsDirectory.path,
      name: pathName,
      fs: fs,
      folder: folder,
      constraints: _getDefaultConstraints(),
    );
    // Write the file right away, not only after the first edit
    path.generateAndSavePath();
    setState(() {
      _paths.add(path);
      _sortPaths(_pathSortValue);
    });
    // Open it straight away, where its name can be changed
    _openPath(path);
  }

  void _createNewAutoIn({String? folder, bool choreo = false}) {
    final names = _autos.map((a) => a.name).toSet();
    String autoName = 'New Auto';
    while (names.contains(autoName)) {
      autoName = 'New $autoName';
    }

    final auto = PathPlannerAuto.defaultAuto(
      autoDir: _autosDirectory.path,
      name: autoName,
      fs: fs,
      folder: folder,
      choreoAuto: choreo,
    );
    auto.saveFile();
    setState(() {
      _autos.add(auto);
      _sortAutos(_autoSortValue);
    });
    _openTab(WorkspaceTabKind.auto, auto);
  }

  // ---------------------------------------------------------------------------
  // Assistant
  // ---------------------------------------------------------------------------

  void _onAssistantChanged() {
    if (mounted) setState(() {});
  }

  void _undoAssistantChange() {
    final problem = _assistant.undoLast();
    if (problem != null) {
      ScaffoldMessenger.of(this.context)
          .showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  /// Everything goes through the page that is shown now, because this one may be
  /// replaced while the assistant is working
  static _ProjectPageState _page() {
    final page = _shownPage;
    if (page == null || !page.mounted || page._loading) {
      throw StateError(
          'The project page is not open. Ask the user to go back to it.');
    }
    return page;
  }

  void _setUpAssistant(AssistantHost host) {
    final fs = widget.fs;
    final prefs = widget.prefs;
    final root =
        RobotCode.rootOf(widget.pathplannerDirectory.path, widget.fs.path);
    Future<bool> confirm(String title, String details) async =>
        await _page()._confirmAssistantAction(title, details) &&
        !host.session.stopped;

    final tools = AiTools(
      fs: fs,
      project: ProjectTools(
        paths: () => _page()._paths,
        autos: () => _page()._autos,
        events: () => ProjectPage.events,
        fieldSize: () => _page().widget.fieldImage.getFieldSizeMeters(),
        defaultConstraints: () => _page()._getDefaultConstraints(),
        newPath: (name) => PathPlannerPath.defaultPath(
          pathDir: _page()._pathsDirectory.path,
          name: name,
          fs: fs,
          constraints: _page()._getDefaultConstraints(),
        ),
        newAuto: (name) => PathPlannerAuto.defaultAuto(
          autoDir: _page()._autosDirectory.path,
          name: name,
          fs: fs,
        ),
        addPath: (path) => _page()._addAssistantPath(path),
        addAuto: (auto) => _page()._addAssistantAuto(auto),
        savePath: (path) => _page()._saveAssistantPath(path),
        saveAuto: (auto) => _page()._saveAssistantAuto(auto),
        deleteItems: (paths, autos) =>
            _page()._deleteForAssistant(paths, autos),
        confirm: confirm,
        onChanged: host.addUndo,
        lockedReason: (kind, name) {
          final page = _page();
          final locked = kind == 'path'
              ? page._isPathLocked(name)
              : page._isAutoLocked(name);
          return locked
              ? '"$name" is locked. The user has to unlock it first.'
              : null;
        },
      ),
      code: RobotCode(
        fs: fs,
        root: root,
        confirm: confirm,
        onChanged: host.addUndo,
      ),
      sim: RobotSim(fs, root),
      app: AiAppActions(
        estimateTimes: () => _page()._describeTimes(),
        robotSettings: () => _page()._describeRobotSettings(),
        liveRobot: () => _page()._describeLiveRobot(),
        openItem: (kind, name) => _page()._openForAssistant(kind, name),
        screenPicture: () => _page()._takeWorkspacePicture(),
        runs: () => _page().widget.telemetry?.recorder.runs ?? [],
        showAnswer: (cards) => host.session.showCards(cards),
      ),
    );

    host.tools = tools;
    host.session = AiSession(
      tools: aiToolDefinitions,
      systemPrompt: aiSystemPrompt,
      runTool: tools.run,
      finalTools: const {'show_answer'},
      describeTool: AiTools.describe,
      onStop: tools.sim.cancelRun,
      onCost: (dollars) => AiSpending.add(prefs, dollars),
      contextNote: () {
        final page = _shownPage;
        if (page == null) return '';
        final tab = page._currentTab;
        return 'Project: ${page._projectName()}. On screen: '
            '${tab == null ? 'the project overview' : '${tab.kind.name} "${tab.name}"'}.';
      },
    );
  }

  void _addAssistantPath(PathPlannerPath path) {
    path.generateAndSavePath();
    setState(() {
      _paths.add(path);
      _sortPaths(_pathSortValue);
    });
    _openPath(path);
  }

  void _addAssistantAuto(PathPlannerAuto auto) {
    auto.saveFile();
    setState(() {
      _autos.add(auto);
      _sortAutos(_autoSortValue);
    });
    _openTab(WorkspaceTabKind.auto, auto);
  }

  void _deleteForAssistant(
      List<PathPlannerPath> paths, List<PathPlannerAuto> autos) {
    final failed = <String>[];
    for (final auto in autos) {
      auto.delete();
      if (fs.file(join(auto.autoDir, '${auto.name}.auto')).existsSync()) {
        failed.add(auto.name);
      } else {
        _autos.remove(auto);
      }
    }
    for (final path in paths) {
      path.deletePath();
      if (fs.file(join(path.pathDir, '${path.name}.path')).existsSync()) {
        failed.add(path.name);
      } else {
        _paths.remove(path);
      }
    }
    // Also closes their tabs
    setState(_retargetTabs);
    if (failed.isNotEmpty) {
      throw StateError(
          'Could not delete ${failed.join(', ')}. The rest was deleted.');
    }
  }

  void _saveAssistantPath(PathPlannerPath path) {
    path.generateAndSavePath();
    _onPathEdited(path);
    if (widget.hotReload) widget.telemetry?.hotReloadPath(path);
    _reloadEditors(path);
  }

  void _saveAssistantAuto(PathPlannerAuto auto) {
    auto.saveFile();
    if (widget.hotReload) widget.telemetry?.hotReloadAuto(auto);
    _reloadEditors(auto);
  }

  /// Rebuilds the open editor of [item], which keeps its own copy of what it shows.
  /// An auto on screen is rebuilt too, because it draws its paths.
  void _reloadEditors(Object item) {
    setState(() {
      for (int i = 0; i < _tabs.length; i++) {
        final old = _tabs[i];
        final isShownAuto =
            _activeTab == i + 1 && old.kind == WorkspaceTabKind.auto;
        if (!identical(old.item, item) && !isShownAuto) continue;

        final fresh = WorkspaceTab(old.kind, old.item);
        _tabs[i] = fresh;
        for (int h = 0; h < _tabHistory.length; h++) {
          if (identical(_tabHistory[h], old)) _tabHistory[h] = fresh;
        }
        old.undoStack.clearHistory();
      }
    });
  }

  /// Opens the path of [card] and marks its points on the big field
  void _showCardOnField(AiCard card) {
    final path = card.path;
    if (path != null) {
      final item = _findItem(WorkspaceTabKind.path, path);
      if (item == null) return;
      _openTab(WorkspaceTabKind.path, item);
    }
    FieldNotes.shown.value = FieldNotes(card.notes, path);
  }

  /// Opens the assistant if needed, and listens to the user
  void _startVoice() {
    if (!_assistant.visible) setState(() => _assistant.visible = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _panelKey.currentState?.startVoice());
  }

  void _openForAssistant(String kind, String name) {
    final tabKind =
        kind == 'path' ? WorkspaceTabKind.path : WorkspaceTabKind.auto;
    final item = _findItem(tabKind, name);
    if (item == null) throw ArgumentError('There is no $kind named "$name"');
    _openTab(tabKind, item);
  }

  Future<String> _takeWorkspacePicture() async {
    // Let an editor that was just opened draw itself
    await Future.delayed(const Duration(milliseconds: 700));
    final boundary = _workspaceKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) throw StateError('Nothing is on the screen');

    final image = await boundary.toImage(
        pixelRatio: min(1.5, 1500 / boundary.size.longestSide));
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) throw StateError('The picture could not be taken');
    return base64Encode(data.buffer.asUint8List());
  }

  String _describeTimes() {
    final config = RobotConfig.fromPrefs(widget.prefs);
    String time(List<PathPlannerPath> paths) {
      try {
        final result = AutoSimulator.simulateAuto(paths, config);
        final seconds = result?.getTotalTimeSeconds();
        if (seconds == null || !seconds.isFinite) return 'cannot be driven';
        final top = result!.states
            .map((s) =>
                sqrt(pow(s.fieldSpeeds.vx, 2) + pow(s.fieldSpeeds.vy, 2)))
            .reduce(max);
        return '${seconds.toStringAsFixed(2)} s, top speed ${top.toStringAsFixed(2)} m/s';
      } catch (_) {
        return 'cannot be driven';
      }
    }

    final byName = {for (final p in _paths) p.name: p};
    return [
      'Paths:',
      for (final p in _paths)
        '  ${p.name}: ${time([
              p
            ])} (limits ${p.globalConstraints.maxVelocityMPS} m/s, ${p.globalConstraints.maxAccelerationMPSSq} m/s²)',
      'Autos, driving only:',
      for (final a in _autos)
        if (a.choreoAuto)
          '  ${a.name}: uses Choreo paths, not calculated'
        else
          '  ${a.name}: ${time([
                for (final n in a.getAllPathNames())
                  if (byName[n] != null) byName[n]!
              ])}',
    ].join('\n');
  }

  String _describeRobotSettings() {
    final config = RobotConfig.fromPrefs(widget.prefs);
    final module = config.moduleConfig;
    final trackwidth = widget.prefs.getDouble(PrefsKeys.robotTrackwidth) ??
        Defaults.robotTrackwidth;
    final warnings = robotConfigWarnings(
      massKg: config.massKG,
      moi: config.moi,
      wheelRadiusM: module.wheelRadiusMeters,
      maxDriveSpeed: module.maxDriveVelocityMPS,
      wheelCOF: module.wheelCOF,
      trackwidthM: trackwidth,
    );
    return [
      jsonEncode({
        'type': config.holonomic ? 'swerve' : 'tank',
        'bumperWidthMeters': config.bumperSize.width,
        'bumperLengthMeters': config.bumperSize.height,
        'partsOutsideBumper': OutsidePart.describe(widget.prefs),
        'massKg': config.massKG,
        'moiKgM2': config.moi,
        'wheelRadiusMeters': module.wheelRadiusMeters,
        'maxDriveSpeedMps': module.maxDriveVelocityMPS,
        'driveMotor':
            widget.prefs.getString(PrefsKeys.driveMotor) ?? Defaults.driveMotor,
        'driveGearing': widget.prefs.getDouble(PrefsKeys.driveGearing) ??
            Defaults.driveGearing,
        'driveCurrentLimit': module.driveCurrentLimit,
        'wheelFriction': module.wheelCOF,
        'defaultConstraints': _getDefaultConstraints().toJson(),
      }),
      if (warnings.isEmpty) 'No warnings.' else ...warnings,
    ].join('\n');
  }

  String _describeLiveRobot() {
    final telemetry = widget.telemetry;
    if (telemetry == null || !telemetry.isConnected) {
      return 'Not connected to a robot or simulator${telemetry == null ? '' : ' (address ${telemetry.getServerAddress()})'}.';
    }
    String pose(Pose2d? p) => p == null
        ? 'not published'
        : 'x ${p.translation.x.toStringAsFixed(2)}, y ${p.translation.y.toStringAsFixed(2)}, ${p.rotation.degrees.toStringAsFixed(0)}°';
    final v = _liveSpeeds;
    return [
      'Connected to ${telemetry.getServerAddress()}.',
      'Position: ${pose(_livePose)}',
      'Target: ${pose(_liveTarget)}',
      if (v != null && v.length >= 4)
        'Speed: actual ${v[0].toStringAsFixed(2)} m/s, commanded ${v[1].toStringAsFixed(2)} m/s; '
            'turning: actual ${v[2].toStringAsFixed(0)}, commanded ${v[3].toStringAsFixed(0)} deg/s',
      'These values are only updated while the robot follows a path.',
    ].join('\n');
  }

  Future<bool> _confirmAssistantAction(String title, String details) async {
    final approved = await showDialog<bool>(
      context: this.context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(child: SelectableText(details)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
    return approved ?? false;
  }

  Widget _buildExplorer() {
    return ProjectExplorer(
      key: const ValueKey('explorer'),
      paths: [
        for (final p in _paths)
          ExplorerItem(WorkspaceTabKind.path, p, p.name, p.folder,
              locked: _isPathLocked(p.name)),
      ],
      pathFolders: _pathFolders,
      autos: [
        for (final a in _autos)
          ExplorerItem(WorkspaceTabKind.auto, a, a.name, a.folder,
              locked: _isAutoLocked(a.name)),
      ],
      autoFolders: _autoFolders,
      choreoPaths: [
        for (final c in _choreoPaths)
          ExplorerItem(WorkspaceTabKind.choreoPath, c, c.name, null),
      ],
      activeItem: _currentTab?.item,
      isOpen: (item) => _tabs.any((t) => identical(t.item, item)),
      onOpen: _openTab,
      onNewPath: (folder) => _createNewPath(folder: folder),
      onNewAuto: (folder) => _createNewAutoIn(folder: folder),
      onHide: () => _setExplorerVisible(false),
    );
  }

  Widget _buildWorkspace(Widget projectView) {
    _pruneTabs();

    final main = Column(
      // Make the tab strip and editors span the full width instead of centering
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspaceTabBar(
          tabs: _tabs,
          activeIndex: _activeTab,
          leading: _explorerVisible
              ? null
              : Tooltip(
                  message: 'Show explorer (Ctrl+B)',
                  child: InkResponse(
                    onTap: () => _setExplorerVisible(true),
                    radius: 18,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Icon(Icons.view_sidebar_outlined, size: 20),
                    ),
                  ),
                ),
          onSelected: (i) => setState(() => _activate(i)),
          onClosed: (i) => setState(() => _closeTab(_tabs[i - 1])),
          onCloseOthers: _closeOtherTabs,
          onCloseAll: _closeAllTabs,
          trailing: Tooltip(
            message: 'AI assistant',
            child: TextButton.icon(
              key: const ValueKey('assistant-toggle'),
              onPressed: () =>
                  setState(() => _assistant.visible = !_assistant.visible),
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('AI'),
            ),
          ),
        ),
        Expanded(
          key: const ValueKey('workspace'),
          child: RepaintBoundary(
              key: _workspaceKey,
              child: IndexedStack(
                index: _activeTab,
                children: [
                  KeyedSubtree(
                    key: const ValueKey('project-overview'),
                    child: TickerMode(
                      enabled: _activeTab == 0,
                      child: projectView,
                    ),
                  ),
                  for (int i = 0; i < _tabs.length; i++)
                    KeyedSubtree(
                      key: _tabs[i].key,
                      // Hidden editors keep their state but stop animating
                      child: TickerMode(
                        enabled: _activeTab == i + 1,
                        child: _buildTabEditor(_tabs[i], _activeTab == i + 1),
                      ),
                    ),
                ],
              )),
        ),
      ],
    );

    final colorScheme = Theme.of(this.context).colorScheme;

    return Row(
      children: [
        if (_explorerVisible)
          SizedBox(
            key: const ValueKey('explorer-box'),
            width: _explorerWidth,
            child: _buildExplorer(),
          ),
        if (_explorerVisible)
          MouseRegion(
            key: const ValueKey('explorer-resize'),
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragUpdate: (details) => setState(() {
                _explorerWidth =
                    (_explorerWidth + details.delta.dx).clamp(180.0, 480.0);
              }),
              onHorizontalDragEnd: (_) => widget.prefs
                  .setDouble(PrefsKeys.explorerWidth, _explorerWidth),
              child: Container(
                width: 5,
                color: Colors.transparent,
                child: Center(
                  child: Container(width: 1, color: colorScheme.outlineVariant),
                ),
              ),
            ),
          ),
        Expanded(key: const ValueKey('main-area'), child: main),
        if (_assistant.visible)
          Container(
            key: const ValueKey('assistant-box'),
            width: 360,
            decoration: BoxDecoration(
              border:
                  Border(left: BorderSide(color: colorScheme.outlineVariant)),
            ),
            child: AssistantPanel(
              key: _panelKey,
              session: _assistant.session,
              prefs: widget.prefs,
              onClose: () => setState(() => _assistant.visible = false),
              onLogAdded: _assistant.tools.addedLogs.add,
              undoLabel: _assistant.undoLabel,
              onUndo: _undoAssistantChange,
              fieldImage: widget.fieldImage,
              robotSize: RobotConfig.fromPrefs(widget.prefs).bumperSize,
              robotFeatures: OutsidePart.loadFeatures(widget.prefs),
              pathPoints: (name) => [
                for (final p in _paths)
                  if (p.name == name)
                    for (final point in p.pathPoints) point.position
              ],
              onShowCard: _showCardOnField,
              // Names that are used the most come first
              voiceNames: () => [
                for (final a in _autos) a.name,
                for (final p in _paths) p.name,
                ...ProjectPage.events,
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTabEditor(WorkspaceTab tab, bool isActive) {
    switch (tab.kind) {
      case WorkspaceTabKind.path:
        final path = tab.item as PathPlannerPath;
        final pathLocked = _isPathLocked(path.name);
        final byAuto = _lockedAutoUsing(path.name);
        return _lockGuard(
            locked: pathLocked,
            message: byAuto != null
                ? 'Locked because auto "$byAuto" is locked: view only'
                : 'Locked: view only',
            onUnlock: byAuto != null ? null : () => _togglePathLock(path.name),
            editor: PathEditorPage(
              prefs: widget.prefs,
              path: path,
              usedByAutos: [
                for (PathPlannerAuto auto in _autos)
                  if (auto.getAllPathNames().contains(path.name)) auto.name,
              ],
              fieldImage: widget.fieldImage,
              undoStack: tab.undoStack,
              onRenamed: (value) => _renamePath(path, value, this.context),
              shortcuts: widget.shortcuts && !pathLocked,
              telemetry: widget.telemetry,
              hotReload: widget.hotReload,
              simulatePath: widget.simulatePath,
              embedded: true,
              isActive: isActive,
              onPathChanged: () => _onPathEdited(path),
            ));
      case WorkspaceTabKind.auto:
        final auto = tab.item as PathPlannerAuto;
        return _lockGuard(
            locked: _isAutoLocked(auto.name),
            onUnlock: () => _toggleAutoLock(auto.name),
            editor: AutoEditorPage(
              prefs: widget.prefs,
              auto: auto,
              allPaths: _paths,
              allChoreoPaths: _choreoPaths,
              undoStack: tab.undoStack,
              allPathNames: auto.choreoAuto
                  ? _choreoPaths.map((e) => e.name).toList()
                  : _paths.map((e) => e.name).toList(),
              fieldImage: widget.fieldImage,
              onRenamed: (value) =>
                  _renameAuto(_autos.indexOf(auto), value, this.context),
              shortcuts: widget.shortcuts && !_isAutoLocked(auto.name),
              telemetry: widget.telemetry,
              hotReload: widget.hotReload,
              embedded: true,
              isActive: isActive,
              onEditPath: _openPathByName,
            ));
      case WorkspaceTabKind.choreoPath:
        return ChoreoPathEditorPage(
          prefs: widget.prefs,
          path: tab.item as ChoreoPath,
          fieldImage: widget.fieldImage,
          undoStack: tab.undoStack,
          shortcuts: widget.shortcuts,
          simulatePath: widget.simulatePath,
          embedded: true,
          isActive: isActive,
        );
    }
  }

  String _projectName() {
    // .../<project>/src/main/deploy/pathplanner or .../<project>/deploy/pathplanner
    final parts = widget.pathplannerDirectory.path
        .split(RegExp(r'[\\/]'))
        .where((p) => p.isNotEmpty)
        .toList();
    final deployIdx = parts.lastIndexOf('deploy');
    if (deployIdx > 0) {
      if (deployIdx >= 3 &&
          parts[deployIdx - 1] == 'main' &&
          parts[deployIdx - 2] == 'src') {
        return parts[deployIdx - 3];
      }
      return parts[deployIdx - 1];
    }
    return parts.isEmpty ? 'Project' : parts.last;
  }

  void _showManagementDialog() {
    showDialog(
      context: this.context,
      builder: (BuildContext context) => ManagementDialog(
        eventUsage: countEventUsage(_paths, _autos),
        linkedUsage: countLinkedUsage(_paths),
        onEventRenamed: (String oldName, String newName) {
          setState(() {
            for (PathPlannerPath path in _paths) {
              for (EventMarker m in path.eventMarkers) {
                if (m.command != null) {
                  _replaceNamedCommand(oldName, newName, m.command!);
                }
                if (m.name == oldName) {
                  m.name = newName;
                }
              }
              path.generateAndSavePath();
            }

            for (PathPlannerAuto auto in _autos) {
              for (Command cmd in auto.sequence.commands) {
                _replaceNamedCommand(oldName, newName, cmd);
              }
              auto.saveFile();
            }
          });
        },
        onEventDeleted: (String name) {
          setState(() {
            for (PathPlannerPath path in _paths) {
              for (EventMarker m in path.eventMarkers) {
                if (m.command != null) {
                  _replaceNamedCommand(name, null, m.command!);
                }
                if (m.name == name) {
                  m.name = '';
                }
              }
              path.generateAndSavePath();
            }

            for (PathPlannerAuto auto in _autos) {
              for (Command cmd in auto.sequence.commands) {
                _replaceNamedCommand(name, null, cmd);
              }
              auto.saveFile();
            }
          });
        },
        onLinkedRenamed: (String oldName, String newName) {
          setState(() {
            Pose2d? pose = Waypoint.linked.remove(oldName);

            if (pose != null) {
              Waypoint.linked[newName] = pose;

              for (PathPlannerPath path in _paths) {
                bool changed = false;

                for (Waypoint w in path.waypoints) {
                  if (w.linkedName == oldName) {
                    w.linkedName = newName;
                    changed = true;
                  }
                }

                if (changed) {
                  path.generateAndSavePath();
                }
              }
            }
          });
        },
        onLinkedDeleted: (String name) {
          setState(() {
            Waypoint.linked.remove(name);

            for (PathPlannerPath path in _paths) {
              bool changed = false;

              for (Waypoint w in path.waypoints) {
                if (w.linkedName == name) {
                  w.linkedName = null;
                  changed = true;
                }
              }

              if (changed) {
                path.generateAndSavePath();
              }
            }
          });
        },
      ),
    );
  }

  String? _onNewFolder(bool isPaths, String name) {
    final folders = isPaths ? _pathFolders : _autoFolders;
    if (folders.contains(name)) {
      return 'A folder named "$name" already exists';
    }
    setState(() {
      folders.add(name);
      isPaths ? _sortPaths(_pathSortValue) : _sortAutos(_autoSortValue);
    });
    widget.prefs.setStringList(
        isPaths ? PrefsKeys.pathFolders : PrefsKeys.autoFolders, folders);
    widget.onFoldersChanged?.call();
    return null;
  }

  String? _onRenameFolder(bool isPaths, String oldName, String newName) {
    final folders = isPaths ? _pathFolders : _autoFolders;
    if (folders.contains(newName)) {
      return 'A folder named "$newName" already exists';
    }
    setState(() {
      if (isPaths) {
        for (final path in _paths) {
          if (path.folder == oldName) {
            path.folder = newName;
            path.generateAndSavePath();
          }
        }
      } else {
        for (final auto in _autos) {
          if (auto.folder == oldName) {
            auto.folder = newName;
            auto.saveFile();
          }
        }
      }
      folders[folders.indexOf(oldName)] = newName;
    });
    widget.prefs.setStringList(
        isPaths ? PrefsKeys.pathFolders : PrefsKeys.autoFolders, folders);
    widget.onFoldersChanged?.call();
    return null;
  }

  /// Deleting a folder keeps what is inside it: the items move back to the main list
  void _onDeleteFolder(bool isPaths, String name) {
    final folders = isPaths ? _pathFolders : _autoFolders;
    setState(() {
      if (isPaths) {
        for (final path in _paths) {
          if (path.folder == name) {
            path.folder = null;
            path.generateAndSavePath();
          }
        }
      } else {
        for (final auto in _autos) {
          if (auto.folder == name) {
            auto.folder = null;
            auto.saveFile();
          }
        }
      }
      folders.remove(name);
    });
    widget.prefs.setStringList(
        isPaths ? PrefsKeys.pathFolders : PrefsKeys.autoFolders, folders);
    widget.onFoldersChanged?.call();
  }

  void _onMoveToFolder(Object item, String? folder) {
    setState(() {
      if (item is PathPlannerPath) {
        item.folder = folder;
        item.generateAndSavePath();
      } else if (item is PathPlannerAuto) {
        item.folder = folder;
        item.saveFile();
      }
    });
  }

  num get _fieldHeight => widget.fieldImage.getFieldSizeMeters().height;

  PathPlannerPath _addMirroredPath(PathPlannerPath path) {
    final name = mirroredName(path.name, _paths.map((p) => p.name).toSet());
    final copy = path.mirrored(name, _fieldHeight);
    copy.generateAndSavePath();
    _paths.add(copy);
    return copy;
  }

  void _mirrorPath(PathPlannerPath path) {
    late PathPlannerPath copy;
    setState(() {
      copy = _addMirroredPath(path);
      _sortPaths(_pathSortValue);
    });
    _showMirrorMessage('Created "${copy.name}"');
  }

  /// Makes a mirrored copy of an auto, including mirrored copies of the paths it uses
  void _mirrorAuto(PathPlannerAuto auto) {
    final renames = <String, String>{};
    int missing = 0;
    late PathPlannerAuto copy;

    setState(() {
      for (final name in auto.getAllPathNames().toSet()) {
        final path = _paths.firstWhereOrNull((p) => p.name == name);
        if (path == null) {
          missing++;
          continue;
        }
        renames[name] = _addMirroredPath(path).name;
      }

      copy = auto.duplicate(
          mirroredName(auto.name, _autos.map((a) => a.name).toSet()));
      copy.replacePathNames(renames);
      copy.saveFile();
      _autos.add(copy);
      _sortPaths(_pathSortValue);
      _sortAutos(_autoSortValue);
    });

    _showMirrorMessage(
        'Created "${copy.name}" with ${renames.length} mirrored path${renames.length == 1 ? '' : 's'}${missing > 0 ? ' ($missing path${missing == 1 ? '' : 's'} not found)' : ''}');
  }

  void _showMirrorMessage(String text) {
    ScaffoldMessenger.of(this.context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  void _renamePath(PathPlannerPath path, String newName, BuildContext context) {
    List<String> pathNames = [];
    for (PathPlannerPath p in _paths) {
      pathNames.add(p.name);
    }

    if (pathNames.contains(newName)) {
      showDialog(
          context: context,
          builder: (BuildContext context) {
            ColorScheme colorScheme = Theme.of(context).colorScheme;
            return AlertDialog(
              backgroundColor: colorScheme.surface,
              surfaceTintColor: colorScheme.surfaceTint,
              title: const Text('Unable to Rename'),
              content: Text('The file "$newName.path" already exists'),
              actions: [
                TextButton(
                  onPressed: Navigator.of(context).pop,
                  child: const Text('OK'),
                ),
              ],
            );
          });
    } else {
      String oldName = path.name;
      setState(() {
        path.renamePath(newName);
        for (PathPlannerAuto auto in _autos) {
          // Choreo autos refer to Choreo paths, which may share this name
          if (!auto.choreoAuto) {
            auto.updatePathName(oldName, newName);
          }
        }
        _sortPaths(_pathSortValue);
      });
    }
  }

  Widget _buildAutoCard(int i, BuildContext context) {
    String? warningMessage;

    if (_autos[i].hasEmptyPathCommands()) {
      warningMessage =
          'Contains a FollowPathCommand that does not have a path selected';
    } else if (_autos[i].hasEmptyNamedCommand()) {
      warningMessage =
          'Contains a NamedCommand that does not have a command selected';
    }

    final autoCard = ProjectItemCard(
      name: _autos[i].name,
      compact: _autosCompact,
      fieldImage: widget.fieldImage,
      choreoItem: _autos[i].choreoAuto,
      paths: _autos[i].choreoAuto
          ? [
              for (ChoreoPath path
                  in _getChoreoPathsFromNames(_autos[i].getAllPathNames()))
                path.pathPositions,
            ]
          : [
              for (PathPlannerPath path
                  in _getPathsFromNames(_autos[i].getAllPathNames()))
                path.pathPositions,
            ],
      onDuplicated: () {
        List<String> autoNames = [];
        for (PathPlannerAuto auto in _autos) {
          autoNames.add(auto.name);
        }
        String autoName = 'Copy of ${_autos[i].name}';
        while (autoNames.contains(autoName)) {
          autoName = 'Copy of $autoName';
        }

        setState(() {
          final copy = _autos[i].duplicate(autoName);
          copy.saveFile();
          _autos.add(copy);
          _sortAutos(_autoSortValue);
        });
      },
      onMirrored: _autos[i].choreoAuto ? null : () => _mirrorAuto(_autos[i]),
      onDeleted: () {
        _autos[i].delete();
        setState(() {
          _autos.removeAt(i);
        });
      },
      onRenamed: (value) => _renameAuto(i, value, context),
      onOpened: () => _openTab(WorkspaceTabKind.auto, _autos[i]),
      locked: _isAutoLocked(_autos[i].name),
      onLockToggled: () => _toggleAutoLock(_autos[i].name),
      warningMessage: warningMessage,
    );

    return LayoutBuilder(builder: (context, constraints) {
      return Draggable<PathPlannerAuto>(
        data: _autos[i],
        feedback: SizedBox(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: Opacity(
            opacity: 0.8,
            child: autoCard,
          ),
        ),
        childWhenDragging: Container(),
        child: autoCard,
      );
    });
  }

  List<PathPlannerPath> _getPathsFromNames(List<String> names) {
    List<PathPlannerPath> paths = [];
    for (String name in names) {
      List<PathPlannerPath> matched =
          _paths.where((path) => path.name == name).toList();
      if (matched.isNotEmpty) {
        paths.add(matched[0]);
      }
    }
    return paths;
  }

  List<ChoreoPath> _getChoreoPathsFromNames(List<String> names) {
    List<ChoreoPath> paths = [];
    for (String name in names) {
      List<ChoreoPath> matched =
          _choreoPaths.where((path) => path.name == name).toList();
      if (matched.isNotEmpty) {
        paths.add(matched[0]);
      }
    }
    return paths;
  }

  void _renameAuto(int autoIdx, String newName, BuildContext context) {
    List<String> autoNames = [];
    for (PathPlannerAuto auto in _autos) {
      autoNames.add(auto.name);
    }

    if (autoNames.contains(newName)) {
      showDialog(
          context: context,
          builder: (BuildContext context) {
            ColorScheme colorScheme = Theme.of(context).colorScheme;
            return AlertDialog(
              backgroundColor: colorScheme.surface,
              surfaceTintColor: colorScheme.surfaceTint,
              title: const Text('Unable to Rename'),
              content: Text('The file "$newName.auto" already exists'),
              actions: [
                TextButton(
                  onPressed: Navigator.of(context).pop,
                  child: const Text('OK'),
                ),
              ],
            );
          });
    } else {
      setState(() {
        _autos[autoIdx].rename(newName);
        _sortAutos(_autoSortValue);
      });
    }
  }

  void _sortPaths(String sortOption) {
    // Get the latest sort option from shared preferences
    String latestSortOption =
        widget.prefs.getString(PrefsKeys.pathSortOption) ??
            Defaults.pathSortOption;

    switch (latestSortOption) {
      case 'recent':
        _paths.sort((a, b) => b.lastModified.compareTo(a.lastModified));
        _pathFolders.sort((a, b) => a.compareTo(b));
        break;
      case 'nameDesc':
        _paths.sort((a, b) => b.name.compareTo(a.name));
        _pathFolders.sort((a, b) => b.compareTo(a));
        break;
      case 'nameAsc':
        _paths.sort((a, b) => a.name.compareTo(b.name));
        _pathFolders.sort((a, b) => a.compareTo(b));
        break;
      default:
        throw FormatException('Invalid sort value', sortOption);
    }
  }

  void _sortAutos(String sortOption) {
    switch (sortOption) {
      case 'recent':
        _autos.sort((a, b) => b.lastModified.compareTo(a.lastModified));
        _autoFolders.sort((a, b) => a.compareTo(b));
        break;
      case 'nameDesc':
        _autos.sort((a, b) => b.name.compareTo(a.name));
        _autoFolders.sort((a, b) => b.compareTo(a));
        break;
      case 'nameAsc':
        _autos.sort((a, b) => a.name.compareTo(b.name));
        _autoFolders.sort((a, b) => a.compareTo(b));
        break;
      default:
        throw FormatException('Invalid sort value', sortOption);
    }
  }

  PathConstraints _getDefaultConstraints() {
    return PathConstraints(
      maxVelocityMPS: widget.prefs.getDouble(PrefsKeys.defaultMaxVel) ??
          Defaults.defaultMaxVel,
      maxAccelerationMPSSq: widget.prefs.getDouble(PrefsKeys.defaultMaxAccel) ??
          Defaults.defaultMaxAccel,
      maxAngularVelocityDeg:
          widget.prefs.getDouble(PrefsKeys.defaultMaxAngVel) ??
              Defaults.defaultMaxAngVel,
      maxAngularAccelerationDeg:
          widget.prefs.getDouble(PrefsKeys.defaultMaxAngAccel) ??
              Defaults.defaultMaxAngAccel,
      nominalVoltage: widget.prefs.getDouble(PrefsKeys.defaultNominalVoltage) ??
          Defaults.defaultNominalVoltage,
    );
  }
}
