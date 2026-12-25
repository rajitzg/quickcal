import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/planner_store.dart';
import '../import/due_text.dart';
import '../import/image_reader.dart';
import '../models/project_calendar.dart';
import '../models/task.dart';
import '../widgets/project_dialog.dart';
import '../widgets/task_tile.dart';

/// Lets the user choose image files.
Future<List<Uint8List>> pickImageFiles() async {
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Images',
        extensions: ['png', 'jpg', 'jpeg', 'webp', 'heic'],
        mimeTypes: ['image/*'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
  );
  return [for (final f in files) await f.readAsBytes()];
}

/// Turns screenshots of assignment lists, syllabi or emails into tasks: a
/// vision model on your computer reads them, you check what it found, and
/// the ones you keep are added to a project.
class ImportScreen extends StatefulWidget {
  const ImportScreen({
    super.key,
    required this.store,
    this.project = '',
    this.reader,
    this.pickImages = pickImageFiles,
    this.now,
  });

  final PlannerStore store;

  /// Preselected project.
  final String project;

  /// Stands in for Ollama (tests).
  final ImageReader? reader;
  final Future<List<Uint8List>> Function() pickImages;
  final DateTime? now;

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

/// A found task being checked: what the model read, and the user's edits.
class _Draft {
  _Draft(FoundTask found, DateTime now, {required this.duplicate})
    : title = TextEditingController(text: found.title),
      notes = TextEditingController(text: found.details),
      written = found.due,
      due = parseDueText(found.due, now),
      keep = !duplicate;

  final TextEditingController title;
  final TextEditingController notes;

  /// The due date as it's written in the image.
  final String? written;
  DueDate? due;

  /// Already in the project.
  final bool duplicate;
  bool keep;

  void dispose() {
    title.dispose();
    notes.dispose();
  }
}

class _ImportScreenState extends State<ImportScreen> {
  late String _project = widget.project;
  final _images = <Uint8List>[];

  ReaderSettings _settings = const ReaderSettings();
  ImageReader? _reader;

  /// Null while checking.
  ReaderStatus? _status;

  /// 0…1 while the model downloads.
  double? _download;

  /// Index of the image being read.
  int? _reading;

  /// Bumped to abandon a read in progress.
  var _run = 0;
  List<_Draft>? _drafts;
  String? _error;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (widget.reader == null) _settings = await ReaderSettings.load();
    if (!mounted) return;
    _reader = widget.reader ?? OllamaReader(_settings);
    await _check();
  }

  @override
  void dispose() {
    _run++;
    _clearDrafts();
    super.dispose();
  }

  void _clearDrafts() {
    for (final d in _drafts ?? const <_Draft>[]) {
      d.dispose();
    }
    _drafts = null;
  }

  Future<void> _check() async {
    setState(() => _status = null);
    final status = await _reader!.status();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _downloadModel() async {
    setState(() {
      _download = 0;
      _error = null;
    });
    try {
      await for (final p in _reader!.downloadModel()) {
        if (!mounted) return;
        setState(() => _download = p);
      }
    } on ImageReadException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Lost the connection to Ollama.';
    }
    if (!mounted) return;
    setState(() => _download = null);
    await _check();
  }

  Future<void> _addImages() async {
    try {
      final picked = await widget.pickImages();
      if (mounted) setState(() => _images.addAll(picked));
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the image: $e');
    }
  }

  Future<void> _read() async {
    final run = ++_run;
    final found = <List<FoundTask>>[];
    setState(() => _error = null);
    try {
      for (var i = 0; i < _images.length; i++) {
        setState(() => _reading = i);
        found.add(await _reader!.read(_images[i]));
        if (!mounted || run != _run) return;
      }
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = _images.length > 1 ? 'Image ${_reading! + 1}: $e' : '$e';
        _reading = null;
      });
      return;
    }
    final existing = {
      for (final t in [
        ...widget.store.openTasks,
        ...widget.store.completedTasks,
      ])
        if (t.project.trim() == _project) t.title.trim().toLowerCase(),
    };
    setState(() {
      _reading = null;
      _clearDrafts();
      _drafts = [
        for (final t in mergeFound(found))
          _Draft(t, _now, duplicate: existing.contains(t.title.toLowerCase())),
      ];
    });
  }

  void _cancelRead() => setState(() {
    _run++;
    _reading = null;
  });

  List<_Draft> get _kept => [
    for (final d in _drafts ?? const <_Draft>[])
      if (d.keep && d.title.text.trim().isNotEmpty) d,
  ];

  void _addTasks() {
    final kept = _kept;
    final messenger = ScaffoldMessenger.of(context);
    for (final d in kept) {
      // Not awaited: offline, a save only completes once it has synced.
      unawaited(
        widget.store
            .saveTask(
              Task(
                id: widget.store.newTaskId(),
                title: d.title.text.trim(),
                notes: d.notes.text.trim(),
                project: _project,
                due: d.due?.date,
                hasTime: d.due?.hasTime ?? false,
                createdAt: DateTime.now(),
              ),
            )
            .catchError((Object e) {
              messenger.showSnackBar(SnackBar(content: Text('Sync error: $e')));
            }),
      );
    }
    final where = _project.isEmpty ? 'the Inbox' : _project;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Added ${kept.length} ${kept.length == 1 ? 'task' : 'tasks'} '
          'to $where',
        ),
      ),
    );
    Navigator.pop(context);
  }

  Future<void> _editDue(_Draft d) async {
    final day = await showDatePicker(
      context: context,
      initialDate: d.due?.date ?? _now,
      firstDate: DateTime(_now.year - 5),
      lastDate: DateTime(_now.year + 10),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      helpText: 'Due time (Cancel for none)',
      initialTime: d.due != null && d.due!.hasTime
          ? TimeOfDay.fromDateTime(d.due!.date)
          : const TimeOfDay(hour: 23, minute: 59),
    );
    if (!mounted) return;
    setState(
      () => d.due = (
        date: DateTime(
          day.year,
          day.month,
          day.day,
          time?.hour ?? 0,
          time?.minute ?? 0,
        ),
        hasTime: time != null,
      ),
    );
  }

  Future<void> _editSettings() async {
    final result = await showDialog<ReaderSettings>(
      context: context,
      builder: (_) => _ReaderSettingsDialog(initial: _settings),
    );
    if (result == null || !mounted) return;
    await result.save();
    if (!mounted) return;
    _settings = result;
    _reader = OllamaReader(result);
    await _check();
  }

  Future<void> _newProject() async {
    final before = {for (final p in widget.store.allProjects) p.name};
    await newProject(context, widget.store);
    if (!mounted) return;
    final added = widget.store.allProjects
        .where((p) => !before.contains(p.name))
        .firstOrNull;
    setState(() => _project = added?.name ?? _project);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _reading != null || _download != null;
    final drafts = _drafts;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tasks from images'),
        actions: [
          IconButton(
            tooltip: 'Reader settings',
            icon: const Icon(Icons.tune),
            onPressed: busy ? null : _editSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (_status != ReaderStatus.ready) _setup(theme),
                _projectPicker(),
                const SizedBox(height: 16),
                _imageStrip(theme, busy),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                const SizedBox(height: 16),
                if (_reading case final i?)
                  _progress(i)
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _readButton(busy),
                  ),
                if (drafts != null && _reading == null) ...[
                  const SizedBox(height: 24),
                  Text(
                    drafts.isEmpty
                        ? 'No tasks found in '
                              '${_images.length == 1 ? 'this image' : 'these images'}.'
                        : 'Check these before adding them. The model can '
                              'misread names and dates.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  for (final d in drafts) _draftCard(theme, d),
                  if (drafts.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _kept.isEmpty ? null : _addTasks,
                        icon: const Icon(Icons.add_task),
                        label: Text(
                          'Add ${_kept.length} '
                          '${_kept.length == 1 ? 'task' : 'tasks'}',
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _readButton(bool busy) {
    final onPressed = _images.isEmpty || busy || _status != ReaderStatus.ready
        ? null
        : _read;
    const icon = Icon(Icons.auto_awesome);
    return _drafts == null
        ? FilledButton.icon(
            onPressed: onPressed,
            icon: icon,
            label: const Text('Find tasks'),
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: icon,
            label: const Text('Find tasks again'),
          );
  }

  Widget _progress(int i) => Row(
    children: [
      const SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          _images.length == 1
              ? 'Reading the image…'
              : 'Reading image ${i + 1} of ${_images.length}…',
        ),
      ),
      TextButton(onPressed: _cancelRead, child: const Text('Cancel')),
    ],
  );

  /// What's missing before images can be read, and how to fix it.
  Widget _setup(ThemeData theme) {
    final local = _settings.server == ReaderSettings.defaultServer;
    final phone = defaultTargetPlatform == TargetPlatform.android;
    final Widget child;
    if (_download case final p?) {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Downloading ${_settings.model}… ${(p * 100).round()}%',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: p == 0 ? null : p),
        ],
      );
    } else {
      child = switch (_status) {
        null || ReaderStatus.ready => const Text('Checking for Ollama…'),
        ReaderStatus.notRunning => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              local && !phone
                  ? 'Ollama isn\'t running'
                  : 'Can\'t reach Ollama on your computer',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              phone
                  ? 'Images are read by a model on your computer. Turn on '
                        '"Expose Ollama to the network" in Ollama\'s settings '
                        'there, connect to the same Wi-Fi, and enter the '
                        'computer\'s address.'
                  : local
                  ? 'Images are read by a small model on this computer, so '
                        'they never leave it. It runs in Ollama, a free app: '
                        'install it, open it, then try again.'
                  : 'Nothing answered at ${_settings.server}.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (local && !phone)
                  FilledButton.tonal(
                    onPressed: () =>
                        launchUrl(Uri.parse('https://ollama.com/download')),
                    child: const Text('Get Ollama'),
                  )
                else
                  FilledButton.tonal(
                    onPressed: _editSettings,
                    child: const Text('Set address'),
                  ),
                TextButton(onPressed: _check, child: const Text('Try again')),
              ],
            ),
          ],
        ),
        ReaderStatus.modelMissing => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('One more step: the model', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Ollama is running, but ${_settings.model} hasn\'t been '
              'downloaded yet. It\'s a one-time download of a few GB.',
            ),
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: _downloadModel,
              child: const Text('Download model'),
            ),
          ],
        ),
      };
    }
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }

  Widget _projectPicker() {
    const newKey = '\u0000new';
    final projects = [
      for (final p in widget.store.allProjects)
        if (p.name.isNotEmpty) p,
    ];
    return DropdownButtonFormField<String>(
      // Rebuilt when a project is added from here.
      key: ValueKey((_project, projects.length)),
      initialValue: projects.any((p) => p.name == _project) ? _project : '',
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Add to project'),
      items: [
        for (final p in [widget.store.project(''), ...projects])
          DropdownMenuItem(value: p.name, child: _projectLabel(p)),
        const DropdownMenuItem(value: newKey, child: Text('New project…')),
      ],
      onChanged: _reading != null
          ? null
          : (v) => v == newKey ? _newProject() : setState(() => _project = v!),
    );
  }

  Widget _projectLabel(ProjectCalendar p) => Row(
    children: [
      CircleAvatar(radius: 6, backgroundColor: Color(p.color)),
      const SizedBox(width: 8),
      Flexible(child: Text(p.displayName, overflow: TextOverflow.ellipsis)),
    ],
  );

  Widget _imageStrip(ThemeData theme, bool busy) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      for (final (i, image) in _images.indexed)
        Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                image,
                width: 140,
                height: 100,
                cacheWidth: 420,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  width: 140,
                  height: 100,
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.image_outlined),
                ),
              ),
            ),
            if (!busy)
              Positioned(
                top: 2,
                right: 2,
                child: IconButton.filledTonal(
                  tooltip: 'Remove image',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _images.removeAt(i)),
                ),
              ),
          ],
        ),
      SizedBox(
        width: 140,
        height: 100,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: busy ? null : _addImages,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_photo_alternate_outlined),
              SizedBox(height: 4),
              Text('Add images'),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _draftCard(ThemeData theme, _Draft d) {
    final due = d.due;
    final muted = theme.textTheme.bodySmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: d.keep,
              onChanged: (v) => setState(() => d.keep = v!),
            ),
            Expanded(
              child: Opacity(
                opacity: d.keep ? 1 : 0.5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: d.title,
                      style: theme.textTheme.titleSmall,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Task name',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        InputChip(
                          avatar: const Icon(Icons.event, size: 18),
                          label: Text(
                            due == null ? 'No due date' : _dueLabel(due),
                          ),
                          onPressed: () => _editDue(d),
                          onDeleted: due == null
                              ? null
                              : () => setState(() => d.due = null),
                          deleteButtonTooltipMessage: 'Remove due date',
                        ),
                        if (d.written case final written?)
                          Text('Image says “$written”', style: muted),
                        if (d.duplicate)
                          Text('Already in this project', style: muted),
                      ],
                    ),
                    TextField(
                      controller: d.notes,
                      style: theme.textTheme.bodySmall,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Notes',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "Thu, Jan 14, 2027 11:59 PM": the year too, since it's often a guess.
  String _dueLabel(DueDate due) =>
      formatFullDue(due.date, withTime: due.hasTime);
}

/// Where Ollama runs, and which model it uses.
class _ReaderSettingsDialog extends StatefulWidget {
  const _ReaderSettingsDialog({required this.initial});
  final ReaderSettings initial;

  @override
  State<_ReaderSettingsDialog> createState() => _ReaderSettingsDialogState();
}

class _ReaderSettingsDialogState extends State<_ReaderSettingsDialog> {
  late final _server = TextEditingController(text: widget.initial.server);
  late final _model = TextEditingController(text: widget.initial.model);

  @override
  void dispose() {
    _server.dispose();
    _model.dispose();
    super.dispose();
  }

  void _save() {
    final model = _model.text.trim();
    Navigator.pop(
      context,
      ReaderSettings(
        server: ReaderSettings.normalizeServer(_server.text),
        model: model.isEmpty ? ReaderSettings.defaultModel : model,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reader settings'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _server,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Ollama address',
              helperText:
                  'On a phone: your computer\'s, like 192.168.1.5. Leave '
                  'empty for this device.',
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _model,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Model',
              helperText:
                  'Any Ollama model that can see images. Leave empty for '
                  '${ReaderSettings.defaultModel}.',
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
