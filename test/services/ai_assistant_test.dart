import 'dart:convert';
import 'dart:ui';

import 'package:file/memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pathplanner/auto/pathplanner_auto.dart';
import 'package:pathplanner/path/path_constraints.dart';
import 'package:pathplanner/path/pathplanner_path.dart';
import 'package:pathplanner/services/ai_project_tools.dart';
import 'package:pathplanner/services/ai_session.dart';

http.Response reply(String stopReason, List<Map<String, dynamic>> content) =>
    http.Response(
        jsonEncode({'stop_reason': stopReason, 'content': content}), 200);

void main() {
  final fs = MemoryFileSystem();
  late List<PathPlannerPath> paths;
  late List<PathPlannerAuto> autos;
  bool approve = true;

  AiProjectTools tools() => AiProjectTools(
        paths: () => paths,
        autos: () => autos,
        events: () => <String>{},
        fieldSize: () => const Size(16, 8),
        defaultConstraints: () => PathConstraints(),
        confirm: (_, __) async => approve,
        newPath: (name) =>
            PathPlannerPath.defaultPath(pathDir: '/', fs: fs, name: name),
        newAuto: (name) =>
            PathPlannerAuto.defaultAuto(autoDir: '/', fs: fs, name: name),
        addPath: paths.add,
        addAuto: autos.add,
      );

  Map<String, dynamic> pathInput(String name, {num x = 5}) => {
        'name': name,
        'waypoints': [
          {'x': 1, 'y': 1},
          {'x': x, 'y': 2},
        ],
      };

  setUp(() {
    paths = [];
    autos = [];
    approve = true;
  });

  test('creates a path and an auto', () async {
    await tools().run('create_path', pathInput('A'));
    expect(paths.single.waypoints.length, 2);
    expect(paths.single.waypoints.first.nextControl, isNotNull);
    expect(paths.single.waypoints.last.prevControl, isNotNull);

    await tools().run('create_auto', {
      'name': 'Auto',
      'steps': [
        {'type': 'path', 'name': 'A'},
        {'type': 'wait', 'seconds': 1},
      ],
    });
    expect(autos.single.getAllPathNames(), ['A']);
  });

  test('refuses bad input and respects the user saying no', () async {
    await expectLater(tools().run('create_path', pathInput('../x')),
        throwsArgumentError);
    await expectLater(tools().run('create_path', pathInput('B', x: 50)),
        throwsArgumentError);
    await tools().run('create_path', pathInput('A'));
    await expectLater(
        tools().run('create_path', pathInput('a')), throwsArgumentError);

    approve = false;
    await tools().run('create_path', pathInput('C'));
    expect(paths.length, 1);
  });

  test('runs tools and sends the results back', () async {
    final requests = <Map<String, dynamic>>[];
    final session = AiSession(
      tools: aiProjectToolDefinitions,
      systemPrompt: aiSystemPrompt,
      runTool: tools().run,
      client: MockClient((request) async {
        requests.add(jsonDecode(request.body));
        return requests.length == 1
            ? reply('tool_use', [
                {'type': 'tool_use', 'id': 't1', 'name': 'check_project', 'input': {}}
              ])
            : reply('end_turn', [
                {'type': 'text', 'text': 'All good'}
              ]);
      }),
    );

    await session.send('check', apiKey: 'k', model: defaultAiModel);

    expect(session.entries.last.text, 'All good');
    final result = requests[1]['messages'].last['content'][0];
    expect(result['tool_use_id'], 't1');
    expect(result['content'], 'No problems found.');
  });

  test('shows an error and forgets the failed turn', () async {
    var calls = 0;
    final session = AiSession(
      tools: aiProjectToolDefinitions,
      systemPrompt: aiSystemPrompt,
      runTool: tools().run,
      client: MockClient((request) async {
        if (calls++ == 0) return http.Response('{}', 401);
        expect(jsonDecode(request.body)['messages'].length, 1);
        return reply('end_turn', [
          {'type': 'text', 'text': 'Hi'}
        ]);
      }),
    );

    await session.send('one', apiKey: 'bad', model: defaultAiModel);
    expect(session.entries.last.isError, isTrue);
    await session.send('two', apiKey: 'good', model: defaultAiModel);
    expect(session.entries.last.text, 'Hi');
  });
}
