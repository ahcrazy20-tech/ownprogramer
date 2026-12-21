import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../app/l10n.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../domain/agent/context_monitor.dart';
import '../../domain/chat.dart';
import '../../domain/chat_export.dart';
import '../../domain/cloud/scheduled_task.dart';
import '../../domain/entities.dart';
import '../../domain/routing/router.dart';
import '../../domain/tools/tool_defs.dart';
import '../common/code_view.dart';
import '../common/model_picker.dart';
import '../prs/test_apk_action.dart';
import '../studio/studio_screen.dart';
import 'approval_card.dart';
import 'question_card.dart';
import 'chat_controller.dart';
import 'context_monitor_bar.dart';
import 'live_plan_bar.dart';
import 'supervisor_dialog.dart';
import 'templates.dart';
import 'thread_sheet.dart';
import 'trace_screen.dart';
import 'notes_screen.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _speech = SpeechToText();
  bool _speechReady = false;
  bool _listening = false;
  bool _suggestCloud = false;
  bool _cloudDismissed = false;

  RepoRef get _ref => widget.repo.ref;

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
  }

  void _onInputChanged() {
    final text = _input.text;
    final suggest = TaskClassifier.shouldSuggestCloud(text);
    if (text.trim().isEmpty && (_cloudDismissed || _suggestCloud)) {
      setState(() {
        _cloudDismissed = false;
        _suggestCloud = false;
      });
    } else if (suggest != _suggestCloud) {
      setState(() => _suggestCloud = suggest);
    }
  }

  @override
  void dispose() {
    _input.removeListener(_onInputChanged);
    _input.dispose();
    _scroll.dispose();
    _speech.cancel();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
      }
    });
  }

  final List<String> _images = [];

  void _send() {
    final t = _input.text;
    if (t.trim().isEmpty && _images.isEmpty) return;
    final imgs = List<String>.of(_images);
    _input.clear();
    setState(() {
      _images.clear();
      _suggestCloud = false;
      _cloudDismissed = false;
    });
    ref.read(chatControllerProvider(_ref).notifier).send(t, images: imgs);
  }

  Future<void> _pickImage() async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1280,
      imageQuality: 70,
    );
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() => _images.add(base64Encode(bytes)));
  }

  Future<void> _pickTemplate() async {
    final s = S.of(context);
    final t = await showModalBottomSheet<TaskTemplate>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                s.templates,
                style: Theme.of(c).textTheme.titleMedium,
              ),
            ),
            for (final t in taskTemplates)
              ListTile(
                leading: Text(t.icon, style: const TextStyle(fontSize: 22)),
                title: Text(s.isAr ? t.ar : t.en),
                onTap: () => Navigator.pop(c, t),
              ),
          ],
        ),
      ),
    );
    if (t == null || !mounted) return;
    ref
        .read(chatControllerProvider(_ref).notifier)
        .send(s.isAr ? t.promptAr : t.promptEn);
  }

  Future<void> _toggleVoice() async {
    final s = S.of(context);
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    if (!_speechReady) {
      _speechReady = await _speech.initialize(
        onStatus: (st) {
          if ((st == 'done' || st == 'notListening') && mounted) {
            setState(() => _listening = false);
          }
        },
        onError: (_) {
          if (mounted) setState(() => _listening = false);
        },
      );
    }
    if (!_speechReady) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.voiceUnavailable)));
      }
      return;
    }
    final isAr = ref.read(settingsProvider).languageCode == 'ar';
    setState(() => _listening = true);
    await _speech.listen(
      listenOptions: SpeechListenOptions(localeId: isAr ? 'ar_EG' : 'en_US'),
      onResult: (r) {
        _input.text = r.recognizedWords;
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final st = ref.watch(chatControllerProvider(_ref));
    final ctrl = ref.read(chatControllerProvider(_ref).notifier);
    final settings = ref.watch(settingsProvider);
    ref.listen(chatControllerProvider(_ref), (_, _) => _scrollDown());

    final items = _buildItems(context, st, s);
    final budget = settings.tokenBudget;
    final ctxBudget = budget > 0 ? budget : 32000;
    final ctxStats = ContextMonitor.measure(
      st.messages,
      budgetTokens: ctxBudget,
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.repo.name, style: const TextStyle(fontSize: 16)),
            Text(
              [
                if (settings.leaderMode) ...[
                  '${s.leaderRole}: ${_shortModel(settings, settings.leaderChain)}',
                ],
                '${s.workerRole}: ${st.modelId == 'auto' ? _shortModel(settings, settings.workerChain) : settings.modelById(st.modelId).label}',
                if (st.branch != null) st.branch!,
                budget > 0
                    ? '${st.chatTokens}/$budget'
                    : s.tokens(st.chatTokens),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: s.isAr ? 'استوديو RepoPilot' : 'Studio',
            icon: const Icon(Icons.auto_awesome_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => StudioScreen(repo: widget.repo),
              ),
            ),
          ),
          IconButton(
            tooltip: s.isAr ? 'المحادثات' : 'Threads',
            icon: const Icon(Icons.forum_outlined),
            onPressed: () => showThreadsSheet(context, ref, _ref),
          ),
          PopupMenuButton<String>(
            tooltip: s.model,
            icon: const Icon(Icons.smart_toy_outlined),
            initialValue: st.modelId,
            onSelected: (id) {
              if (id.startsWith('pick:')) {
                chooseModelFor(
                  context,
                  ref,
                  settings.modelById(id.substring(5)),
                );
              } else {
                ctrl.setModel(id);
              }
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: 'auto',
                checked: st.modelId == 'auto',
                child: Text(s.autoRouter),
              ),
              for (final m in settings.models)
                if (!m.id.startsWith('lead-'))
                  CheckedPopupMenuItem(
                    value: m.id,
                    checked: m.id == st.modelId,
                    child: Text(
                      m.model.isEmpty ? m.label : '${m.label} · ${m.model}',
                    ),
                  ),
              if (st.modelId != 'auto') const PopupMenuDivider(),
              if (st.modelId != 'auto')
                PopupMenuItem(
                  value: 'pick:${st.modelId}',
                  child: Text(
                    s.chooseModelFor(settings.modelById(st.modelId).label),
                  ),
                ),
            ],
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'notes') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NotesScreen(repo: widget.repo.ref),
                  ),
                );
              } else if (v == 'trace') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TraceScreen(lines: ctrl.traceLines),
                  ),
                );
              } else if (v == 'clear') {
                ctrl.clear();
              } else if (v == 'claude') {
                showSupervisorDialog(context, ref, widget.repo.ref);
              } else if (v == 'cloud') {
                _askCloudTask(s, ctrl);
              } else if (v == 'schedule') {
                _askSchedule(s, ctrl);
              } else if (v == 'export') {
                final st = ref.read(chatControllerProvider(_ref));
                Clipboard.setData(
                  ClipboardData(
                    text: exportChatMarkdown(
                      st.messages,
                      repo: _ref.fullName,
                      branch: st.branch,
                      prNumber: st.prNumber,
                    ),
                  ),
                );
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(s.chatCopied)));
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'trace', child: Text(s.runSteps)),
              PopupMenuItem(value: 'notes', child: Text(s.repoNotes)),
              PopupMenuItem(value: 'claude', child: Text(s.claudeSupervisor)),
              PopupMenuItem(value: 'cloud', child: Text(s.cloudAgent)),
              PopupMenuItem(value: 'schedule', child: Text(s.scheduleTask)),
              PopupMenuItem(value: 'export', child: Text(s.exportChat)),
              PopupMenuItem(value: 'clear', child: Text(s.clearChat)),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          LivePlanBar(items: st.planItems),
          ContextMonitorBar(
            stats: ctxStats,
            disabled: st.running,
            onCompress: () => ctrl.compressContext(budgetTokens: ctxBudget),
          ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        s.emptyChatHint,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Theme.of(context).hintColor),
                      ),
                    ),
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    children: items,
                  ),
          ),
          if (st.running)
            LinearProgressIndicator(
              minHeight: 2,
              value: st.pending != null ? 0 : null,
            ),
          if (st.prNumber != null)
            _PrBar(repo: _ref, number: st.prNumber!, busy: st.running),
          _composer(context, st, ctrl, s),
        ],
      ),
    );
  }

  Future<void> _askCloudTask(S s, ChatController ctrl) async {
    final c = TextEditingController();
    final task = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(s.cloudAgent),
        content: TextField(
          controller: c,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(hintText: s.cloudTaskHint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text),
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    if (task != null && task.trim().isNotEmpty) await ctrl.runInCloud(task);
  }

  Future<void> _askSchedule(S s, ChatController ctrl) async {
    final c = TextEditingController();
    var freq = ScheduleFrequency.weekly;
    final task = await showDialog<ScheduledTask>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: Text(s.scheduleTask),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: c,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(hintText: s.scheduleHint),
              ),
              const SizedBox(height: 8),
              SegmentedButton<ScheduleFrequency>(
                segments: [
                  ButtonSegment(
                    value: ScheduleFrequency.daily,
                    label: Text(s.daily),
                  ),
                  ButtonSegment(
                    value: ScheduleFrequency.weekly,
                    label: Text(s.weekly),
                  ),
                ],
                selected: {freq},
                onSelectionChanged: (v) => setLocal(() => freq = v.first),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                d,
                ScheduledTask(task: c.text, frequency: freq, hourUtc: 3),
              ),
              child: Text(s.confirm),
            ),
          ],
        ),
      ),
    );
    if (task != null && task.task.trim().isNotEmpty) {
      await ctrl.scheduleTask(task);
    }
  }

  List<Widget> _buildItems(BuildContext context, ChatState st, S s) {
    final out = <Widget>[];
    final results = {
      for (final m in st.messages)
        if (m.role == ChatRole.tool && m.toolCallId != null) m.toolCallId!: m,
    };
    for (final m in st.messages) {
      switch (m.role) {
        case ChatRole.user:
          if (m.hidden) break;
          out.add(
            _Bubble(
              text: m.imageCount > 0
                  ? '📷 ×${m.imageCount}\n${m.text}'
                  : m.text,
              mine: true,
            ),
          );
        case ChatRole.assistant:
          if (m.text.trim().isNotEmpty) {
            out.add(_Bubble(text: m.text, mine: false));
          }
          for (final c in m.toolCalls) {
            out.add(
              ToolCard(
                call: c,
                result: results[c.id],
                running: st.currentTool?.id == c.id,
              ),
            );
          }
        case ChatRole.tool:
          break;
        case ChatRole.note:
          out.add(_NoteCard(text: m.text));
      }
    }
    if (st.streaming.isNotEmpty) {
      out.add(_Bubble(text: st.streaming, mine: false));
    }
    if (st.running &&
        st.streaming.isEmpty &&
        st.currentTool == null &&
        st.pending == null &&
        st.asking == null) {
      out.add(
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            s.thinking,
            style: TextStyle(color: Theme.of(context).hintColor),
          ),
        ),
      );
    }
    if (st.notice != null) {
      out.add(_Info(icon: Icons.swap_horiz, text: s.switchedModel(st.notice!)));
    }
    final p = st.pending;
    if (p != null) {
      out.add(
        ApprovalCard(
          key: ValueKey(p.hashCode),
          request: p.request,
          onDecision: ref
              .read(chatControllerProvider(_ref).notifier)
              .resolveApproval,
        ),
      );
    }
    final q = st.asking;
    if (q != null) {
      out.add(
        QuestionCard(
          key: ValueKey(q.hashCode),
          question: q.question,
          options: q.options,
          onAnswer: ref
              .read(chatControllerProvider(_ref).notifier)
              .answerQuestion,
        ),
      );
    }
    if (st.limitReached && !st.running) {
      out.add(
        Card(
          child: ListTile(
            leading: const Icon(Icons.pause_circle_outline),
            title: Text(s.limitReached(15)),
            trailing: FilledButton(
              onPressed: () => ref
                  .read(chatControllerProvider(_ref).notifier)
                  .send('continue'),
              child: Text(s.continueWork),
            ),
          ),
        ),
      );
    }
    final err = st.error;
    if (err != null) {
      out.add(_errorCard(context, err, s));
    } else if (st.interrupted && !st.running) {
      out.add(_resumeCard(context, s));
    }
    return out;
  }

  /// The saved chat stopped in the middle of a task: offer to continue it.
  Widget _resumeCard(BuildContext context, S s) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.interruptedTitle,
              style: TextStyle(
                color: scheme.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s.interruptedBody,
              style: TextStyle(color: scheme.onSecondaryContainer, fontSize: 12),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: ref.read(chatControllerProvider(_ref).notifier).retry,
              icon: const Icon(Icons.play_arrow),
              label: Text(s.resumeTask),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard(BuildContext context, ChatError err, S s) {
    final scheme = Theme.of(context).colorScheme;
    final ctrl = ref.read(chatControllerProvider(_ref).notifier);
    final settings = ref.read(settingsProvider);
    final title = switch (err.kind) {
      ChatErrorKind.quota => s.quotaTitle,
      ChatErrorKind.budget => s.budgetReached,
      ChatErrorKind.model => s.modelUnavailable,
      _ => s.error(err.message),
    };
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (err.kind == ChatErrorKind.quota) ...[
              const SizedBox(height: 4),
              Text(
                s.quotaHelp,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ],
            if (err.kind == ChatErrorKind.budget) ...[
              const SizedBox(height: 4),
              Text(
                s.raiseBudget,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ],
            if (err.kind == ChatErrorKind.quota ||
                err.kind == ChatErrorKind.auth ||
                err.kind == ChatErrorKind.model)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  err.message,
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontSize: 12,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (err.kind != ChatErrorKind.budget)
                  FilledButton.tonal(
                    onPressed: ctrl.retry,
                    child: Text(s.retry),
                  ),
                if (err.kind == ChatErrorKind.model)
                  FilledButton(
                    onPressed: () async {
                      final cur = ref
                          .read(settingsProvider)
                          .modelById(
                            ref.read(chatControllerProvider(_ref)).modelId,
                          );
                      final picked = await chooseModelFor(context, ref, cur);
                      if (picked != null) ctrl.retry();
                    },
                    child: Text(
                      s.chooseModelFor(
                        settings
                            .modelById(
                              ref.read(chatControllerProvider(_ref)).modelId,
                            )
                            .label,
                      ),
                    ),
                  ),
                if (err.kind == ChatErrorKind.quota ||
                    err.kind == ChatErrorKind.auth)
                  for (final m in settings.models.where(
                    (m) =>
                        m.id != ref.read(chatControllerProvider(_ref)).modelId,
                  ))
                    OutlinedButton(
                      onPressed: () {
                        ctrl.setModel(m.id);
                        ctrl.retry();
                      },
                      child: Text(m.label),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _composer(
    BuildContext context,
    ChatState st,
    ChatController ctrl,
    S s,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_suggestCloud && !_cloudDismissed && !st.running)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Material(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.cloud_outlined,
                          size: 18,
                          color: scheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.suggestCloud,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSecondaryContainer),
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: () {
                            final text = _input.text.trim();
                            if (text.isEmpty) return;
                            _input.clear();
                            setState(() {
                              _suggestCloud = false;
                              _cloudDismissed = false;
                            });
                            ctrl.runInCloud(text);
                          },
                          child: Text(s.runInCloudShort),
                        ),
                        IconButton(
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close),
                          onPressed: () =>
                              setState(() => _cloudDismissed = true),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (st.queue.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 6,
                  children: [
                    Text(
                      s.queuedN(st.queue.length),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    for (var i = 0; i < st.queue.length; i++)
                      InputChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            st.queue[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        onDeleted: () => ctrl.removeQueued(i),
                      ),
                  ],
                ),
              ),
            if (_images.isNotEmpty)
              SizedBox(
                height: 64,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < _images.length; i++)
                      Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(4),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.memory(
                                base64Decode(_images[i]),
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                          PositionedDirectional(
                            top: -4,
                            end: -4,
                            child: IconButton(
                              iconSize: 16,
                              icon: const Icon(Icons.cancel),
                              onPressed: () =>
                                  setState(() => _images.removeAt(i)),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 6,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      hintText: _listening
                          ? s.listening
                          : (st.running ? s.queueHint : s.typeMessage),
                      border: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(24)),
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: s.templates,
                  icon: const Icon(Icons.bolt_outlined),
                  onPressed: _pickTemplate,
                ),
                IconButton(
                  tooltip: s.attachImage,
                  icon: const Icon(Icons.image_outlined),
                  onPressed: st.running ? null : _pickImage,
                ),
                IconButton(
                  tooltip: s.listening,
                  icon: Icon(
                    _listening ? Icons.mic : Icons.mic_none,
                    color: _listening
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  onPressed: st.running ? null : _toggleVoice,
                ),
                if (st.running)
                  IconButton(
                    tooltip: s.stop,
                    icon: const Icon(Icons.stop),
                    onPressed: ctrl.stop,
                  ),
                IconButton.filled(
                  tooltip: 'Send',
                  icon: const Icon(Icons.send),
                  onPressed: _send,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Merge bar: CI status of the chat's PR and an in-app merge button.
String _shortModel(AppSettings s, List<String> chain) {
  for (final id in chain) {
    if (s.models.any((m) => m.id == id)) return s.modelById(id).label;
  }
  return '-';
}

class _PrBar extends ConsumerStatefulWidget {
  const _PrBar({required this.repo, required this.number, required this.busy});
  final RepoRef repo;
  final int number;
  final bool busy;
  @override
  ConsumerState<_PrBar> createState() => _PrBarState();
}

class _PrBarState extends ConsumerState<_PrBar> {
  Timer? _timer;
  bool _merging = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      ref.invalidate(prBarProvider((widget.repo, widget.number)));
      ref.invalidate(claudeFeedbackProvider((widget.repo, widget.number)));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _merge(S s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(s.mergeConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _merging = true);
    try {
      await ref
          .read(chatControllerProvider(widget.repo).notifier)
          .mergeOpenPr();
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _merging = false);
        ref.invalidate(prBarProvider((widget.repo, widget.number)));
      }
    }
  }

  Future<void> _rollback(S s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(s.rollbackConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _merging = true);
    try {
      await ref
          .read(chatControllerProvider(widget.repo).notifier)
          .rollbackMerged();
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _merging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final data = ref.watch(prBarProvider((widget.repo, widget.number)));
    final info = data.value;
    if (info == null) return const SizedBox.shrink();
    final (pr, ci) = info;
    final ciText = switch (ci) {
      CiState.success => s.ciPassing,
      CiState.failure => s.ciFailing,
      CiState.pending => s.ciWaiting,
      CiState.none => s.ciNone,
    };
    final bar = Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                pr.merged
                    ? '${s.prBarTitle(pr.number)} · ${s.mergedOk}'
                    : pr.isOpen
                    ? '${s.prBarTitle(pr.number)} · $ciText'
                    : '${s.prBarTitle(pr.number)} · ${s.stateClosed}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (pr.isOpen && ci == CiState.failure)
              IconButton(
                tooltip: s.isAr ? 'إصلاح CI تلقائيًا' : 'Auto-Fix CI Loop',
                icon: const Icon(Icons.healing_outlined),
                onPressed: (_merging || widget.busy)
                    ? null
                    : () => ref
                        .read(chatControllerProvider(widget.repo).notifier)
                        .autoFixOpenPr(),
              ),
            if (pr.isOpen && ci == CiState.success)
              IconButton(
                tooltip: s.testBuild,
                icon: const Icon(Icons.android),
                onPressed: (_merging || widget.busy)
                    ? null
                    : () => downloadAndInstallPrApk(
                        context: context,
                        ref: ref,
                        repo: widget.repo,
                        headSha: pr.headSha,
                      ),
              ),
            if (pr.merged)
              OutlinedButton.icon(
                icon: const Icon(Icons.undo),
                label: Text(s.rollback),
                onPressed: (_merging || widget.busy)
                    ? null
                    : () => _rollback(s),
              ),
            if (pr.isOpen)
              FilledButton.icon(
                icon: const Icon(Icons.merge),
                label: Text(s.mergeNow),
                onPressed: (_merging || widget.busy || ci == CiState.failure)
                    ? null
                    : () => _merge(s),
              ),
          ],
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [bar, _claudeRow(context, s, pr)],
    );
  }

  Future<void> _askClaude(S s) async {
    await ref
        .read(chatControllerProvider(widget.repo).notifier)
        .askClaude('requested by the user from the app');
  }

  Future<void> _sendFeedback(S s, String feedback) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(s.sendFeedback),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.feedbackConfirm),
              const SizedBox(height: 8),
              SelectableText(feedback),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref
          .read(chatControllerProvider(widget.repo).notifier)
          .sendFeedbackToApp(feedback, widget.number);
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Widget _claudeRow(BuildContext context, S s, PullRequestInfo pr) {
    final asked = ref
        .watch(chatControllerProvider(widget.repo))
        .claudeAsked
        .contains(pr.number);
    final feedback = asked
        ? ref.watch(claudeFeedbackProvider((widget.repo, pr.number))).value
        : null;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!asked)
                OutlinedButton.icon(
                  icon: const Icon(Icons.psychology_outlined),
                  label: Text(s.claudeReview),
                  onPressed: widget.busy ? null : () => _askClaude(s),
                )
              else if (feedback == null)
                Text(
                  s.claudeWaiting,
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.upgrade),
                  label: Text(s.sendFeedback),
                  onPressed: () => _sendFeedback(s, feedback),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Leader plan / review verdicts: UI-only cards, never sent to a model.
class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lines = text.trim().split('\n');
    final title = lines.first;
    final body = lines.skip(1).join('\n').trim();
    return Card(
      color: scheme.secondaryContainer,
      child: body.isEmpty
          ? ListTile(
              dense: true,
              title: Text(
                title,
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            )
          : Theme(
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                dense: true,
                title: Text(
                  title,
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [SelectableText(body)],
              ),
            ),
    );
  }
}

class _Info extends StatelessWidget {
  const _Info({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.mine});
  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.92,
        ),
        decoration: BoxDecoration(
          color: mine ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: MessageText(text),
      ),
    );
  }
}

/// Plain text with ``` fenced code blocks rendered as highlighted code.
class MessageText extends StatelessWidget {
  const MessageText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    final fence = RegExp(r'```([A-Za-z0-9_+\-]*)\n([\s\S]*?)```');
    var last = 0;
    for (final m in fence.allMatches(text)) {
      if (m.start > last) parts.add(_plain(text.substring(last, m.start)));
      parts.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: CodeView(
            code: m.group(2)!.trimRight(),
            language: m.group(1)!.isEmpty ? null : m.group(1),
          ),
        ),
      );
      last = m.end;
    }
    if (last < text.length) parts.add(_plain(text.substring(last)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: parts,
    );
  }

  Widget _plain(String t) {
    final trimmed = t.trim();
    return trimmed.isEmpty ? const SizedBox.shrink() : SelectableText(trimmed);
  }
}

/// Collapsible card for one tool call and its result.
class ToolCard extends StatelessWidget {
  const ToolCard({
    super.key,
    required this.call,
    this.result,
    this.running = false,
  });
  final ToolCall call;
  final ChatMessage? result;
  final bool running;

  String get _summary {
    final a = call.args;
    switch (call.name) {
      case ToolNames.createOrUpdateFiles:
        final files = (a['files'] as List?) ?? [];
        return files.map((f) => f is Map ? f['path'] : '').join(', ');
      case ToolNames.listFiles:
      case ToolNames.readFile:
      case ToolNames.editFile:
      case ToolNames.deleteFile:
        return '${a['path'] ?? '/'}';
      case ToolNames.think:
        return '${a['thought'] ?? ''}';
      case ToolNames.addScreenshotWorkflow:
        return '';
      case ToolNames.askUser:
      case ToolNames.explore:
        return '${a['question'] ?? ''}';
      case ToolNames.revertLastCommit:
        return '${a['reason'] ?? ''}';
      case ToolNames.closePullRequest:
        return '#${a['number'] ?? ''}';
      case ToolNames.analyzeCrash:
        return a['run_id'] == null ? '' : '#${a['run_id']}';
      case ToolNames.updatePlan:
        return '${(a['items'] as List?)?.length ?? 0}';
      case ToolNames.fileOutline:
      case ToolNames.gitLog:
        return '${a['path'] ?? ''}';
      case ToolNames.readFiles:
        return ((a['paths'] as List?) ?? []).join(', ');
      case ToolNames.getPrDiff:
      case ToolNames.listPrComments:
        return a['number'] == null ? '' : '#${a['number']}';
      case ToolNames.searchCode:
        return '${a['query'] ?? ''}';
      case ToolNames.findReferences:
      case ToolNames.goToDefinition:
        return '${a['symbol'] ?? ''}';
      case ToolNames.lookupPackageDocs:
        return '${a['ecosystem'] ?? ''}: ${a['name'] ?? ''}';
      case ToolNames.createBranch:
        return '${a['name'] ?? ''}';
      case ToolNames.openPullRequest:
        return '${a['title'] ?? ''}';
      case ToolNames.runWorkflow:
        return '${a['workflow'] ?? ''}';
      case ToolNames.getRunStatus:
      case ToolNames.getRunLogs:
        return '#${a['run_id'] ?? ''}';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isErr = result?.isError ?? false;
    final icon = running || result == null
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(
            isErr ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: isErr ? scheme.error : scheme.primary,
          );
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          dense: true,
          leading: icon,
          title: Text(
            s.toolTitle(call.name),
            style: const TextStyle(fontSize: 14),
          ),
          subtitle: _summary.isEmpty
              ? null
              : Text(
                  _summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.args, style: Theme.of(context).textTheme.labelSmall),
            CodeView(
              code: const JsonEncoder.withIndent('  ')
                  .convert(_shortArgs(call.args)),
              language: 'json',
              maxLines: 40,
            ),
            if (result != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(s.result, style: Theme.of(context).textTheme.labelSmall),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 16),
                    tooltip: s.copy,
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: result!.text)),
                  ),
                ],
              ),
              CodeView(code: result!.text, maxLines: 40),
            ],
          ],
        ),
      ),
    );
  }

  /// File contents can be huge; show a shortened copy in the card.
  static Object? _shortArgs(Object? v) {
    if (v is String) return v.length > 400 ? '${v.substring(0, 400)}…' : v;
    if (v is List) return v.map(_shortArgs).toList();
    if (v is Map) return v.map((k, e) => MapEntry(k, _shortArgs(e)));
    return v;
  }
}
