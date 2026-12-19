import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pathplanner/services/log.dart';

/// Models offered in the assistant panel (label -> model id)
const Map<String, String> aiModels = {
  'Opus 5.5 (best)': 'claude-opus-5-5',
  'Sonnet 5.5 (cheaper)': 'claude-sonnet-5-5',
  'Haiku 5.5 (cheapest)': 'claude-haiku-5-5',
};
const String defaultAiModel = 'claude-opus-5-5';

/// A line shown in the chat
class AiChatEntry {
  final String text;
  final bool fromUser;
  final bool isError;

  const AiChatEntry(this.text, {this.fromUser = false, this.isError = false});
}

/// Runs one tool and returns its result as text. Throwing reports an error to the model.
typedef AiToolRunner = Future<String> Function(
    String name, Map<String, dynamic> input);

class _AiException implements Exception {
  final String message;

  const _AiException(this.message);
}

/// A conversation with Claude through the Messages API, including the tool loop.
/// There is no official Dart SDK, so this talks to the HTTP API directly.
class AiSession extends ChangeNotifier {
  static const int _maxToolRounds = 12;

  final List<Map<String, dynamic>> tools;
  final String systemPrompt;
  final AiToolRunner runTool;
  final http.Client _client;

  final List<AiChatEntry> entries = [];

  /// The exact history sent to the API. Only ever appended to (or cut back to the
  /// state before a failed turn), so thinking blocks stay valid.
  final List<Map<String, dynamic>> _messages = [];
  String? _model;
  bool busy = false;
  bool _disposed = false;

  AiSession({
    required this.tools,
    required this.systemPrompt,
    required this.runTool,
    http.Client? client,
  }) : _client = client ?? http.Client();

  void clear() {
    if (busy) return;
    entries.clear();
    _messages.clear();
    notifyListeners();
  }

  Future<void> send(String text,
      {required String apiKey, required String model}) async {
    if (busy || text.trim().isEmpty) return;

    // Thinking from one model can't always be read by another, so start over
    if (_model != null && _model != model) _messages.clear();
    _model = model;

    final rollbackTo = _messages.length;
    busy = true;
    entries.add(AiChatEntry(text.trim(), fromUser: true));
    _messages.add({'role': 'user', 'content': text.trim()});
    notifyListeners();

    try {
      await _runLoop(apiKey.trim(), model);
    } catch (ex, stack) {
      _messages.removeRange(rollbackTo, _messages.length);
      final message = ex is _AiException
          ? ex.message
          : 'Could not reach Claude. Check your internet connection.';
      if (ex is! _AiException) Log.error('AI request failed', ex, stack);
      entries.add(AiChatEntry(message, isError: true));
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _runLoop(String apiKey, String model) async {
    for (int round = 0; round < _maxToolRounds; round++) {
      final response = await _request(apiKey, model);
      final content = (response['content'] as List).cast<dynamic>();
      final stopReason = response['stop_reason'];

      if (stopReason == 'refusal') {
        throw const _AiException('Claude declined to answer that request.');
      }
      if (stopReason == 'max_tokens') {
        throw const _AiException(
            'The answer got too long and was cut off. Try asking for less at once.');
      }

      _messages.add({'role': 'assistant', 'content': content});
      for (final block in content) {
        if (block['type'] == 'text' && (block['text'] as String).isNotEmpty) {
          entries.add(AiChatEntry(block['text']));
        }
      }
      notifyListeners();

      if (stopReason != 'tool_use') return;

      final results = <Map<String, dynamic>>[];
      for (final block in content) {
        if (block['type'] != 'tool_use') continue;

        String result;
        bool failed = false;
        try {
          result = await runTool(
              block['name'], Map<String, dynamic>.from(block['input'] as Map));
        } catch (ex) {
          result = ex.toString();
          failed = true;
        }
        results.add({
          'type': 'tool_result',
          'tool_use_id': block['id'],
          'content': result,
          if (failed) 'is_error': true,
        });
      }
      _messages.add({'role': 'user', 'content': results});
    }
    throw const _AiException(
        'Stopped after too many steps. Try a smaller request.');
  }

  Future<Map<String, dynamic>> _request(String apiKey, String model) async {
    // Haiku has no server side fallback for declined requests
    final useFallback = !model.contains('haiku');

    final response = await _client
        .post(
          Uri.parse('https://api.anthropic.com/v1/messages'),
          headers: {
            'content-type': 'application/json',
            'x-api-key': apiKey,
            'anthropic-version': '2026-10-21',
            if (useFallback)
              'anthropic-beta': 'server-side-fallback-2026-07-01',
          },
          body: jsonEncode({
            'model': model,
            'max_tokens': 16000,
            'thinking': {'type': 'adaptive'},
            'output_config': {'effort': 'medium'},
            'cache_control': {'type': 'ephemeral'},
            if (useFallback) 'fallbacks': 'default',
            'system': systemPrompt,
            'tools': tools,
            'messages': _messages,
          }),
        )
        .timeout(const Duration(minutes: 5));

    final body = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      throw _AiException(_errorText(response.statusCode, body));
    }
    return jsonDecode(body) as Map<String, dynamic>;
  }

  String _errorText(int status, String body) {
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
        return 'Too many requests right now. Wait a moment and try again.';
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
    _disposed = true;
    _client.close();
    super.dispose();
  }
}
