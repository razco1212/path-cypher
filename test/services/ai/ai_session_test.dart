import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pathplanner/services/ai/ai_session.dart';

/// A streamed answer, in the format of the Messages API
http.Response stream(String stopReason, List<Map<String, dynamic>> blocks,
    {bool finished = true}) {
  final events = <Map<String, dynamic>>[
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 1000000, 'output_tokens': 1}
      }
    },
  ];
  for (int i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    final deltas = <Map<String, dynamic>>[];
    var start = block;
    if (block['type'] == 'text') {
      start = {'type': 'text', 'text': ''};
      final String text = block['text'];
      final half = text.length ~/ 2;
      for (final part in [text.substring(0, half), text.substring(half)]) {
        deltas.add({'type': 'text_delta', 'text': part});
      }
    } else if (block['type'] == 'tool_use') {
      start = {...block, 'input': <String, dynamic>{}};
      final json =
          block['raw'] as String? ?? jsonEncode(block['input'] ?? const {});
      start.remove('raw');
      deltas
        ..add({'type': 'input_json_delta', 'partial_json': json[0]})
        ..add({'type': 'input_json_delta', 'partial_json': json.substring(1)});
    } else if (block['type'] == 'thinking') {
      start = {'type': 'thinking', 'thinking': '', 'signature': ''};
      deltas.add({'type': 'signature_delta', 'signature': block['signature']});
    }
    events
      ..add({'type': 'content_block_start', 'index': i, 'content_block': start})
      ..addAll([
        for (final d in deltas)
          {'type': 'content_block_delta', 'index': i, 'delta': d}
      ])
      ..add({'type': 'content_block_stop', 'index': i});
  }
  if (finished) {
    events
      ..add({
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': {'output_tokens': 100000}
      })
      ..add({'type': 'message_stop'});
  }
  return http.Response.bytes(
      utf8.encode(events
          .map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n')
          .join()),
      200);
}

Map<String, dynamic> call(String id, String name, Map<String, dynamic> input) =>
    {'type': 'tool_use', 'id': id, 'name': name, 'input': input};

void main() {
  late List<Map<String, dynamic>> requests;
  late List<String> ran;
  double paid = 0;

  setUp(() {
    requests = [];
    ran = [];
    paid = 0;
  });

  AiSession session(http.Response Function(int request) answer,
          {Future<Object> Function(String)? tool}) =>
      AiSession(
        tools: const [
          {
            'name': 'look',
            'description': 'd',
            'input_schema': {
              'type': 'object',
              'properties': {
                'where': {'type': 'string'}
              },
              'required': ['where'],
            },
          },
          {
            'name': 'show',
            'description': 'd',
            'input_schema': {'type': 'object', 'properties': {}},
          },
        ],
        systemPrompt: 's',
        finalTools: const {'show'},
        onCost: (dollars) => paid += dollars,
        retryDelay: Duration.zero,
        runTool: (name, input) async {
          ran.add('${input['where']}');
          return tool == null ? 'saw ${input['where']}' : await tool(name);
        },
        clientFactory: () => MockClient((request) async {
          requests.add(jsonDecode(request.body));
          return answer(requests.length);
        }),
      );

  Future<void> ask(AiSession s, String text) =>
      s.send(text, apiKey: 'k', model: 'claude-opus-5-6');

  test('streams text, runs tools and sends the results back', () async {
    final s = session((n) => n == 1
        ? stream('tool_use', [
            {'type': 'thinking', 'signature': 'sig'},
            {'type': 'text', 'text': 'Let me שלום look'},
            call('t1', 'look', {'where': 'A'}),
            call('t2', 'look', {'where': 'B'}),
          ])
        : stream('end_turn', [
            {'type': 'text', 'text': 'All good'}
          ]));

    await ask(s, 'check');

    expect(ran, ['A', 'B']);
    expect(s.entries.map((e) => e.text),
        ['check', 'Let me שלום look', 'look', 'look', 'All good']);
    final messages = requests[1]['messages'] as List;
    expect(messages[1]['content'][0]['signature'], 'sig');
    expect(messages[1]['content'][2]['input'], {'where': 'A'});
    expect(messages[2]['content'].map((r) => r['content']), ['saw A', 'saw B']);
    // 2 x (1M input at 4 dollars + 0.1M output at 20 dollars)
    expect(s.cost, closeTo(12, 0.001));
    expect(s.busy, isFalse);
  });

  test('the default model is Sonnet', () {
    expect(aiModelById(null).id, 'claude-sonnet-5-6');
  });

  test('showing the answer ends it without another request', () async {
    final s = session((n) => n == 1
        ? stream('tool_use', [call('a', 'show', {})])
        : stream('end_turn', [
            {'type': 'text', 'text': 'ok'}
          ]));
    await ask(s, 'hi');
    expect(requests.length, 1);
    expect(s.busy, isFalse);
    expect(paid, greaterThan(0));
    expect(paid, s.cost);

    // The result still has to be in the history of the next question
    await ask(s, 'more');
    expect(requests.last['messages'][2]['content'][0]['tool_use_id'], 'a');
  });

  test('an answer that could not be shown goes back to the model', () async {
    final s = session(
        (n) => n == 1
            ? stream('tool_use', [call('a', 'show', {})])
            : stream('end_turn', [
                {'type': 'text', 'text': 'ok'}
              ]),
        tool: (_) => throw ArgumentError('too long'));
    await ask(s, 'hi');
    expect(requests.length, 2);
  });

  test('never runs a tool with bad input', () async {
    final s = session((n) => n == 1
        ? stream('tool_use', [
            {...call('t1', 'look', {}), 'raw': '{"where": "A'},
            call('t2', 'look', {}),
            call('t3', 'look', {'where': 5}),
            call('t4', 'delete_all', {}),
          ])
        : stream('end_turn', [
            {'type': 'text', 'text': 'ok'}
          ]));
    await ask(s, 'go');

    expect(ran, isEmpty);
    final results = requests[1]['messages'].last['content'] as List;
    expect(results.length, 4);
    expect(results.every((r) => r['is_error'] == true), isTrue);
  });

  test('does not run tools of an answer that was cut off or declined',
      () async {
    for (final reason in ['max_tokens', 'refusal']) {
      final s = session((_) => stream(reason, [
            call('t1', 'look', {'where': 'A'})
          ]));
      await ask(s, 'go');
      expect(s.entries.last.kind, AiEntryKind.error);
    }
    final cut = session((_) => stream(
        '',
        [
          call('t1', 'look', {'where': 'A'})
        ],
        finished: false));
    await ask(cut, 'go');
    expect(cut.entries.last.kind, AiEntryKind.error);
    expect(ran, isEmpty);
  });

  test('leaves out what a declined model left unfinished', () async {
    final s = session((n) => n == 1
        ? stream('tool_use', [
            {'type': 'thinking', 'signature': 'old'},
            {'type': 'text', 'text': 'Start'},
            call('t0', 'look', {'where': 'old'}),
            {
              'type': 'fallback',
              'from': {'model': 'a'},
              'to': {'model': 'b'}
            },
            call('t1', 'look', {'where': 'new'}),
          ])
        : stream('end_turn', [
            {'type': 'text', 'text': 'ok'}
          ]));
    await ask(s, 'go');
    expect(ran, ['new']);
    expect(requests[1]['messages'][1]['content'].map((b) => b['type']),
        ['text', 'fallback', 'tool_use']);
  });

  test('a wrong key shows an error and forgets the question', () async {
    final s = session((n) => n == 1
        ? http.Response('{}', 401)
        : stream('end_turn', [
            {'type': 'text', 'text': 'Hi'}
          ]));
    await ask(s, 'one');
    expect(s.entries.last.kind, AiEntryKind.error);
    await ask(s, 'two');
    expect(requests[1]['messages'].length, 1);
    expect(s.entries.last.text, 'Hi');
  });

  test('tries again when the server is busy', () async {
    final s = session((n) => n < 3
        ? http.Response('{}', 529)
        : stream('end_turn', [
            {'type': 'text', 'text': 'Hi'}
          ]));
    await ask(s, 'one');
    expect(requests.length, 3);
    expect(s.entries.last.text, 'Hi');
  });

  test('stop ends a long tool, and the chat can go on', () async {
    final started = Completer<void>();
    final s = session(
        (n) => n == 1
            ? stream('tool_use', [
                call('t1', 'look', {'where': 'A'})
              ])
            : stream('end_turn', [
                {'type': 'text', 'text': 'Hi'}
              ]), tool: (_) {
      started.complete();
      return Completer<Object>().future;
    });
    final sending = ask(s, 'go');
    await started.future;
    s.stop();
    await sending;
    expect(s.busy, isFalse);
    expect(requests.length, 1);

    await ask(s, 'next');
    // The interrupted call was answered, which the API requires
    expect(requests[1]['messages'][2]['content'][0]['tool_use_id'], 't1');
    expect(s.entries.last.text, 'Hi');
  });
}
