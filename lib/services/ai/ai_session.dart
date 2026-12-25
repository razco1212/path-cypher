import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pathplanner/services/ai/ai_answer.dart';
import 'package:pathplanner/services/log.dart';

/// A Claude model the user can pick, with its price in dollars per million tokens
class AiModel {
  final String label;
  final String id;
  final double input, cachedInput, output;

  const AiModel(this.label, this.id, this.input, this.cachedInput, this.output);
}

/// The first one is the default
const List<AiModel> aiModels = [
  AiModel('Sonnet 5.6 (default)', 'claude-sonnet-5-6', 2, 0.1, 10),
  AiModel('Opus 5.6 (smartest, costs double)', 'claude-opus-5-6', 4, 0.2, 20),
  AiModel('Haiku 5.5 (cheapest)', 'claude-haiku-5-5', 0.1, 0.01, 0.5),
];

AiModel aiModelById(String? id) =>
    aiModels.firstWhere((m) => m.id == id, orElse: () => aiModels.first);

enum AiEntryKind { user, assistant, activity, error, answer }

/// A line shown in the chat
class AiChatEntry {
  String text;
  final AiEntryKind kind;

  /// For [AiEntryKind.answer]
  final List<AiCard> cards;

  AiChatEntry(this.text, this.kind, {this.cards = const []});
}

/// Runs one tool. Returns text, or a list of content blocks (for pictures).
/// Throwing reports the error to the model.
typedef AiToolRunner = Future<Object> Function(
    String name, Map<String, dynamic> input);

class _AiException implements Exception {
  final String message;

  const _AiException(this.message);
}

class _Reply {
  final List<Map<String, dynamic>> content;
  final String? stopReason;

  /// Tool calls whose input was not valid JSON, by id
  final Map<String, String> badInputs;

  const _Reply(this.content, this.stopReason, this.badInputs);
}

/// A conversation with Claude through the Messages API, including the tool loop.
/// There is no official Dart SDK, so this talks to the HTTP API directly.
class AiSession extends ChangeNotifier {
  static const int maxRounds = 40;
  static const int maxToolText = 20000;

  final List<Map<String, dynamic>> tools;
  final String systemPrompt;
  final AiToolRunner runTool;

  /// Tools that finish the answer, so nothing more is asked (and paid) after them
  final Set<String> finalTools;

  /// Short text shown while a tool runs
  final String Function(String name, Map<String, dynamic> input) describeTool;

  /// What the user is looking at, sent along with each question
  final String Function()? contextNote;

  /// Called with the price of each request, in dollars
  final void Function(double dollars)? onCost;

  /// Called when the user stops an answer, to end long running tools
  final VoidCallback? onStop;
  final http.Client Function() clientFactory;
  final Duration retryDelay;

  final List<AiChatEntry> entries = [];

  /// The history sent to the API. Only ever appended to, or cut back to an earlier
  /// point, so the model's thinking blocks stay valid.
  final List<Map<String, dynamic>> _messages = [];

  http.Client? _client;
  Completer<void>? _stopSignal;
  bool busy = false;
  bool _disposed = false;

  /// Estimated price of this chat in dollars
  double cost = 0;

  AiSession({
    required this.tools,
    required this.systemPrompt,
    required this.runTool,
    this.finalTools = const {},
    this.describeTool = _defaultDescription,
    this.contextNote,
    this.onStop,
    this.onCost,
    this.clientFactory = http.Client.new,
    this.retryDelay = const Duration(seconds: 3),
  });

  static String _defaultDescription(String name, Map<String, dynamic> _) =>
      name.replaceAll('_', ' ');

  bool get stopped => _stopSignal?.isCompleted ?? false;

  void clear() {
    if (busy) return;
    entries.clear();
    _messages.clear();
    cost = 0;
    notifyListeners();
  }

  void showCards(List<AiCard> cards) {
    entries.add(AiChatEntry('', AiEntryKind.answer, cards: cards));
    notifyListeners();
  }

  void stop() {
    if (!busy || stopped) return;
    _stopSignal!.complete();
    _client?.close();
    onStop?.call();
  }

  Future<void> send(String text,
      {required String apiKey, required String model}) async {
    if (busy || text.trim().isEmpty) return;

    busy = true;
    _stopSignal = Completer<void>();
    _client = clientFactory();
    final before = _messages.length;
    final note = contextNote?.call() ?? '';
    entries.add(AiChatEntry(text.trim(), AiEntryKind.user));
    _messages.add({
      'role': 'user',
      'content': [
        {'type': 'text', 'text': text.trim()},
        if (note.isNotEmpty)
          {'type': 'text', 'text': '<app_state>$note</app_state>'},
      ],
    });
    notifyListeners();

    try {
      await _runLoop(apiKey.trim(), aiModelById(model));
    } catch (ex, stack) {
      // Nothing was answered: forget the question. Otherwise keep the finished steps,
      // so the model still knows what it already changed.
      if (_messages.length == before + 1) _messages.removeLast();

      if (stopped) {
        entries.add(AiChatEntry('Stopped.', AiEntryKind.activity));
      } else if (ex is _AiException) {
        entries.add(AiChatEntry(ex.message, AiEntryKind.error));
      } else {
        Log.error('AI request failed', ex, stack);
        entries.add(AiChatEntry(
            'Lost the connection to Claude. Check your internet and try again.',
            AiEntryKind.error));
      }
    } finally {
      _client?.close();
      _client = null;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _runLoop(String apiKey, AiModel model) async {
    for (int round = 0; round < maxRounds; round++) {
      final reply = await _requestWithRetry(apiKey, model);

      switch (reply.stopReason) {
        case 'refusal':
          throw const _AiException('Claude declined to answer that request.');
        case 'max_tokens':
          throw const _AiException(
              'The answer got too long and was cut off. Ask for less at once.');
        case 'model_context_window_exceeded':
          throw const _AiException(
              'This chat got too long. Start a new chat and ask again.');
      }

      // The API rejects empty messages
      if (reply.content.isNotEmpty) {
        _messages.add({'role': 'assistant', 'content': _toEcho(reply.content)});
      }
      if (reply.stopReason != 'tool_use') return;

      final results = <Map<String, dynamic>>[];
      for (final block in _toEcho(reply.content)) {
        if (block['type'] == 'tool_use') {
          results.add(await _runToolBlock(block, reply.badInputs));
        }
      }
      // Always answer every tool call, or the next request would be rejected
      _messages.add({'role': 'user', 'content': results});
      if (stopped) throw const _AiException('Stopped.');

      final calls =
          _toEcho(reply.content).where((b) => b['type'] == 'tool_use');
      if (calls.isNotEmpty &&
          calls.every((b) => finalTools.contains(b['name'])) &&
          !results.any((r) => r['is_error'] == true)) {
        return;
      }
    }
    throw const _AiException(
        'I stopped after many steps so this does not get expensive. Write "continue" to go on.');
  }

  /// When a declined answer was continued by a fallback model, the first model's
  /// unfinished thinking and tool calls must not be sent back.
  static List<Map<String, dynamic>> _toEcho(
      List<Map<String, dynamic>> content) {
    final boundary = content.lastIndexWhere((b) => b['type'] == 'fallback');
    return [
      for (int i = 0; i < content.length; i++)
        if (i >= boundary ||
            content[i]['type'] == 'text' ||
            content[i]['type'] == 'fallback')
          content[i],
    ];
  }

  Future<Map<String, dynamic>> _runToolBlock(
      Map<String, dynamic> block, Map<String, String> badInputs) async {
    Map<String, dynamic> result(Object content, {bool failed = false}) => {
          'type': 'tool_result',
          'tool_use_id': block['id'],
          'content': content,
          if (failed) 'is_error': true,
        };

    final bad = badInputs[block['id']];
    if (bad != null) {
      return result(jsonEncode({'INVALID_JSON': bad}), failed: true);
    }
    if (stopped) return result('The user stopped this.', failed: true);

    final String name = block['name'];
    final input = Map<String, dynamic>.from(block['input'] as Map);
    final entry = AiChatEntry(describeTool(name, input), AiEntryKind.activity);
    entries.add(entry);
    notifyListeners();

    try {
      final checked = _checkInput(name, input);
      if (checked != null) throw ArgumentError(checked);

      final output = await Future.any<Object?>(
          [runTool(name, input), _stopSignal!.future.then((_) => null)]);
      if (output == null) return result('The user stopped this.', failed: true);
      return result(output is String ? _shorten(output) : output);
    } catch (ex, stack) {
      if (ex is! ArgumentError && ex is! StateError) {
        Log.warning('AI tool $name failed', ex, stack);
      }
      entry.text = '${entry.text} (did not work)';
      notifyListeners();
      final message = ex is ArgumentError
          ? '${ex.message}'
          : ex is StateError
              ? ex.message
              : ex.toString();
      return result(_shorten(message), failed: true);
    }
  }

  static String _shorten(String text) => text.length <= maxToolText
      ? text
      : '${text.substring(0, maxToolText)}\n[cut off: ${text.length - maxToolText} more characters. Ask for a smaller part.]';

  /// Inputs are streamed without a check by the server, so check them here
  String? _checkInput(String name, Map<String, dynamic> input) {
    Map<String, dynamic>? tool;
    for (final t in tools) {
      if (t['name'] == name) tool = t;
    }
    if (tool == null) return 'Unknown tool "$name"';

    final schema = tool['input_schema'] as Map;
    final properties = (schema['properties'] as Map?) ?? const {};
    for (final key in (schema['required'] as List?) ?? const []) {
      if (input[key] == null) return 'Missing "$key"';
    }
    for (final e in input.entries) {
      final property = properties[e.key];
      if (property == null) return 'Unknown input "${e.key}"';
      final value = e.value;
      if (value == null) continue;
      final ok = switch (property['type']) {
        'string' => value is String,
        'number' => value is num && value.isFinite,
        'boolean' => value is bool,
        'array' => value is List,
        _ => true,
      };
      if (!ok) return '"${e.key}" must be a ${property['type']}';
      final options = property['enum'] as List?;
      if (options != null && !options.contains(value)) {
        return '"${e.key}" must be one of ${options.join(', ')}';
      }
    }
    return null;
  }

  Future<_Reply> _requestWithRetry(String apiKey, AiModel model) async {
    for (int attempt = 0;; attempt++) {
      final response = await _post(apiKey, model);
      if (response.statusCode == 200) return _readStream(response, model);

      final body = await response.stream.bytesToString();
      final status = response.statusCode;
      if (attempt >= 2 || (status != 429 && status < 500)) {
        throw _AiException(_errorText(status, body));
      }
      final wait = int.tryParse(response.headers['retry-after'] ?? '');
      if (wait != null && wait > 60) {
        throw _AiException(_errorText(status, body));
      }
      await Future.any([
        Future.delayed(wait == null
            ? retryDelay * (attempt + 1)
            : Duration(seconds: wait)),
        _stopSignal!.future,
      ]);
      if (stopped) throw const _AiException('Stopped.');
    }
  }

  Future<http.StreamedResponse> _post(String apiKey, AiModel model) {
    // Haiku has no server side fallback for declined requests
    final useFallback = !model.id.contains('haiku');

    final request = http.Request(
        'POST', Uri.parse('https://api.anthropic.com/v1/messages'))
      ..headers.addAll({
        'content-type': 'application/json',
        'x-api-key': apiKey,
        'anthropic-version': '2026-10-21',
        if (useFallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
      })
      ..body = jsonEncode({
        'model': model.id,
        'max_tokens': 64000,
        'stream': true,
        'thinking': {'type': 'adaptive'},
        'output_config': {'effort': 'medium'},
        'cache_control': {'type': 'ephemeral'},
        if (useFallback) 'fallbacks': 'default',
        'system': systemPrompt,
        'tools': [
          for (final tool in tools) {...tool, 'eager_input_streaming': true},
        ],
        'messages': _messages,
      });
    return _client!.send(request).timeout(const Duration(minutes: 5));
  }

  Future<_Reply> _readStream(
      http.StreamedResponse response, AiModel model) async {
    final blocks = <int, Map<String, dynamic>>{};
    final partialInputs = <int, StringBuffer>{};
    final badInputs = <String, String>{};
    final usage = <String, dynamic>{};
    String? stopReason;
    bool finished = false;
    AiChatEntry? shown;

    // The server sends a ping every few seconds, so a long silence means it is gone
    final lines = response.stream
        .timeout(const Duration(minutes: 2))
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    try {
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final event = jsonDecode(line.substring(5)) as Map<String, dynamic>;
        final int index = event['index'] ?? 0;

        switch (event['type']) {
          case 'message_start':
            usage.addAll(event['message']?['usage'] ?? const {});
          case 'content_block_start':
            blocks[index] = Map<String, dynamic>.from(event['content_block']);
            shown = null;
          case 'content_block_delta':
            final delta = event['delta'] as Map<String, dynamic>;
            final block = blocks[index]!;
            switch (delta['type']) {
              case 'text_delta':
                block['text'] = '${block['text'] ?? ''}${delta['text']}';
                if (shown == null) {
                  shown = AiChatEntry('', AiEntryKind.assistant);
                  entries.add(shown);
                }
                shown.text = block['text'];
                notifyListeners();
              case 'thinking_delta':
                block['thinking'] =
                    '${block['thinking'] ?? ''}${delta['thinking']}';
              case 'signature_delta':
                block['signature'] =
                    '${block['signature'] ?? ''}${delta['signature']}';
              case 'input_json_delta':
                (partialInputs[index] ??= StringBuffer())
                    .write(delta['partial_json']);
            }
          case 'content_block_stop':
            final block = blocks[index];
            if (block != null && block['type'] == 'tool_use') {
              final raw = partialInputs[index]?.toString() ?? '';
              try {
                block['input'] = raw.trim().isEmpty
                    ? <String, dynamic>{}
                    : jsonDecode(raw) as Map<String, dynamic>;
              } catch (_) {
                block['input'] = <String, dynamic>{};
                badInputs[block['id']] = raw;
              }
            }
          case 'message_delta':
            stopReason = event['delta']?['stop_reason'] ?? stopReason;
            usage.addAll(event['usage'] ?? const {});
          case 'message_stop':
            finished = true;
          case 'error':
            throw _AiException(
                'Claude stopped with an error: ${event['error']?['message'] ?? 'unknown'}');
        }
      }
    } finally {
      // A stopped answer has to be paid too
      _addCost(usage, model);
    }
    if (!finished) {
      throw const _AiException(
          'The connection was cut in the middle of the answer. Try again.');
    }
    final order = blocks.keys.toList()..sort();
    return _Reply([
      for (final i in order)
        // The API rejects empty text blocks
        if (blocks[i]!['type'] != 'text' ||
            (blocks[i]!['text'] as String? ?? '').isNotEmpty)
          blocks[i]!
    ], stopReason, badInputs);
  }

  void _addCost(Map<String, dynamic> usage, AiModel model) {
    num count(String key) => usage[key] is num ? usage[key] : 0;
    double price = (count('input_tokens') * model.input +
            count('cache_creation_input_tokens') * model.input * 1.25 +
            count('cache_read_input_tokens') * model.cachedInput +
            count('output_tokens') * model.output) /
        1e6;
    // Haiku costs more for long chats
    final prompt = count('input_tokens') +
        count('cache_creation_input_tokens') +
        count('cache_read_input_tokens');
    if (model.id.contains('haiku') && prompt > 100000) price *= 5;
    cost += price;
    onCost?.call(price);
  }

  static String _errorText(int status, String body) {
    String detail = '';
    try {
      detail = jsonDecode(body)['error']['message'] ?? '';
    } catch (_) {
      // Not JSON, the status code is enough
    }

    switch (status) {
      case 401:
        return 'The API key was not accepted. Check it and enter it again.';
      case 429:
        return 'Too many requests right now. Wait a minute and try again.';
      case 529:
        return 'Claude is overloaded right now. Try again in a minute.';
      default:
        return 'Claude returned an error ($status). $detail';
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    stop();
    _disposed = true;
    super.dispose();
  }
}
