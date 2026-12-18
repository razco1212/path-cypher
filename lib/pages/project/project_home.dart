import 'package:flutter/material.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/path/choreo_path.dart';
import 'package:pathplanner/path/pathplanner_path.dart';

/// The start page of a project: create things, search, and jump back into your work.
class ProjectHome extends StatefulWidget {
  final String projectName;
  final List<String> unreadableFiles;
  final List<PathPlannerPath> paths;
  final List<String> pathFolders;
  final List<PathPlannerAuto> autos;
  final List<String> autoFolders;
  final List<ChoreoPath> choreoPaths;

  final Widget Function(PathPlannerPath path) buildPathCard;
  final Widget Function(PathPlannerAuto auto) buildAutoCard;
  final Widget Function(ChoreoPath path) buildChoreoCard;

  final bool compact;
  final String sort;
  final ValueChanged<bool> onCompactChanged;
  final ValueChanged<String> onSortChanged;

  final void Function(String? folder) onNewPath;
  final void Function(String? folder, bool choreo) onNewAuto;

  /// Returns an error message if the folder could not be created
  final String? Function(bool isPaths, String name) onNewFolder;
  final String? Function(bool isPaths, String oldName, String newName)
      onRenameFolder;
  final void Function(bool isPaths, String name) onDeleteFolder;
  final void Function(Object item, String? folder) onMoveToFolder;
  final VoidCallback onManage;

  const ProjectHome({
    super.key,
    required this.projectName,
    this.unreadableFiles = const [],
    required this.paths,
    required this.pathFolders,
    required this.autos,
    required this.autoFolders,
    required this.choreoPaths,
    required this.buildPathCard,
    required this.buildAutoCard,
    required this.buildChoreoCard,
    required this.compact,
    required this.sort,
    required this.onCompactChanged,
    required this.onSortChanged,
    required this.onNewPath,
    required this.onNewAuto,
    required this.onNewFolder,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onMoveToFolder,
    required this.onManage,
  });

  @override
  State<ProjectHome> createState() => _ProjectHomeState();
}

class _ProjectHomeState extends State<ProjectHome> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _pathFolder;
  String? _autoFolder;

  /// Which list is showing: 0 = paths, 1 = autos, 2 = Choreo paths
  int _view = 0;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(String name) =>
      _query.isEmpty || name.toLowerCase().contains(_query.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // A folder that was deleted or renamed elsewhere no longer filters
    if (_pathFolder != null && !widget.pathFolders.contains(_pathFolder)) {
      _pathFolder = null;
    }
    if (_autoFolder != null && !widget.autoFolders.contains(_autoFolder)) {
      _autoFolder = null;
    }

    final searching = _query.isNotEmpty;
    // Choreo only shows up when the project has Choreo paths
    final view = (_view == 2 && widget.choreoPaths.isEmpty) ? 0 : _view;

    final shownPaths = widget.paths
        .where((p) =>
            _matches(p.name) &&
            (searching || _pathFolder == null || p.folder == _pathFolder))
        .toList();
    final shownAutos = widget.autos
        .where((a) =>
            _matches(a.name) &&
            (searching || _autoFolder == null || a.folder == _autoFolder))
        .toList();
    final shownChoreo =
        widget.choreoPaths.where((c) => _matches(c.name)).toList();

    // Only worth showing when there is enough to scroll through
    final recent = (widget.paths.length + widget.autos.length > 6)
        ? _recentItems()
        : <Object>[];

    return Container(
      color: colorScheme.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 40),
        children: [
          _buildHeader(colorScheme),
          if (widget.unreadableFiles.isNotEmpty)
            _buildUnreadableWarning(colorScheme),
          const SizedBox(height: 20),
          _buildQuickActions(colorScheme),
          const SizedBox(height: 24),
          _buildToolbar(colorScheme),
          const SizedBox(height: 8),
          if (!searching && recent.isNotEmpty) ...[
            _sectionTitle('Continue where you left off', Icons.history_rounded),
            SizedBox(
              height: widget.compact ? 96 : 190,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final item in recent)
                    SizedBox(
                      width: widget.compact ? 260 : 280,
                      child: item is PathPlannerPath
                          ? widget.buildPathCard(item)
                          : widget.buildAutoCard(item as PathPlannerAuto),
                    ),
                ],
              ),
            ),
          ],
          if (view == 0) ...[
            _sectionTitle('Paths', Icons.route_rounded,
                count: shownPaths.length,
                action: TextButton.icon(
                  onPressed: () => widget.onNewPath(_pathFolder),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('New path'),
                )),
            if (!searching)
              _buildFolderChips(
                isPaths: true,
                folders: widget.pathFolders,
                selected: _pathFolder,
                onSelected: (f) => setState(() => _pathFolder = f),
              ),
            _buildGrid(
              [for (final p in shownPaths) widget.buildPathCard(p)],
              emptyText: searching
                  ? 'No paths match "$_query"'
                  : 'No paths here yet. Use "New path" to make one.',
            ),
          ] else if (view == 1) ...[
            _sectionTitle('Autos', Icons.smart_toy_rounded,
                count: shownAutos.length,
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.choreoPaths.isNotEmpty)
                      TextButton(
                        onPressed: () => widget.onNewAuto(_autoFolder, true),
                        child: const Text('New Choreo auto'),
                      ),
                    TextButton.icon(
                      onPressed: () => widget.onNewAuto(_autoFolder, false),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New auto'),
                    ),
                  ],
                )),
            if (!searching)
              _buildFolderChips(
                isPaths: false,
                folders: widget.autoFolders,
                selected: _autoFolder,
                onSelected: (f) => setState(() => _autoFolder = f),
              ),
            _buildGrid(
              [for (final a in shownAutos) widget.buildAutoCard(a)],
              emptyText: searching
                  ? 'No autos match "$_query"'
                  : 'No autos here yet. Use "New auto" to make one.',
            ),
          ] else ...[
            _sectionTitle('Choreo paths', Icons.timeline_rounded,
                count: shownChoreo.length),
            _buildGrid([for (final c in shownChoreo) widget.buildChoreoCard(c)],
                emptyText: 'No Choreo paths match "$_query"'),
          ],
        ],
      ),
    );
  }

  /// The most recently edited paths and autos, newest first
  List<Object> _recentItems() {
    final all = <MapEntry<DateTime, Object>>[
      for (final p in widget.paths) MapEntry(p.lastModified, p),
      for (final a in widget.autos) MapEntry(a.lastModified, a),
    ]..sort((a, b) => b.key.compareTo(a.key));
    return all.take(4).map((e) => e.value).toList();
  }

  Widget _buildHeader(ColorScheme colorScheme) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.projectName,
                style: const TextStyle(
                    fontSize: 30, fontWeight: FontWeight.w700, height: 1.1),
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                '${widget.paths.length} paths  ·  ${widget.autos.length} autos',
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        OutlinedButton.icon(
          onPressed: widget.onManage,
          icon: const Icon(Icons.edit_note_rounded),
          label: const Text('Events & links'),
        ),
      ],
    );
  }

  /// Files that could not be read are hidden from the lists but would still be deployed
  /// to the robot, where an invalid file can stop the robot code from starting.
  Widget _buildUnreadableWarning(ColorScheme colorScheme) {
    final files = widget.unreadableFiles;
    return Container(
      key: const ValueKey('unreadable-warning'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.error.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: colorScheme.error),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${files.length} file${files.length == 1 ? '' : 's'} could not be read: '
              '${files.join(', ')}. They are hidden here but still get deployed to the '
              'robot, which can stop the robot code from starting. Fix or delete them.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActions(ColorScheme colorScheme) {
    Widget action(IconData icon, String title, String subtitle,
        VoidCallback onTap, Color color) {
      return Expanded(
        child: Material(
          color: color.withAlpha(28),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: color.withAlpha(50),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: color),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                        Text(subtitle,
                            style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        action(
            Icons.route_rounded,
            'New path',
            'A route for the robot to drive',
            () => widget.onNewPath(_pathFolder),
            colorScheme.primary),
        const SizedBox(width: 14),
        action(
            Icons.smart_toy_rounded,
            'New auto',
            'Paths and commands in order',
            () => widget.onNewAuto(_autoFolder, false),
            colorScheme.tertiary),
        const SizedBox(width: 14),
        action(
            Icons.create_new_folder_rounded,
            'New folder',
            'Keep paths and autos organized',
            _askNewFolder,
            colorScheme.secondary),
      ],
    );
  }

  Widget _buildToolbar(ColorScheme colorScheme) {
    return Row(
      children: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: 0,
              icon: const Icon(Icons.route_rounded),
              label: Text('Paths (${widget.paths.length})'),
            ),
            ButtonSegment(
              value: 1,
              icon: const Icon(Icons.smart_toy_rounded),
              label: Text('Autos (${widget.autos.length})'),
            ),
            if (widget.choreoPaths.isNotEmpty)
              ButtonSegment(
                value: 2,
                icon: const Icon(Icons.timeline_rounded),
                label: Text('Choreo (${widget.choreoPaths.length})'),
              ),
          ],
          selected: {(_view == 2 && widget.choreoPaths.isEmpty) ? 0 : _view},
          onSelectionChanged: (s) => setState(() => _view = s.first),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 44,
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: _view == 1
                    ? 'Search autos'
                    : _view == 2
                        ? 'Search Choreo paths'
                        : 'Search paths',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Clear search',
                        onPressed: () => setState(() {
                          _query = '';
                          _searchController.clear();
                        }),
                      ),
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        PopupMenuButton<String>(
          tooltip: 'Sort',
          initialValue: widget.sort,
          onSelected: widget.onSortChanged,
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'recent', child: Text('Recently edited')),
            PopupMenuItem(value: 'nameAsc', child: Text('Name A to Z')),
            PopupMenuItem(value: 'nameDesc', child: Text('Name Z to A')),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                const Icon(Icons.sort_rounded),
                const SizedBox(width: 6),
                Text(widget.sort == 'recent'
                    ? 'Recent'
                    : widget.sort == 'nameAsc'
                        ? 'A–Z'
                        : 'Z–A'),
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
                value: false,
                icon: Icon(Icons.grid_view_rounded),
                tooltip: 'Large cards'),
            ButtonSegment(
                value: true,
                icon: Icon(Icons.view_list_rounded),
                tooltip: 'Compact cards'),
          ],
          selected: {widget.compact},
          onSelectionChanged: (s) => widget.onCompactChanged(s.first),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title, IconData icon,
      {int? count, Widget? action}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colorScheme.primary),
          const SizedBox(width: 8),
          Text(title,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          if (count != null) ...[
            const SizedBox(width: 8),
            Text('$count',
                style: TextStyle(color: colorScheme.onSurfaceVariant)),
          ],
          const Spacer(),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _buildFolderChips({
    required bool isPaths,
    required List<String> folders,
    required String? selected,
    required ValueChanged<String?> onSelected,
  }) {
    if (folders.isEmpty) return const SizedBox(height: 4);

    Widget chip(String? folder, String label, IconData icon) {
      final isSelected = selected == folder;
      return DragTarget<Object>(
        onWillAcceptWithDetails: (d) =>
            d.data is PathPlannerPath && isPaths ||
            d.data is PathPlannerAuto && !isPaths,
        onAcceptWithDetails: (d) => widget.onMoveToFolder(d.data, folder),
        builder: (context, candidates, rejected) => ChoiceChip(
          avatar: Icon(icon, size: 18),
          label: Text(label),
          selected: isSelected || candidates.isNotEmpty,
          onSelected: (_) => onSelected(folder),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          chip(null, 'All', Icons.apps_rounded),
          for (final f in folders) chip(f, f, Icons.folder_rounded),
          if (selected != null) ...[
            TextButton.icon(
              onPressed: () => _askRenameFolder(isPaths, selected),
              icon: const Icon(Icons.edit_rounded, size: 16),
              label: const Text('Rename folder'),
            ),
            TextButton.icon(
              onPressed: () => _askDeleteFolder(isPaths, selected),
              icon: Icon(Icons.delete_outline_rounded,
                  size: 16, color: Theme.of(context).colorScheme.error),
              label: Text('Delete folder',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGrid(List<Widget> cards, {required String emptyText}) {
    if (cards.isEmpty) {
      if (emptyText.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(
          emptyText,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }

    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: widget.compact ? 360 : 300,
        childAspectRatio: widget.compact ? 2.6 : 1.5,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      children: cards,
    );
  }

  Future<String?> _askName(String title, String hint, String initial) {
    final controller = TextEditingController(text: initial);
    String? error;
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(hintText: hint, errorText: error),
            onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _askNewFolder() async {
    // A folder belongs to either paths or autos, so ask which
    final isPaths = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('New folder for…'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Row(children: [
              Icon(Icons.route_rounded),
              SizedBox(width: 12),
              Text('Paths'),
            ]),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Row(children: [
              Icon(Icons.smart_toy_rounded),
              SizedBox(width: 12),
              Text('Autos'),
            ]),
          ),
        ],
      ),
    );
    if (isPaths == null || !mounted) return;

    final name = await _askName(
        isPaths ? 'New path folder' : 'New auto folder', 'Folder name', '');
    if (name == null || name.isEmpty || !mounted) return;

    final error = widget.onNewFolder(isPaths, name);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _askRenameFolder(bool isPaths, String folder) async {
    final name = await _askName('Rename folder', 'Folder name', folder);
    if (name == null || name.isEmpty || name == folder || !mounted) return;

    final error = widget.onRenameFolder(isPaths, folder, name);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    } else {
      setState(() {
        if (isPaths) {
          _pathFolder = name;
        } else {
          _autoFolder = name;
        }
      });
    }
  }

  Future<void> _askDeleteFolder(bool isPaths, String folder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "$folder"?'),
        content: Text(
            'The ${isPaths ? 'paths' : 'autos'} inside are kept and move to the main list.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete folder'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.onDeleteFolder(isPaths, folder);
    }
  }
}
