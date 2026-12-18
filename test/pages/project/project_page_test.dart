import 'dart:convert';
import 'dart:io';

import 'package:file/memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/commands/command_groups.dart';
import 'package:pathplanner/commands/named_command.dart';
import 'package:pathplanner/commands/path_command.dart';
import 'package:pathplanner/pages/choreo_path_editor_page.dart';
import 'package:pathplanner/pages/project/project_item_card.dart';
import 'package:pathplanner/pages/project/project_explorer.dart';
import 'package:pathplanner/pages/project/project_page.dart';
import 'package:pathplanner/pages/project/workspace_tabs.dart';
import 'package:pathplanner/path/event_marker.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/path/waypoint.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/custom_appbar.dart';
import 'package:pathplanner/widgets/editor/split_auto_editor.dart';
import 'package:pathplanner/widgets/editor/split_path_editor.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';

import '../../test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late MemoryFileSystem fs;
  final String deployPath = Platform.isWindows ? 'C:\\deploy' : '/deploy';

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      PrefsKeys.projectLeftWeight: 0.5,
      PrefsKeys.pathFolders: ['p'],
      PrefsKeys.autoFolders: ['a'],
      // Most tests look at the overview only, so keep the explorer out of the way
      PrefsKeys.explorerVisible: false,
    });
    prefs = await SharedPreferences.getInstance();
    fs = MemoryFileSystem(
        style: Platform.isWindows
            ? FileSystemStyle.windows
            : FileSystemStyle.posix);
  });

  testWidgets('initially loading', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(ProjectItemCard), findsNothing);
  });

  testWidgets('loads empty project', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(ProjectItemCard), findsOneWidget);
    expect(
        find.widgetWithText(ProjectItemCard, 'Example Path'), findsOneWidget);
  });

  testWidgets('loads populated project', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    PathPlannerPath path1 = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
      name: 'path1',
    );
    PathPlannerPath path2 = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
      name: 'path2',
    );
    PathPlannerAuto auto1 = PathPlannerAuto(
      name: 'auto1',
      sequence: SequentialCommandGroup(
        commands: [
          PathCommand(pathName: 'path1'),
          PathCommand(pathName: 'path2'),
        ],
      ),
      resetOdom: true,
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      folder: null,
      choreoAuto: false,
    );

    await fs
        .file(join(deployPath, 'paths', 'path1.path'))
        .writeAsString(jsonEncode(path1.toJson()));
    await fs
        .file(join(deployPath, 'paths', 'path2.path'))
        .writeAsString(jsonEncode(path2.toJson()));
    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(ProjectItemCard), findsNWidgets(2));
    expect(find.widgetWithText(ProjectItemCard, 'path1'), findsOneWidget);
    expect(find.widgetWithText(ProjectItemCard, 'path2'), findsOneWidget);
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(find.byType(ProjectItemCard), findsNWidgets(1));
    expect(find.widgetWithText(ProjectItemCard, 'auto1'), findsOneWidget);
  });

  testWidgets('loads populated project w/ bad file contents',
      (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    PathPlannerPath path1 = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
      name: 'path1',
    );
    PathPlannerAuto auto1 = PathPlannerAuto(
      name: 'auto1',
      sequence: SequentialCommandGroup(
        commands: [
          PathCommand(pathName: 'path1'),
          PathCommand(pathName: 'path2'),
        ],
      ),
      resetOdom: true,
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      folder: null,
      choreoAuto: false,
    );

    await fs
        .file(join(deployPath, 'paths', 'path1.path'))
        .writeAsString(jsonEncode(path1.toJson()));
    await fs
        .file(join(deployPath, 'paths', 'path2.path'))
        .writeAsString('{{invalid json..[]}.');
    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));
    await fs
        .file(join(deployPath, 'autos', 'auto2.auto'))
        .writeAsString('{{invalid json..[]}.');

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(ProjectItemCard), findsNWidgets(1));
    expect(find.widgetWithText(ProjectItemCard, 'path1'), findsOneWidget);
    expect(find.widgetWithText(ProjectItemCard, 'path2'), findsNothing);
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(find.widgetWithText(ProjectItemCard, 'auto1'), findsOneWidget);
    expect(find.widgetWithText(ProjectItemCard, 'auto2'), findsNothing);
  });

  testWidgets('add new path', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));
    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final addButton = find.text('New path').first;
    expect(addButton, findsOneWidget);
    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    expect(find.text('New Path'), findsWidgets);
  });

  testWidgets('add new auto', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));
    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    final addButton = find.text('New auto').first;
    expect(addButton, findsOneWidget);
    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    expect(find.text('New Auto'), findsWidgets);
  });

  testWidgets('add new path button', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final addButton = find.text('New path').first;

    expect(addButton, findsOneWidget);

    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    expect(find.byType(WorkspaceTabBar), findsOneWidget);
    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    expect(find.byType(ProjectItemCard), findsNWidgets(2));
    expect(find.widgetWithText(ProjectItemCard, 'New Path'), findsOneWidget);

    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    expect(find.byType(ProjectItemCard), findsNWidgets(3));
    expect(
        find.widgetWithText(ProjectItemCard, 'New New Path'), findsOneWidget);
  });

  testWidgets('add new auto button w/ choreo', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'choreo')).create(recursive: true);
    await fs
        .file(join(deployPath, 'choreo', 'test.traj'))
        .writeAsString(jsonEncode({
          'trajectory': {
            'samples': [
              {
                't': 0.0,
                'x': 0.0,
                'y': 0.0,
                'heading': 0.0,
                'vx': 0.0,
                'vy': 0.0,
                'omega': 0.0,
              },
              {
                't': 0.5,
                'x': 0.0,
                'y': 0.0,
                'heading': 0.0,
                'vx': 0.0,
                'vy': 0.0,
                'omega': 0.0,
              },
              {
                't': 1.0,
                'x': 0.0,
                'y': 0.0,
                'heading': 0.0,
                'vx': 0.0,
                'vy': 0.0,
                'omega': 0.0,
              },
            ],
            'splits': [1],
          },
        }));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    final choreoButton = find.text('New Choreo auto');
    expect(choreoButton, findsOneWidget);

    await widgetTester.tap(choreoButton);
    await widgetTester.pumpAndSettle();

    // The new Choreo auto opens straight away in its own tab
    expect(find.byType(WorkspaceTabBar), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });

  testWidgets('add new auto button', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    final addButton = find.text('New auto').first;

    expect(addButton, findsOneWidget);

    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    expect(find.byType(WorkspaceTabBar), findsOneWidget);
    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(find.widgetWithText(ProjectItemCard, 'New Auto'), findsOneWidget);

    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(
        find.widgetWithText(ProjectItemCard, 'New New Auto'), findsOneWidget);
  });

  testWidgets('add new auto button', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    final addButton = find.text('New auto').first;

    expect(addButton, findsOneWidget);

    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    expect(find.byType(WorkspaceTabBar), findsOneWidget);
    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(find.widgetWithText(ProjectItemCard, 'New Auto'), findsOneWidget);

    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(
        find.widgetWithText(ProjectItemCard, 'New New Auto'), findsOneWidget);
  });

  testWidgets('duplicate path', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final menuButton = find.descendant(
        of: find.widgetWithText(ProjectItemCard, 'Example Path'),
        matching: find.byTooltip('Duplicate'));

    expect(menuButton, findsOneWidget);

    await widgetTester.tap(menuButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ProjectItemCard, 'Copy of Example Path'),
        findsOneWidget);

    await widgetTester.tap(menuButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ProjectItemCard, 'Copy of Copy of Example Path'),
        findsOneWidget);
  });

  testWidgets('duplicate auto', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'autos')).create(recursive: true);
    PathPlannerAuto auto1 = PathPlannerAuto(
      name: 'auto1',
      sequence: SequentialCommandGroup(
        commands: [
          PathCommand(pathName: 'path1'),
          PathCommand(pathName: 'path2'),
        ],
      ),
      resetOdom: true,
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      folder: null,
      choreoAuto: false,
    );

    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    final menuButton = find.descendant(
        of: find.widgetWithText(ProjectItemCard, 'auto1'),
        matching: find.byTooltip('Duplicate'));

    expect(menuButton, findsOneWidget);

    await widgetTester.tap(menuButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.pumpAndSettle();

    expect(
        find.widgetWithText(ProjectItemCard, 'Copy of auto1'), findsOneWidget);

    await widgetTester.tap(menuButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ProjectItemCard, 'Copy of Copy of auto1'),
        findsOneWidget);
  });

  testWidgets('delete path', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final menuButton = find.descendant(
        of: find.widgetWithText(ProjectItemCard, 'Example Path'),
        matching: find.byTooltip('Delete'));

    expect(menuButton, findsOneWidget);

    await widgetTester.tap(menuButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.pumpAndSettle();

    final confirmButton = find.text('DELETE');
    await widgetTester.tap(confirmButton);
    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ProjectItemCard, 'Example Path'), findsNothing);
  });

  testWidgets('delete auto', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'autos')).create(recursive: true);
    PathPlannerAuto auto1 = PathPlannerAuto(
      name: 'auto1',
      sequence: SequentialCommandGroup(
        commands: [
          PathCommand(pathName: 'path1'),
          PathCommand(pathName: 'path2'),
        ],
      ),
      resetOdom: true,
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      folder: null,
      choreoAuto: false,
    );

    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    final menuButton = find.descendant(
        of: find.widgetWithText(ProjectItemCard, 'auto1'),
        matching: find.byTooltip('Delete'));

    expect(menuButton, findsOneWidget);

    await widgetTester.tap(menuButton);
    await widgetTester.pumpAndSettle();

    await widgetTester.pumpAndSettle();

    final confirmButton = find.text('DELETE');
    await widgetTester.tap(confirmButton);
    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ProjectItemCard, 'auto1'), findsNothing);
  });

  testWidgets('rename path', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    PathPlannerPath path1 = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
      name: 'path1',
    );
    PathPlannerPath path2 = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
      name: 'path2',
    );
    PathPlannerAuto auto1 = PathPlannerAuto(
      name: 'auto1',
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      sequence: SequentialCommandGroup(
        commands: [
          PathCommand(pathName: 'path1'),
        ],
      ),
      resetOdom: true,
      folder: null,
      choreoAuto: false,
    );

    await fs
        .file(join(deployPath, 'paths', 'path1.path'))
        .writeAsString(jsonEncode(path1.toJson()));
    await fs
        .file(join(deployPath, 'paths', 'path2.path'))
        .writeAsString(jsonEncode(path2.toJson()));
    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    await widgetTester.enterText(find.text('path1'), 'path2');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    // expect failure to rename
    expect(find.byType(AlertDialog), findsOneWidget);

    await widgetTester.tap(find.text('OK'));
    await widgetTester.pumpAndSettle();

    await widgetTester.enterText(find.text('path1'), 'path3');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('path3'), findsOneWidget);
  });

  testWidgets(
      'renaming a path leaves Choreo autos with the same path name alone',
      (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    final path = PathPlannerPath.defaultPath(
        pathDir: join(deployPath, 'paths'), fs: fs, name: 'shared');
    await fs
        .file(join(deployPath, 'paths', 'shared.path'))
        .writeAsString(jsonEncode(path.toJson()));

    for (final choreo in [false, true]) {
      final auto = PathPlannerAuto(
        name: choreo ? 'choreoAuto' : 'ppAuto',
        autoDir: join(deployPath, 'autos'),
        fs: fs,
        sequence:
            SequentialCommandGroup(commands: [PathCommand(pathName: 'shared')]),
        resetOdom: true,
        folder: null,
        choreoAuto: choreo,
      );
      await fs
          .file(join(deployPath, 'autos', '${auto.name}.auto'))
          .writeAsString(jsonEncode(auto.toJson()));
    }

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    await widgetTester.enterText(find.text('shared'), 'renamed');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    final pp = fs.file(join(deployPath, 'autos', 'ppAuto.auto'));
    final ch = fs.file(join(deployPath, 'autos', 'choreoAuto.auto'));
    expect(pp.readAsStringSync(), contains('renamed'));
    expect(ch.readAsStringSync(), contains('shared'));
    expect(ch.readAsStringSync(), isNot(contains('renamed')));
  });

  testWidgets('rename auto', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    PathPlannerAuto auto1 = PathPlannerAuto.defaultAuto(
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      name: 'auto1',
    );
    PathPlannerAuto auto2 = PathPlannerAuto.defaultAuto(
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      name: 'auto2',
    );

    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));
    await fs
        .file(join(deployPath, 'autos', 'auto2.auto'))
        .writeAsString(jsonEncode(auto2.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    await widgetTester.enterText(find.text('auto1'), 'auto2');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    // expect failure to rename
    expect(find.byType(AlertDialog), findsOneWidget);

    await widgetTester.tap(find.text('OK'));
    await widgetTester.pumpAndSettle();

    await widgetTester.enterText(find.text('auto1'), 'auto3');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('auto3'), findsOneWidget);
  });

  testWidgets('open path', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);

    PathPlannerPath path1 = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
      name: 'path1',
    );

    await fs
        .file(join(deployPath, 'paths', 'path1.path'))
        .writeAsString(jsonEncode(path1.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'path1'));
    await widgetTester.pumpAndSettle();

    expect(find.byType(SplitPathEditor), findsOneWidget);

    // The editor opens in a tab, next to the always-present Project tab
    expect(find.byType(WorkspaceTabBar), findsOneWidget);

    final nameField = find.descendant(
        of: find.byType(EditorHeader), matching: find.text('path1'));
    expect(nameField, findsOneWidget);

    await widgetTester.enterText(nameField, 'path2');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    // The tab title follows the rename
    expect(
        find.descendant(
            of: find.byType(WorkspaceTabBar), matching: find.text('path2')),
        findsOneWidget);

    // Closing the tab goes back to the project overview
    await widgetTester.tap(find.byIcon(Icons.close_rounded));
    await widgetTester.pumpAndSettle();

    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.text('path2'), findsOneWidget);
  });

  testWidgets('open auto', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    PathPlannerAuto auto1 = PathPlannerAuto.defaultAuto(
      autoDir: join(deployPath, 'autos'),
      fs: fs,
      name: 'auto1',
    );

    await fs
        .file(join(deployPath, 'autos', 'auto1.auto'))
        .writeAsString(jsonEncode(auto1.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'auto1'));
    await widgetTester.pumpAndSettle();

    expect(find.byType(SplitAutoEditor), findsOneWidget);

    final nameField = find.descendant(
        of: find.byType(EditorHeader), matching: find.text('auto1'));
    expect(nameField, findsOneWidget);

    await widgetTester.enterText(nameField, 'auto2');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.byIcon(Icons.close_rounded));
    await widgetTester.pumpAndSettle();

    expect(find.byType(SplitAutoEditor), findsNothing);
    expect(find.text('auto2'), findsOneWidget);
  });

  Future<void> pumpTabProject(WidgetTester widgetTester,
      {bool autoUsesPathA = false}) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    for (final name in ['pathA', 'pathB']) {
      final path = PathPlannerPath.defaultPath(
          pathDir: join(deployPath, 'paths'), fs: fs, name: name);
      await fs
          .file(join(deployPath, 'paths', '$name.path'))
          .writeAsString(jsonEncode(path.toJson()));
    }
    final auto = PathPlannerAuto.defaultAuto(
        autoDir: join(deployPath, 'autos'), fs: fs, name: 'autoA');
    if (autoUsesPathA) {
      auto.sequence.commands.add(PathCommand(pathName: 'pathA'));
    }
    await fs
        .file(join(deployPath, 'autos', 'autoA.auto'))
        .writeAsString(jsonEncode(auto.toJson()));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();
  }

  testWidgets('tabs: opening several items and switching keeps each open',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    // The tab bar is always there, with just the Project tab until something is opened
    expect(find.byType(WorkspaceTabBar), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'pathA'));
    await widgetTester.pumpAndSettle();
    expect(find.byType(WorkspaceTabBar), findsOneWidget);

    // Back to the overview, then open a second item
    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'pathB'));
    await widgetTester.pumpAndSettle();

    final bar = find.byType(WorkspaceTabBar);
    expect(
        find.descendant(of: bar, matching: find.text('pathA')), findsOneWidget);
    expect(
        find.descendant(of: bar, matching: find.text('pathB')), findsOneWidget);

    // Both editors are alive at the same time, only one is visible
    expect(find.byType(SplitPathEditor, skipOffstage: false), findsNWidgets(2));
    expect(find.byType(SplitPathEditor), findsOneWidget);

    // Opening an already-open item does not create a duplicate tab
    await widgetTester
        .tap(find.descendant(of: bar, matching: find.text('Project')));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'pathA'));
    await widgetTester.pumpAndSettle();
    expect(
        find.descendant(of: bar, matching: find.text('pathA')), findsOneWidget);
    expect(find.byType(SplitPathEditor, skipOffstage: false), findsNWidgets(2));
  });

  testWidgets('duplicating a path or auto writes the copy to disk right away',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    await widgetTester.tap(find.descendant(
        of: find.widgetWithText(ProjectItemCard, 'pathA'),
        matching: find.byTooltip('Duplicate')));
    await widgetTester.pumpAndSettle();
    expect(
        fs.file(join(deployPath, 'paths', 'Copy of pathA.path')).existsSync(),
        isTrue);

    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.descendant(
        of: find.widgetWithText(ProjectItemCard, 'autoA'),
        matching: find.byTooltip('Duplicate')));
    await widgetTester.pumpAndSettle();
    expect(
        fs.file(join(deployPath, 'autos', 'Copy of autoA.auto')).existsSync(),
        isTrue);
  });

  testWidgets('home: warns about files that cannot be read',
      (widgetTester) async {
    await pumpTabProject(widgetTester);
    expect(find.byKey(const ValueKey('unreadable-warning')), findsNothing);

    // Reload the project with a broken auto file in it
    await fs
        .file(join(deployPath, 'autos', 'broken.auto'))
        .writeAsString('{ not json');
    await widgetTester.pumpWidget(const SizedBox());
    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    expect(find.byKey(const ValueKey('unreadable-warning')), findsOneWidget);
    expect(find.textContaining('broken.auto'), findsOneWidget);
  });

  testWidgets(
      'a locked auto cannot be opened or deleted, and stays out of the file',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    final card = find.widgetWithText(ProjectItemCard, 'autoA');
    final before =
        fs.file(join(deployPath, 'autos', 'autoA.auto')).readAsStringSync();

    await widgetTester
        .tap(find.descendant(of: card, matching: find.byTooltip('Lock')));
    await widgetTester.pumpAndSettle();

    expect(prefs.getStringList('lockedAutos'), ['autoA']);
    expect(find.descendant(of: card, matching: find.byTooltip('Delete')),
        findsNothing);
    expect(fs.file(join(deployPath, 'autos', 'autoA.auto')).readAsStringSync(),
        before);

    await widgetTester
        .tap(find.descendant(of: card, matching: find.byTooltip('Unlock')));
    await widgetTester.pumpAndSettle();
    expect(prefs.getStringList('lockedAutos'), isEmpty);
    expect(find.descendant(of: card, matching: find.byTooltip('Delete')),
        findsOneWidget);
  });

  testWidgets('locking an auto locks its paths, and they can still be opened',
      (widgetTester) async {
    await pumpTabProject(widgetTester, autoUsesPathA: true);

    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    final autoCard = find.widgetWithText(ProjectItemCard, 'autoA');
    await widgetTester
        .tap(find.descendant(of: autoCard, matching: find.byTooltip('Lock')));
    await widgetTester.pumpAndSettle();

    // Opening still works, but the editor is view only
    await widgetTester.tap(
        find.descendant(of: autoCard, matching: find.text('Open')),
        warnIfMissed: false);
    await widgetTester.pump(const Duration(milliseconds: 500));
    await widgetTester.pump(const Duration(milliseconds: 500));
    expect(find.text('Locked: view only'), findsOneWidget);
    expect(find.text('Unlock'), findsOneWidget);

    // The path the auto uses is locked too, and can not be unlocked on its own
    await widgetTester.tap(find.text('Project').first);
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.textContaining('Paths ('));
    await widgetTester.pumpAndSettle();
    final pathCard = find.widgetWithText(ProjectItemCard, 'pathA');
    expect(find.descendant(of: pathCard, matching: find.byTooltip('Unlock')),
        findsOneWidget);
  });

  testWidgets('mirroring a path creates a mirrored copy on disk',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    final card = find.widgetWithText(ProjectItemCard, 'pathA');
    await widgetTester.tap(
        find.descendant(of: card, matching: find.byTooltip('Mirrored copy')));
    await widgetTester.pumpAndSettle();

    expect(
        find.widgetWithText(ProjectItemCard, 'pathA Mirrored'), findsOneWidget);
    expect(
        fs.file(join(deployPath, 'paths', 'pathA Mirrored.path')).existsSync(),
        isTrue);
  });

  testWidgets('mirroring an auto also mirrors the paths it uses',
      (widgetTester) async {
    await pumpTabProject(widgetTester, autoUsesPathA: true);

    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    final card = find.widgetWithText(ProjectItemCard, 'autoA');
    await widgetTester.tap(
        find.descendant(of: card, matching: find.byTooltip('Mirrored copy')));
    await widgetTester.pumpAndSettle();

    final file = fs.file(join(deployPath, 'autos', 'autoA Mirrored.auto'));
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), contains('pathA Mirrored'));
    expect(
        fs.file(join(deployPath, 'paths', 'pathA Mirrored.path')).existsSync(),
        isTrue);
    expect(find.textContaining('with 1 mirrored path'), findsOneWidget);
  });

  testWidgets('tabs: the mouse back button returns to the previous tab',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'pathA'));
    await widgetTester.pumpAndSettle();
    expect(find.byType(SplitPathEditor), findsOneWidget);

    // Back from an editor goes to where we came from (the overview)
    expect(ProjectPage.backHandler, isNotNull);
    expect(ProjectPage.backHandler!(), isTrue);
    await widgetTester.pumpAndSettle();
    expect(find.byType(SplitPathEditor), findsNothing);

    // Nothing to go back to from the overview
    expect(ProjectPage.backHandler!(), isFalse);
  });

  testWidgets('tabs: Ctrl+W closes the current tab', (widgetTester) async {
    await pumpTabProject(widgetTester);

    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'autoA'));
    await widgetTester.pumpAndSettle();
    expect(find.byType(SplitAutoEditor), findsOneWidget);

    await widgetTester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await widgetTester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await widgetTester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await widgetTester.pumpAndSettle();

    expect(find.byType(SplitAutoEditor, skipOffstage: false), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
  });

  testWidgets('tabs: deleting an open path closes its tab',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    await widgetTester.tap(find.widgetWithText(ProjectItemCard, 'pathB'));
    await widgetTester.pumpAndSettle();
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    // Go back to the overview and delete pathB from its card menu
    await widgetTester.tap(find.descendant(
        of: find.byType(WorkspaceTabBar), matching: find.text('Project')));
    await widgetTester.pumpAndSettle();

    final card = find.widgetWithText(ProjectItemCard, 'pathB');
    await widgetTester
        .tap(find.descendant(of: card, matching: find.byTooltip('Delete')));
    await widgetTester.pumpAndSettle();
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.text('DELETE'));
    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ProjectItemCard, 'pathB'), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
  });

  testWidgets('explorer: lists items, opens them in tabs, hides with Ctrl+B',
      (widgetTester) async {
    await prefs.setBool(PrefsKeys.explorerVisible, true);
    await pumpTabProject(widgetTester);

    final explorer = find.byType(ProjectExplorer);
    expect(explorer, findsOneWidget);
    expect(find.descendant(of: explorer, matching: find.text('PATHS')),
        findsOneWidget);
    expect(find.descendant(of: explorer, matching: find.text('AUTOS')),
        findsOneWidget);
    expect(find.descendant(of: explorer, matching: find.text('pathA')),
        findsOneWidget);
    expect(find.descendant(of: explorer, matching: find.text('autoA')),
        findsOneWidget);

    // Clicking an item opens it in a tab
    await widgetTester
        .tap(find.descendant(of: explorer, matching: find.text('pathA')));
    await widgetTester.pumpAndSettle();
    expect(find.byType(SplitPathEditor), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(WorkspaceTabBar), matching: find.text('pathA')),
        findsOneWidget);

    await widgetTester
        .tap(find.descendant(of: explorer, matching: find.text('autoA')));
    await widgetTester.pumpAndSettle();
    expect(find.byType(SplitAutoEditor), findsOneWidget);
    // Two tabs open now, plus the Project tab
    expect(find.byIcon(Icons.close_rounded), findsNWidgets(2));

    // Ctrl+B hides the explorer, and it is remembered
    await widgetTester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await widgetTester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await widgetTester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await widgetTester.pumpAndSettle();
    expect(find.byType(ProjectExplorer), findsNothing);
    expect(prefs.getBool(PrefsKeys.explorerVisible), false);

    await widgetTester.tap(find.byTooltip('Show explorer (Ctrl+B)'));
    await widgetTester.pumpAndSettle();
    expect(find.byType(ProjectExplorer), findsOneWidget);
    expect(prefs.getBool(PrefsKeys.explorerVisible), true);
  });

  testWidgets('explorer: the plus button creates and opens a new path',
      (widgetTester) async {
    await prefs.setBool(PrefsKeys.explorerVisible, true);
    await pumpTabProject(widgetTester);

    final explorer = find.byType(ProjectExplorer);
    final pathsHeader =
        find.descendant(of: explorer, matching: find.text('PATHS'));
    final addButton = find.descendant(
        of: find
            .ancestor(of: pathsHeader, matching: find.byType(GestureDetector))
            .first,
        matching: find.byIcon(Icons.add_rounded));
    await widgetTester.tap(addButton);
    await widgetTester.pumpAndSettle();

    expect(find.byType(SplitPathEditor), findsOneWidget);
    expect(find.descendant(of: explorer, matching: find.text('New Path')),
        findsOneWidget);
    expect(
        fs.file(join(deployPath, 'paths', 'New Path.path')).existsSync(), true);
  });

  testWidgets('explorer: folders hold their items', (widgetTester) async {
    await prefs.setBool(PrefsKeys.explorerVisible, true);
    await prefs.setStringList(PrefsKeys.pathFolders, ['Shooting']);
    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    final path = PathPlannerPath.defaultPath(
        pathDir: join(deployPath, 'paths'),
        fs: fs,
        name: 'inFolder',
        folder: 'Shooting');
    await fs
        .file(join(deployPath, 'paths', 'inFolder.path'))
        .writeAsString(jsonEncode(path.toJson()));
    await pumpTabProject(widgetTester);

    final explorer = find.byType(ProjectExplorer);
    // The folder is shown collapsed, so its item is hidden until it is opened
    expect(find.descendant(of: explorer, matching: find.text('Shooting')),
        findsOneWidget);
    expect(find.descendant(of: explorer, matching: find.text('inFolder')),
        findsNothing);

    await widgetTester
        .tap(find.descendant(of: explorer, matching: find.text('Shooting')));
    await widgetTester.pumpAndSettle();
    expect(find.descendant(of: explorer, matching: find.text('inFolder')),
        findsOneWidget);
  });

  testWidgets('event rename', (widgetTester) async {
    FlutterError.onError = ignoreOverflowErrors;
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    ProjectPage.events.add('test1');

    PathPlannerPath path = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
    );
    path.eventMarkers.add(
      EventMarker(
        name: 'test1',
        command: SequentialCommandGroup(
          commands: [
            ParallelCommandGroup(
              commands: [
                NamedCommand(name: 'test1'),
              ],
            ),
          ],
        ),
      ),
    );
    path.generateAndSavePath();

    PathPlannerAuto auto = PathPlannerAuto.defaultAuto(
      autoDir: join(deployPath, 'autos'),
      fs: fs,
    );
    auto.sequence.commands.add(NamedCommand(name: 'test1'));
    auto.saveFile();

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final fab = find.text('Events & links');

    expect(fab, findsOneWidget);

    await widgetTester.tap(fab);
    await widgetTester.pumpAndSettle();

    final renameBtn = find.descendant(
        of: find.widgetWithText(ListTile, 'test1'),
        matching: find.byTooltip('Rename event'));
    expect(renameBtn, findsOneWidget);

    await widgetTester.tap(renameBtn);
    await widgetTester.pumpAndSettle();

    final textField = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextField));

    await widgetTester.enterText(textField, 'test1renamed');
    await widgetTester.pump();

    final confirmBtn = find.text('Confirm');

    await widgetTester.tap(confirmBtn);
    await widgetTester.pumpAndSettle();
  });

  testWidgets('linked waypoint rename', (widgetTester) async {
    FlutterError.onError = ignoreOverflowErrors;
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    ProjectPage.events.add('test1');
    Waypoint.linked['link1'] = const Pose2d(Translation2d(0, 0), Rotation2d());

    PathPlannerPath path = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
    );
    path.waypoints[0].linkedName = 'link1';
    path.generateAndSavePath();

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final fab = find.text('Events & links');

    expect(fab, findsOneWidget);

    await widgetTester.tap(fab);
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.text('Manage Linked Waypoints'));
    await widgetTester.pumpAndSettle();

    final renameBtn = find.descendant(
        of: find.widgetWithText(ListTile, 'link1'),
        matching: find.byTooltip('Rename linked waypoint'));
    expect(renameBtn, findsOneWidget);

    await widgetTester.tap(renameBtn);
    await widgetTester.pumpAndSettle();

    final textField = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextField));

    await widgetTester.enterText(textField, 'link1renamed');
    await widgetTester.pump();

    final confirmBtn = find.text('Confirm');

    await widgetTester.tap(confirmBtn);
    await widgetTester.pumpAndSettle();
  });

  testWidgets('event remove', (widgetTester) async {
    FlutterError.onError = ignoreOverflowErrors;
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    ProjectPage.events.add('test1');

    PathPlannerPath path = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
    );
    path.eventMarkers.add(
      EventMarker(
        name: 'test1',
        command: SequentialCommandGroup(
          commands: [
            ParallelCommandGroup(
              commands: [
                NamedCommand(name: 'test1'),
              ],
            ),
          ],
        ),
      ),
    );
    path.generateAndSavePath();

    PathPlannerAuto auto = PathPlannerAuto.defaultAuto(
      autoDir: join(deployPath, 'autos'),
      fs: fs,
    );
    auto.sequence.commands.add(NamedCommand(name: 'test1'));
    auto.saveFile();

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final fab = find.text('Events & links');

    expect(fab, findsOneWidget);

    await widgetTester.tap(fab);
    await widgetTester.pumpAndSettle();

    final removeBtn = find.descendant(
        of: find.widgetWithText(ListTile, 'test1'),
        matching: find.byTooltip('Remove event'));
    expect(removeBtn, findsOneWidget);

    await widgetTester.tap(removeBtn);
    await widgetTester.pumpAndSettle();

    final confirmBtn = find.text('Confirm');

    await widgetTester.tap(confirmBtn);
    await widgetTester.pumpAndSettle();
  });

  testWidgets('linked waypoint remove', (widgetTester) async {
    FlutterError.onError = ignoreOverflowErrors;
    await widgetTester.binding.setSurfaceSize(const Size(1280, 720));

    await fs.directory(join(deployPath, 'paths')).create(recursive: true);
    await fs.directory(join(deployPath, 'autos')).create(recursive: true);

    Waypoint.linked['link1'] = const Pose2d(Translation2d(0, 0), Rotation2d());

    PathPlannerPath path = PathPlannerPath.defaultPath(
      pathDir: join(deployPath, 'paths'),
      fs: fs,
    );
    path.waypoints[0].linkedName = 'link1';
    path.generateAndSavePath();

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deployPath),
          choreoDirectory: fs.directory(join(deployPath, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await widgetTester.pumpAndSettle();

    final fab = find.text('Events & links');

    expect(fab, findsOneWidget);

    await widgetTester.tap(fab);
    await widgetTester.pumpAndSettle();

    await widgetTester.tap(find.text('Manage Linked Waypoints'));
    await widgetTester.pumpAndSettle();

    final removeBtn = find.descendant(
        of: find.widgetWithText(ListTile, 'link1'),
        matching: find.byTooltip('Remove linked waypoint'));
    expect(removeBtn, findsOneWidget);

    await widgetTester.tap(removeBtn);
    await widgetTester.pumpAndSettle();

    final confirmBtn = find.text('Confirm');

    await widgetTester.tap(confirmBtn);
    await widgetTester.pumpAndSettle();
  });

  testWidgets('home: switcher shows paths or autos, search filters',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    expect(find.widgetWithText(ProjectItemCard, 'pathA'), findsOneWidget);
    expect(find.widgetWithText(ProjectItemCard, 'autoA'), findsNothing);

    await widgetTester.tap(find.textContaining('Autos ('));
    await widgetTester.pumpAndSettle();
    expect(find.widgetWithText(ProjectItemCard, 'autoA'), findsOneWidget);
    expect(find.widgetWithText(ProjectItemCard, 'pathA'), findsNothing);

    await widgetTester.tap(find.textContaining('Paths ('));
    await widgetTester.pumpAndSettle();
    await widgetTester.enterText(find.byType(TextField).first, 'pathB');
    await widgetTester.pumpAndSettle();
    expect(find.widgetWithText(ProjectItemCard, 'pathB'), findsOneWidget);
    expect(find.widgetWithText(ProjectItemCard, 'pathA'), findsNothing);
  });

  testWidgets('home: new folder, then deleting it keeps its items',
      (widgetTester) async {
    await pumpTabProject(widgetTester);

    await widgetTester.tap(find.text('New folder').first);
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.text('Paths').last);
    await widgetTester.pumpAndSettle();
    await widgetTester.enterText(find.byType(TextField).last, 'myfolder');
    await widgetTester.tap(find.text('Create'));
    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ChoiceChip, 'myfolder'), findsOneWidget);

    await widgetTester.tap(find.widgetWithText(ChoiceChip, 'myfolder'));
    await widgetTester.pumpAndSettle();
    expect(find.byType(ProjectItemCard), findsNothing);

    await widgetTester.tap(find.text('Delete folder').first);
    await widgetTester.pumpAndSettle();
    await widgetTester.tap(find.text('Delete folder').last);
    await widgetTester.pumpAndSettle();

    expect(find.widgetWithText(ChoiceChip, 'myfolder'), findsNothing);
    expect(find.widgetWithText(ProjectItemCard, 'pathA'), findsOneWidget);
  });
}
