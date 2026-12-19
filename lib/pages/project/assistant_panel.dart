import 'package:flutter/material.dart';
import 'package:pathplanner/services/ai_session.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Chat side panel for the built in assistant
class AssistantPanel extends StatefulWidget {
  final AiSession session;
  final SharedPreferences prefs;
  final VoidCallback onClose;

  const AssistantPanel({
    super.key,
    required this.session,
    required this.prefs,
    required this.onClose,
  });

  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends State<AssistantPanel> {
  final _input = TextEditingController();
  final _keyInput = TextEditingController();
  final _scroll = ScrollController();

  String get _apiKey =>
      widget.prefs.getString(PrefsKeys.claudeApiKey)?.trim() ?? '';

  String get _model {
    final saved = widget.prefs.getString(PrefsKeys.aiModel);
    return aiModels.containsValue(saved) ? saved! : defaultAiModel;
  }

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.session.removeListener(_onChanged);
    _input.dispose();
    _keyInput.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _send([String? text]) {
    final message = text ?? _input.text;
    if (widget.session.busy || message.trim().isEmpty) return;
    _input.clear();
    widget.session.send(message, apiKey: _apiKey, model: _model);
  }

  Future<void> _saveKey() async {
    if (_keyInput.text.trim().isEmpty) return;
    await widget.prefs.setString(PrefsKeys.claudeApiKey, _keyInput.text.trim());
    _keyInput.clear();
    if (mounted) setState(() {});
  }

  Future<void> _removeKey() async {
    await widget.prefs.remove(PrefsKeys.claudeApiKey);
    widget.session.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Material(
      color: cs.surfaceContainerLow,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Assistant',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (_apiKey.isNotEmpty) ...[
                  IconButton(
                    tooltip: 'New chat',
                    onPressed:
                        widget.session.busy ? null : widget.session.clear,
                    icon: const Icon(Icons.add_comment_outlined, size: 18),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Assistant settings',
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    onSelected: (value) async {
                      if (value == 'remove') {
                        await _removeKey();
                      } else {
                        await widget.prefs.setString(PrefsKeys.aiModel, value);
                      }
                    },
                    itemBuilder: (context) => [
                      for (final model in aiModels.entries)
                        CheckedPopupMenuItem(
                          value: model.value,
                          checked: _model == model.value,
                          child: Text(model.key),
                        ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                          value: 'remove', child: Text('Remove API key')),
                    ],
                  ),
                ],
                IconButton(
                  tooltip: 'Close assistant',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: cs.outlineVariant),
          Expanded(child: _apiKey.isEmpty ? _buildKeySetup() : _buildChat()),
        ],
      ),
    );
  }

  Widget _buildKeySetup() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Paste your Claude API key to turn the assistant on.'),
        const SizedBox(height: 12),
        TextField(
          controller: _keyInput,
          obscureText: true,
          onSubmitted: (_) => _saveKey(),
          decoration: const InputDecoration(
            labelText: 'API key',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(onPressed: _saveKey, child: const Text('Save key')),
        TextButton(
          onPressed: () =>
              launchUrl(Uri.parse('https://platform.claude.com/settings/keys')),
          child: const Text('Get a key'),
        ),
        const SizedBox(height: 8),
        Text(
          'The API is paid per use, separately from a Claude subscription.\n\n'
          'The key is stored as plain text on this computer only, never in your '
          'project. Your questions and the paths and autos the assistant reads '
          'are sent to Anthropic.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildChat() {
    final cs = Theme.of(context).colorScheme;
    final entries = widget.session.entries;

    return Column(
      children: [
        Expanded(
          child: entries.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    const Text(
                        'I can check your paths and autos and build new ones. '
                        'I ask before creating anything.'),
                    const SizedBox(height: 12),
                    for (final example in const [
                      'Check all my autos for problems',
                      'Explain what each auto does',
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton(
                          onPressed: () => _send(example),
                          child: Text(example),
                        ),
                      ),
                  ],
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    return Align(
                      alignment: entry.fromUser
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: entry.isError
                              ? cs.errorContainer
                              : entry.fromUser
                                  ? cs.primary.withValues(alpha: 0.16)
                                  : cs.surfaceContainerHigh,
                        ),
                        child: SelectableText(entry.text),
                      ),
                    );
                  },
                ),
        ),
        if (widget.session.busy) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            controller: _input,
            minLines: 1,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: 'Ask or describe a path...',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: 'Send',
                onPressed: widget.session.busy ? null : () => _send(),
                icon: const Icon(Icons.send_rounded),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
