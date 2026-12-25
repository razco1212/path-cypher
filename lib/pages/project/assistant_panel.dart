import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:pathplanner/pages/project/assistant_card.dart';
import 'package:pathplanner/robot_features/feature.dart';
import 'package:pathplanner/services/ai/ai_answer.dart';
import 'package:pathplanner/services/ai/ai_session.dart';
import 'package:pathplanner/services/ai/ai_spending.dart';
import 'package:pathplanner/services/voice_input.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/util/wpimath/geometry.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Questions offered in an empty chat: label -> what is sent
const Map<String, String> assistantSuggestions = {
  'Check all my autos':
      'Check all my autos and paths for problems, and tell me what to fix first.',
  'Review my last run':
      'Look at the last recorded run. How well did the robot follow the path, and what should we change?',
  'Read the newest robot log':
      'Read the newest robot log. What went wrong, and what should we change?',
  'Test an auto in the simulator':
      'Run one of my autos in the simulator and tell me if it works. If it is not clear which one, ask me.',
  'Make my autos faster':
      'Where do my autos lose time? Suggest changes that make them faster and are safe for our robot.',
  'Check the code against my autos':
      'Check that every command my autos and paths use is registered in the robot code, and look for problems in our auto code.',
  'What do you think of this path?':
      'Look at my screen and tell me what you think of the path or auto that is open.',
};

/// Chat side panel for the built in assistant
class AssistantPanel extends StatefulWidget {
  final AiSession session;
  final SharedPreferences prefs;
  final VoidCallback onClose;
  final void Function(String path) onLogAdded;

  /// What the last change was, if it can be undone
  final String? undoLabel;
  final VoidCallback onUndo;

  final FieldImage fieldImage;
  final Size robotSize;
  final List<Feature> robotFeatures;
  final List<Translation2d> Function(String path) pathPoints;
  final void Function(AiCard card) onShowCard;

  /// Names that the speech recognition should know
  final List<String> Function() voiceNames;

  const AssistantPanel({
    super.key,
    required this.session,
    required this.prefs,
    required this.onClose,
    required this.onLogAdded,
    required this.onUndo,
    required this.fieldImage,
    required this.robotSize,
    required this.robotFeatures,
    required this.pathPoints,
    required this.onShowCard,
    required this.voiceNames,
    this.undoLabel,
  });

  @override
  State<AssistantPanel> createState() => AssistantPanelState();
}

class AssistantPanelState extends State<AssistantPanel> {
  final _input = TextEditingController();
  final _keyInput = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();

  /// Long texts and lists of steps that the user opened
  final Set<AiChatEntry> _expanded = {};
  AiChatEntry? _lastAnswer;

  AiSession get _session => widget.session;
  VoiceInput get _voice => VoiceInput.instance;

  String get _apiKey =>
      widget.prefs.getString(PrefsKeys.claudeApiKey)?.trim() ?? '';

  AiModel get _model => aiModelById(widget.prefs.getString(PrefsKeys.aiModel));

  @override
  void initState() {
    super.initState();
    _session.addListener(_onChanged);
    _voice.addListener(_onVoiceChanged);
    _lastAnswer = _newestAnswer;
    _scrollDown(always: true);
  }

  @override
  void dispose() {
    _session.removeListener(_onChanged);
    _voice.removeListener(_onVoiceChanged);
    _voice.cancel();
    _input.dispose();
    _inputFocus.dispose();
    _keyInput.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});

    final answer = _newestAnswer;
    if (answer == null || identical(answer, _lastAnswer)) {
      _scrollDown();
      return;
    }
    _lastAnswer = answer;
    // Mark it right away if that path is on the screen
    for (final card in answer.cards) {
      if (card.notes.isNotEmpty) {
        FieldNotes.shown.value = FieldNotes(card.notes, card.path);
        break;
      }
    }
    // Start reading at the first card, not at the last one
    _scrollDown(always: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final card = GlobalObjectKey(answer).currentContext?.findRenderObject();
        // Only the chat: Scrollable.ensureVisible would also scroll the pages of the app
        if (card != null && _scroll.hasClients) {
          _scroll.position.ensureVisible(card);
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  AiChatEntry? get _newestAnswer {
    for (final entry in _session.entries.reversed) {
      if (entry.kind == AiEntryKind.answer) return entry;
    }
    return null;
  }

  /// What was in the question box before the user started to talk
  String _beforeVoice = '';

  void _onVoiceChanged() {
    if (!mounted) return;
    if (_voice.state == VoiceState.listening && _voice.liveText.isNotEmpty) {
      _showSpoken(_voice.liveText);
    }
    setState(() {});
  }

  void _showSpoken(String text) {
    final all = _beforeVoice.isEmpty ? text : '$_beforeVoice $text';
    if (_input.text == all) return;
    _input.value = TextEditingValue(
        text: all, selection: TextSelection.collapsed(offset: all.length));
  }

  /// Listens to the user, or writes down what was said if it already is listening
  Future<void> startVoice() async {
    if (_apiKey.isEmpty || !VoiceInput.available) return;
    _inputFocus.requestFocus();
    try {
      switch (_voice.state) {
        case VoiceState.idle:
          final size = await VoiceInput.downloadSize();
          if (size > 0) {
            if (await _askForDownload(size)) await _voice.install();
            // Don't start to listen by surprise after a long download
            return;
          }
          if (!mounted) return;
          _beforeVoice = _input.text.trimRight();
          _voice.start(names: widget.voiceNames(), onLimit: startVoice);
        case VoiceState.listening:
          final text = await _voice.finish(names: widget.voiceNames());
          if (!mounted) return;
          _showSpoken(text);
          _inputFocus.requestFocus();
        case VoiceState.downloading || VoiceState.writing:
          break;
      }
    } on StateError catch (ex) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ex.message)));
    }
  }

  Future<bool> _askForDownload(int megabytes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Talk to the assistant'),
          content: Text(
              'This needs one download of $megabytes MB (for Whisper, a free '
              'speech program). After that it works in English, costs nothing, and '
              'your voice never leaves this computer.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('No'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Download'),
            ),
          ],
        ),
      ) ??
      false;

  /// Follow the answer, unless the user scrolled up to read something
  void _scrollDown({bool always = false}) {
    final follow = always ||
        !_scroll.hasClients ||
        _scroll.position.maxScrollExtent - _scroll.position.pixels < 80;
    if (!follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _send([String? text]) {
    // Enter while talking means "I'm done". The text can be checked before it is sent.
    if (text == null && _voice.state != VoiceState.idle) {
      if (_voice.state == VoiceState.listening) startVoice();
      return;
    }
    final message = text ?? _input.text;
    if (_session.busy || message.trim().isEmpty) return;
    if (text == null) _input.clear();
    FieldNotes.shown.value = null;
    _session.send(message, apiKey: _apiKey, model: _model.id);
    _scrollDown(always: true);
  }

  Future<void> _addLog() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Robot log', extensions: ['wpilog'])
    ]);
    if (file == null || !mounted) return;
    widget.onLogAdded(file.path);
    setState(() => _input.text =
        'Read the robot log ${file.name}. What went wrong, and what should we change?');
  }

  Future<void> _saveKey() async {
    if (_keyInput.text.trim().isEmpty) return;
    await widget.prefs.setString(PrefsKeys.claudeApiKey, _keyInput.text.trim());
    _keyInput.clear();
    if (mounted) setState(() {});
  }

  Future<void> _removeKey() async {
    await widget.prefs.remove(PrefsKeys.claudeApiKey);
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
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (_session.cost > 0)
                  Tooltip(
                    message: 'Estimated price of this chat.\nThis month: '
                        '~${AiSpending.format(AiSpending.inMonth(widget.prefs, DateTime.now()))}',
                    child: Text(
                      _session.cost < 0.01
                          ? '< \$0.01'
                          : '~\$${_session.cost.toStringAsFixed(2)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (_apiKey.isNotEmpty) ...[
                  IconButton(
                    tooltip: 'New chat',
                    onPressed: _session.busy
                        ? null
                        : () {
                            FieldNotes.shown.value = null;
                            _session.clear();
                          },
                    icon: const Icon(Icons.add_comment_outlined, size: 18),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Assistant settings',
                    enabled: !_session.busy,
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    onSelected: (value) async {
                      if (value == 'remove') {
                        await _removeKey();
                      } else {
                        await widget.prefs.setString(PrefsKeys.aiModel, value);
                        if (mounted) setState(() {});
                      }
                    },
                    itemBuilder: (context) => [
                      for (final model in aiModels)
                        CheckedPopupMenuItem(
                          value: model.id,
                          checked: _model.id == model.id,
                          child: Text(model.label),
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
          'You pay Anthropic for each use, separately from a Claude '
          'subscription. The price of each chat is shown at the top.\n\n'
          'The key is stored as plain text on this computer only, never in your '
          'project. Your questions, and the paths, logs, robot code and '
          'pictures of this window that the assistant looks at, are sent to '
          'Anthropic.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  /// What the assistant looked at: the newest step while it works, then one line
  Widget _buildSteps(List<AiChatEntry> steps, bool working) {
    if (steps.length == 1 || working) return _buildStep(steps.last);

    final cs = Theme.of(context).colorScheme;
    final open = _expanded.contains(steps.first);
    return Column(
      children: [
        InkWell(
          onTap: () => setState(() => open
              ? _expanded.remove(steps.first)
              : _expanded.add(steps.first)),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8, left: 4),
            child: Row(
              children: [
                Icon(Icons.bolt_rounded, size: 14, color: cs.primary),
                const SizedBox(width: 6),
                Text('${steps.length} steps',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
                Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
        if (open) ...steps.map(_buildStep),
      ],
    );
  }

  Widget _buildStep(AiChatEntry entry) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4),
      child: Row(
        children: [
          Icon(Icons.bolt_rounded, size: 14, color: cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(entry.text,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }

  Widget _buildEntry(AiChatEntry entry) {
    final cs = Theme.of(context).colorScheme;

    if (entry.kind == AiEntryKind.answer) {
      return Column(
        key: GlobalObjectKey(entry),
        children: [
          for (final card in entry.cards)
            AssistantCard(
              card: card,
              fieldImage: widget.fieldImage,
              robotSize: widget.robotSize,
              robotFeatures: widget.robotFeatures,
              path:
                  card.path == null ? const [] : widget.pathPoints(card.path!),
              onShow: () => widget.onShowCard(card),
              onFix: _session.busy || card.fix == null
                  ? null
                  : () => _send(card.fix),
            ),
        ],
      );
    }

    // Long texts are hard to read, so show the start and let the user ask for the rest
    final long = entry.kind == AiEntryKind.assistant && entry.text.length > 400;
    final cut = long && !_expanded.contains(entry);
    final text =
        cut ? '${entry.text.substring(0, 300).trimRight()}...' : entry.text;

    final fromUser = entry.kind == AiEntryKind.user;
    return Align(
      alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: entry.kind == AiEntryKind.error
              ? cs.errorContainer
              : fromUser
                  ? cs.primary.withValues(alpha: 0.16)
                  : cs.surfaceContainerHigh,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              text,
              textDirection: RegExp(r'[\u0590-\u05FF]').hasMatch(entry.text)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: entry.kind == AiEntryKind.error
                  ? TextStyle(color: cs.onErrorContainer)
                  : null,
            ),
            if (long)
              TextButton(
                onPressed: () => setState(
                    () => cut ? _expanded.add(entry) : _expanded.remove(entry)),
                child: Text(cut ? 'Show more' : 'Show less'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildChat() {
    final cs = Theme.of(context).colorScheme;
    final listening = _voice.state == VoiceState.listening;
    final entries = _session.entries;
    // Steps that follow each other are shown as one
    final groups = <List<AiChatEntry>>[];
    for (final entry in entries) {
      if (entry.kind == AiEntryKind.activity &&
          groups.isNotEmpty &&
          groups.last.first.kind == AiEntryKind.activity) {
        groups.last.add(entry);
      } else {
        groups.add([entry]);
      }
    }

    return Column(
      children: [
        Expanded(
          child: entries.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    const Text(
                        'I can build and change paths and autos, read robot logs '
                        'and code, and test autos in the simulator. I show you '
                        'every change before it is made.'),
                    const SizedBox(height: 12),
                    for (final e in assistantSuggestions.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton(
                          onPressed: () => _send(e.value),
                          child: Text(e.key, textAlign: TextAlign.center),
                        ),
                      ),
                  ],
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  // Enough to scroll back to the start of an answer
                  cacheExtent: 2500,
                  itemCount: groups.length,
                  itemBuilder: (context, i) => groups[i].first.kind ==
                          AiEntryKind.activity
                      ? _buildSteps(
                          groups[i], _session.busy && i == groups.length - 1)
                      : _buildEntry(groups[i].first),
                ),
        ),
        if (_session.busy || _voice.state == VoiceState.writing)
          const LinearProgressIndicator(minHeight: 2),
        if (_voice.state == VoiceState.downloading)
          LinearProgressIndicator(minHeight: 2, value: _voice.progress),
        if (widget.undoLabel != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: _session.busy ? null : widget.onUndo,
                icon: const Icon(Icons.undo_rounded, size: 18),
                label: Text('Undo change to ${widget.undoLabel}',
                    overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            controller: _input,
            focusNode: _inputFocus,
            minLines: 1,
            maxLines: 5,
            textInputAction: TextInputAction.send,
            // Not final yet while it is grey
            readOnly: listening || _voice.state == VoiceState.writing,
            style: listening || _voice.state == VoiceState.writing
                ? TextStyle(color: cs.onSurfaceVariant)
                : null,
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: switch (_voice.state) {
                VoiceState.idle => 'Ask anything...',
                VoiceState.downloading =>
                  'Downloading speech... ${(_voice.progress * 100).round()}%',
                VoiceState.listening => _voice.hearsSomething
                    ? 'Listening... Ctrl+D when done'
                    : 'I can\'t hear you. Is the microphone on?',
                VoiceState.writing => 'Writing it down...',
              },
              border: const OutlineInputBorder(),
              prefixIcon: IconButton(
                tooltip: 'Add a robot log',
                onPressed: _addLog,
                icon: const Icon(Icons.attach_file_rounded),
              ),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (VoiceInput.available)
                    IconButton(
                      tooltip: listening ? 'Done (Ctrl+D)' : 'Talk (Ctrl+D)',
                      onPressed: startVoice,
                      color: listening ? cs.error : null,
                      icon: Icon(
                          listening ? Icons.stop_rounded : Icons.mic_rounded),
                    ),
                  _session.busy
                      ? IconButton(
                          tooltip: 'Stop',
                          onPressed: _session.stop,
                          icon: const Icon(Icons.stop_circle_outlined),
                        )
                      : IconButton(
                          tooltip: 'Send',
                          onPressed: _send,
                          icon: const Icon(Icons.send_rounded),
                        ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
