import 'dart:io';

import 'package:file/memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' show join;
import 'package:pathplanner/pages/path_editor_page.dart';
import 'package:pathplanner/pages/project/assistant_host.dart';
import 'package:pathplanner/pages/project/assistant_panel.dart';
import 'package:pathplanner/pages/project/project_page.dart';
import 'package:pathplanner/services/ai/ai_answer.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late MemoryFileSystem fs;
  int project = 0;
  late String deploy;

  setUp(() async {
    SharedPreferences.setMockInitialValues({PrefsKeys.explorerVisible: false});
    prefs = await SharedPreferences.getInstance();
    fs = MemoryFileSystem(
        style: Platform.isWindows
            ? FileSystemStyle.windows
            : FileSystemStyle.posix);
    // The assistant is kept per project, so give every test its own
    project++;
    deploy = Platform.isWindows ? 'C:\\p$project' : '/p$project';
  });

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectPage(
          prefs: prefs,
          fieldImage: FieldImage.defaultField,
          pathplannerDirectory: fs.directory(deploy),
          choreoDirectory: fs.directory(join(deploy, 'choreo')),
          fs: fs,
          undoStack: ChangeStack(),
          shortcuts: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  AssistantHost host() =>
      AssistantHost.of(fs.directory(deploy).path, (_) => fail('no assistant'));

  testWidgets('asks for a key, then offers suggestions', (tester) async {
    await open(tester);
    expect(find.byType(AssistantPanel), findsNothing);

    await tester.tap(find.byKey(const ValueKey('assistant-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'API key'), 'key ');
    await tester.tap(find.text('Save key'));
    await tester.pumpAndSettle();

    expect(prefs.getString(PrefsKeys.claudeApiKey), 'key');
    expect(find.text('Check all my autos'), findsOneWidget);
  });

  testWidgets('a change shows a question, refreshes the page and can be undone',
      (tester) async {
    prefs.setString(PrefsKeys.claudeApiKey, 'key');
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('assistant-toggle')));
    await tester.pumpAndSettle();
    final tools = host().tools;

    // The page always has an "Example Path" when a project is empty
    await tools.run('open_item', {'kind': 'path', 'name': 'Example Path'});
    await tester.pump(const Duration(seconds: 1));

    // Without an answer in progress nothing counts as stopped
    final change =
        tools.run('edit_path', {'name': 'Example Path', 'max_velocity': 1.5});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Change the path "Example Path"?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(await change, contains('Changed'));

    final file = fs.file(join(deploy, 'paths', 'Example Path.path'));
    expect(file.readAsStringSync(), contains('"maxVelocity": 1.5'));

    await tester.tap(find.textContaining('Undo change to'));
    await tester.pump(const Duration(seconds: 1));
    expect(file.readAsStringSync(), contains('"maxVelocity": 3.0'));
    expect(find.textContaining('Undo change to'), findsNothing);
  });

  testWidgets('deleting asks first, removes the file and can be undone',
      (tester) async {
    prefs.setString(PrefsKeys.claudeApiKey, 'key');
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('assistant-toggle')));
    await tester.pumpAndSettle();
    final tools = host().tools;
    final file = fs.file(join(deploy, 'paths', 'Mine.path'));

    Future<Object> answerYes(Future<Object> change) async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return change;
    }

    await answerYes(tools.run('create_path', {
      'name': 'Mine',
      'waypoints': [
        {'x': 2, 'y': 2},
        {'x': 4, 'y': 2}
      ]
    }));
    expect(file.existsSync(), isTrue);
    expect(find.byType(PathEditorPage), findsOneWidget);

    await answerYes(tools.run('delete_items', {
      'items': [
        {'kind': 'path', 'name': 'Mine'}
      ]
    }));
    expect(file.existsSync(), isFalse);
    expect(find.byType(PathEditorPage), findsNothing);

    await tester.tap(find.textContaining('Undo change to'));
    await tester.pump(const Duration(seconds: 1));
    expect(file.existsSync(), isTrue);
  });

  testWidgets('an answer is shown as cards that point at the field',
      (tester) async {
    prefs.setString(PrefsKeys.claudeApiKey, 'key');
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('assistant-toggle')));
    await tester.pumpAndSettle();

    await host().tools.run('show_answer', {
      'cards': [
        {
          'kind': 'problem',
          'title': 'Robot hits the wall',
          'path': 'Example Path',
          'points': [
            {'x': 2, 'y': 7.8, 'to_x': 2, 'to_y': 7, 'robot_angle': 0}
          ],
          'fix': 'Move it',
        },
        {
          'kind': 'warning',
          'title': 'Too long',
          'chart_type': 'timeline',
          'chart_limit': 20,
          'chart': [
            {'label': 'Drive', 'value': 16.5},
            {'label': 'Shoot', 'value': 10}
          ],
        },
      ]
    });
    await tester.pumpAndSettle();
    expect(find.text('Robot hits the wall'), findsOneWidget);
    expect(find.text('Total 26.5 s  ·  limit 20 s'), findsOneWidget);
    expect(find.text('Fix it'), findsOneWidget);

    FieldNotes.shown.value = null;
    await tester.ensureVisible(find.text('Show on field'));
    await tester.tap(find.text('Show on field'));
    await tester.pump(const Duration(seconds: 1));
    expect(FieldNotes.shown.value!.path, 'Example Path');
    expect(FieldNotes.shown.value!.notes.single.moves, isTrue);

    await expectLater(
        host().tools.run('show_answer', {
          'cards': [
            {'kind': 'info', 'title': 'x', 'path': 'Nope'}
          ]
        }),
        throwsArgumentError);
    await expectLater(
        host().tools.run('show_answer', {
          'cards': [
            {'kind': 'info', 'title': 'x' * 100}
          ]
        }),
        throwsArgumentError);
    FieldNotes.shown.value = null;
  });

  testWidgets('an answer never moves the app to another page', (tester) async {
    prefs.setString(PrefsKeys.claudeApiKey, 'key');
    final pages = PageController();
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageView(
          controller: pages,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            ProjectPage(
              prefs: prefs,
              fieldImage: FieldImage.defaultField,
              pathplannerDirectory: fs.directory(deploy),
              choreoDirectory: fs.directory(join(deploy, 'choreo')),
              fs: fs,
              undoStack: ChangeStack(),
              shortcuts: false,
            ),
            const Text('Other page'),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-toggle')));
    await tester.pumpAndSettle();
    await host()
        .tools
        .run('open_item', {'kind': 'path', 'name': 'Example Path'});
    await tester.pump(const Duration(seconds: 1));

    await host().tools.run('show_answer', {
      'cards': [
        for (int i = 0; i < 4; i++)
          {'kind': 'info', 'title': 'Card $i', 'path': 'Example Path'}
      ]
    });
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(pages.page, 0);
    // Starts at the first card
    expect(
        tester.getTopLeft(find.text('Card 0')).dy, inInclusiveRange(40, 200));

    // Going to another page and back keeps the path open
    pages.jumpToPage(1);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ProjectPage), findsNothing);
    pages.jumpToPage(0);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PathEditorPage), findsOneWidget);
  });

  testWidgets('Ctrl+D opens the assistant', (tester) async {
    await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPanel), findsOneWidget);
  });

  testWidgets('the chat is still there after leaving the page', (tester) async {
    await open(tester);
    final before = host();
    await tester.pumpWidget(const SizedBox());
    await expectLater(
        before.tools.run('list_project', {}), throwsA(isA<StateError>()));
    await open(tester);
    expect(identical(host(), before), isTrue);
    expect(
        await before.tools.run('list_project', {}), contains('Example Path'));
    expect(await before.tools.run('estimate_times', {}), contains(' s, top'));
    expect(
        await before.tools.run('read_robot_settings', {}), contains('massKg'));
  });
}
