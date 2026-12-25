import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../calendar/calendar_controller.dart';
import '../calendar/calendar_event.dart';
import '../data/firestore_planner_store.dart';
import '../data/planner_store.dart';
import '../google/google_calendars.dart';
import '../google/google_connection.dart';
import '../home_widget/agenda.dart';
import '../logic/task_views.dart';
import '../logic/time_blocking.dart';
import '../models/project_calendar.dart';
import '../notifications/notifier.dart';
import '../notifications/reminders.dart';
import '../models/task.dart';
import '../models/work_session.dart';
import '../widgets/event_tile.dart';
import '../widgets/find_time_dialog.dart';
import '../widgets/google_event_actions.dart';
import '../widgets/project_dialog.dart';
import '../widgets/task_editor.dart';
import '../widgets/task_tile.dart';
import 'calendar_page.dart';
import 'calendars_screen.dart';
import 'import_screen.dart';
import 'sync_key_screen.dart';
import 'notifications_screen.dart';

enum _View {
  calendar(
    'Calendar',
    Icons.calendar_view_week_outlined,
    Icons.calendar_view_week,
  ),
  today('Today', Icons.today_outlined, Icons.today),
  upcoming('Upcoming', Icons.date_range_outlined, Icons.date_range),
  projects('Projects', Icons.folder_outlined, Icons.folder),
  done('Done', Icons.check_circle_outline, Icons.check_circle);

  const _View(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Screens at least this wide get the side rail and open on the Calendar.
const _wideLayout = 700.0;

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.uid, this.onSwitchKey})
    : store = null,
      calendar = null,
      now = null;

  /// Runs on supplied data instead of Firebase (browser demo, tests).
  const HomeScreen.demo({
    super.key,
    required PlannerStore this.store,
    required CalendarController this.calendar,
    this.now,
  }) : uid = '',
       onSwitchKey = null;

  /// The sync key the data is stored under (`users/{uid}`).
  final String uid;

  /// Forgets this device's sync key and goes back to setup.
  final VoidCallback? onSwitchKey;
  final PlannerStore? store;
  final CalendarController? calendar;
  final DateTime? now;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final PlannerStore _store =
      widget.store ?? (FirestorePlannerStore(widget.uid)..start());
  late final CalendarController _calendar =
      widget.calendar ?? (CalendarController(widget.uid)..start());

  /// The Google Calendar connection (the real app; the demo brings its own).
  GoogleCalendars? _google;

  /// Null until the user picks a tab: then wide screens open on the
  /// Calendar planner and phones on Today.
  _View? _chosen;

  bool get _isDemo => widget.store != null;

  // ---- Home screen widget (Android) ----
  late final Listenable _data = Listenable.merge([_store, _calendar]);
  Timer? _widgetUpdate;

  @override
  void initState() {
    super.initState();
    if (widget.calendar == null) {
      _google = GoogleCalendars(
        GoogleConnection.forPlatform(),
        FirestoreGoogleSettings(widget.uid),
        // Saved for the home screen widget's background refresh.
        cacheFile: AgendaWidget.supported
            ? GoogleCalendars.defaultCacheFile
            : null,
      )..start();
      _calendar.attachGoogle(_google!);
    }
    if (AgendaWidget.supported || Notifier.supported) {
      _data.addListener(_scheduleWidgetUpdate);
    }
    if (Notifier.supported && !_isDemo) {
      ReminderSettings.load().then((s) {
        _reminders = s;
        _scheduleWidgetUpdate();
      });
    }
  }

  // ---- Reminders (notifications) ----
  ReminderSettings _reminders = const ReminderSettings();
  String? _scheduledReminders;

  void _updateReminders() {
    if (!Notifier.supported || _isDemo) return;
    final now = DateTime.now();
    final reminders = buildReminders(
      settings: _reminders,
      openTasks: [
        for (final t in _store.openTasks)
          if (!_store.project(t.project).hidden) t,
      ],
      sessions: _store.sessions,
      events: _calendar.eventsBetween(now, now.add(const Duration(days: 7))),
      feedName: (id) => _calendar.feed(id)?.name ?? '',
      now: now,
    );
    // Most data changes don't change any reminder.
    final signature = reminders.join('\n');
    if (signature == _scheduledReminders) return;
    _scheduledReminders = signature;
    unawaited(
      Notifier.instance
          .schedule(reminders)
          .catchError((Object e) => debugPrint('Reminders failed: $e')),
    );
  }

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotificationsScreen(
          initial: _reminders,
          onChanged: (s) {
            _reminders = s;
            unawaited(s.save());
            _updateReminders();
          },
        ),
      ),
    );
  }

  /// Data changes come in bursts (one per collection on launch), so wait
  /// for them to settle before redrawing the widget.
  void _scheduleWidgetUpdate() {
    _widgetUpdate?.cancel();
    _widgetUpdate = Timer(const Duration(seconds: 1), _publishWidget);
  }

  void _publishWidget() {
    if (!_store.loaded) return;
    _updateReminders();
    if (!AgendaWidget.supported) return;
    final now = DateTime.now();
    final today = dateOnly(now);
    final rows = buildAgenda(
      openTasks: [
        for (final t in _store.openTasks)
          if (!_store.project(t.project).hidden) t,
      ],
      sessions: _store.sessions,
      events: _calendar.eventsBetween(
        today,
        DateTime(today.year, today.month, today.day + 8),
      ),
      projectColor: (p) => _store.project(p).color,
      feedColor: (id) => _calendar.feed(id)?.color ?? 0xFF616161,
      now: now,
    );
    unawaited(
      AgendaWidget.publish(
        rows,
        now,
      ).catchError((Object e) => debugPrint('Widget update failed: $e')),
    );
  }

  @override
  void dispose() {
    _widgetUpdate?.cancel();
    if (AgendaWidget.supported) _data.removeListener(_scheduleWidgetUpdate);
    if (widget.store == null) _store.dispose();
    if (widget.calendar == null) _calendar.dispose();
    _google?.connection.dispose();
    _google?.dispose();
    super.dispose();
  }

  void _run(Future<void> write) {
    unawaited(
      write.catchError((Object e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Sync error: $e')));
      }),
    );
  }

  Future<void> _edit(Task task, {bool isNew = false}) async {
    final result = await showTaskEditor(
      context,
      task: task,
      isNew: isNew,
      projects: _store.projectNameSuggestions,
      sessions: _store.sessionsFor(task.id),
      newSessionId: _store.newSessionId,
      busy: (from, to) => busyTimes(_store, _calendar, task.id, from, to),
    );
    switch (result) {
      case SaveTask(:final task, :final sessions):
        _run(_store.saveTask(task));
        _saveSessions(task, sessions);
      case DeleteTask():
        final deleted = await _store.deleteTask(task);
        if (!mounted) return;
        final n = deleted.sessions.length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Deleted "${task.title}"'
              '${n == 0 ? '' : ' and its $n ${n == 1 ? 'session' : 'sessions'}'}',
            ),
            // Hide after a while even with an Undo button (Flutter keeps
            // those until dismissed by default).
            persist: false,
            duration: const Duration(seconds: 6),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => _run(_store.restoreTask(deleted)),
            ),
          ),
        );
      case null:
        break;
    }
  }

  /// Applies the editor's session list: saves new and changed sessions and
  /// deletes removed ones.
  void _saveSessions(Task task, List<WorkSession> sessions) {
    final before = {for (final s in _store.sessionsFor(task.id)) s.id: s};
    for (final s in sessions) {
      final old = before.remove(s.id);
      if (old == null ||
          old.start != s.start ||
          old.end != s.end ||
          old.title != s.title ||
          old.project != s.project) {
        _run(_store.saveSession(s));
      }
    }
    for (final removed in before.values) {
      _run(_store.deleteSession(removed));
    }
  }

  void _addTask(_View view, {String project = ''}) {
    final now = DateTime.now();
    // New tasks default to today when added from the Today tab.
    _edit(
      Task(
        id: _store.newTaskId(),
        title: '',
        project: project,
        due: view == _View.today ? dateOnly(now) : null,
        createdAt: now,
      ),
      isNew: true,
    );
  }

  /// Shows event details; "Add a task" prefills the event's name as the
  /// project (e.g. a class) and its day as the due date.
  Future<void> _openEvent(CalendarEvent event) async {
    final feed = _calendar.feed(event.feedId);
    final action = await showEventDetails(context, event, feed);
    if (!mounted) return;
    if (_calendar.google case final google?) {
      if (action?.response case final response?) {
        return respondToInvite(context, google, event, response);
      }
      if (action == EventAction.edit) {
        return editGoogleEvent(context, google, event);
      }
      if (action == EventAction.delete) {
        return deleteGoogleEvent(context, google, event);
      }
    }
    if (action != EventAction.addTask) return;
    await _edit(
      Task(
        id: _store.newTaskId(),
        title: '',
        project: event.title,
        due: dateOnly(event.start),
        createdAt: DateTime.now(),
      ),
      isNew: true,
    );
  }

  void _openImport() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => ImportScreen(store: _store)));

  void _openCalendars() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CalendarsScreen(controller: _calendar),
    ),
  );

  /// Tasks just completed here, hidden from the lists right away (before
  /// the store catches up) so a swiped row disappears at once.
  final _justDone = <String>{};

  void _toggle(Task task, bool done) {
    if (!done) return _run(_store.setDone(task, false));
    HapticFeedback.lightImpact();
    setState(() => _justDone.add(task.id));
    _run(_store.setDone(task, true));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Done: ${task.title}'),
          // Hide after a while even with an Undo button (Flutter keeps
          // those until dismissed by default).
          persist: false,
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              setState(() => _justDone.remove(task.id));
              _run(_store.setDone(task, false));
            },
          ),
        ),
      );
  }

  Widget _menu() => PopupMenuButton<String>(
    onSelected: (v) => switch (v) {
      'import' => _openImport(),
      'calendars' => _openCalendars(),
      'notifications' => _openNotifications(),
      _ => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SyncKeyScreen(
            syncKey: widget.uid,
            onSwitch: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
              widget.onSwitchKey?.call();
            },
          ),
        ),
      ),
    },
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'import', child: Text('Tasks from images…')),
      const PopupMenuItem(value: 'calendars', child: Text('Calendars…')),
      if (Notifier.supported && !_isDemo)
        const PopupMenuItem(
          value: 'notifications',
          child: Text('Notifications…'),
        ),
      if (!_isDemo)
        const PopupMenuItem(value: 'synckey', child: Text('Sync key…')),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _wideLayout;
    // Phones list the agenda first and open on Today.
    final views = wide
        ? _View.values
        : [..._View.values.where((v) => v != _View.calendar), _View.calendar];
    var view = _chosen ?? (wide ? _View.calendar : _View.today);
    if (!views.contains(view)) view = _View.today;
    void select(int i) => setState(() => _chosen = views[i]);

    final body = ListenableBuilder(
      listenable: Listenable.merge([_store, _calendar]),
      builder: (context, _) {
        if (_store.error != null && !_store.loaded) {
          return _message('Could not load tasks:\n${_store.error}');
        }
        if (!_store.loaded) {
          return const Center(child: CircularProgressIndicator());
        }
        return switch (view) {
          _View.calendar => SafeArea(
            // No app bar above the planner, so keep clear of the status bar.
            bottom: false,
            child: CalendarPage(
              store: _store,
              feeds: _calendar,
              editTask: _edit,
              onManageFeeds: _openCalendars,
              onImport: _openImport,
              menu: _menu(),
              now: widget.now,
            ),
          ),
          _View.done => _buildDone(),
          _ => _buildOpen(view),
        };
      },
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () =>
            _addTask(view),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _addTask(view),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          // The planner has its own toolbar.
          appBar: view == _View.calendar
              ? null
              : AppBar(
                  title: Text(view.label),
                  actions: [
                    if (view == _View.projects)
                      IconButton(
                        tooltip: 'New project',
                        icon: const Icon(Icons.create_new_folder_outlined),
                        onPressed: () => newProject(context, _store),
                      ),
                    _menu(),
                  ],
                ),
          floatingActionButton: view == _View.calendar
              ? null
              : FloatingActionButton(
                  onPressed: () => _addTask(view),
                  tooltip: 'New task (⌘N)',
                  child: const Icon(Icons.add),
                ),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: views.indexOf(view),
                  onDestinationSelected: select,
                  destinations: [
                    for (final v in views)
                      NavigationDestination(
                        icon: Icon(v.icon),
                        selectedIcon: Icon(v.selectedIcon),
                        label: v.label,
                      ),
                  ],
                ),
          body: wide
              ? Row(
                  children: [
                    NavigationRail(
                      selectedIndex: views.indexOf(view),
                      labelType: NavigationRailLabelType.all,
                      onDestinationSelected: select,
                      destinations: [
                        for (final v in views)
                          NavigationRailDestination(
                            icon: Icon(v.icon),
                            selectedIcon: Icon(v.selectedIcon),
                            label: Text(v.label),
                          ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: body),
                  ],
                )
              : body,
        ),
      ),
    );
  }

  Widget _buildOpen(_View view) {
    final open = [
      for (final t in _store.openTasks)
        if (!_justDone.contains(t.id)) t,
    ];
    // Forget completions the store has caught up with.
    _justDone.retainWhere((id) => _store.openTasks.any((t) => t.id == id));
    final now = DateTime.now();
    final today = dateOnly(now);
    final events = _calendar.eventsBetween(
      today,
      DateTime(today.year, today.month, today.day + 8),
    );
    final sections = switch (view) {
      _View.today => todaySections(
        open,
        now,
        events: events,
        sessions: _store.sessions,
      ),
      _View.upcoming => upcomingSections(
        open,
        now,
        events: events,
        sessions: _store.sessions,
        dayLabel: (d) => daysBetween(now, d) == 1
            ? 'Tomorrow · ${DateFormat.MMMd().format(d)}'
            : DateFormat('EEEE · MMM d').format(d),
      ),
      _ => projectSections(
        open,
        projects: [for (final p in _store.allProjects) p.name],
      ),
    };
    if (view == _View.projects && sections.isEmpty) {
      return _message(
        'No projects yet. Press + to add a task, or add a '
        'project with the folder button above.',
      );
    }
    // Invitations waiting for a reply, shown above Today and Upcoming.
    final google = _calendar.google;
    final invites = view == _View.projects || google == null
        ? const <CalendarEvent>[]
        : google.pendingInvites();
    if (sections.every((s) => s.isEmpty) &&
        view == _View.today &&
        invites.isEmpty) {
      return _message(
        view == _View.today
            ? 'Nothing due today 🎉'
            : 'No open tasks. Press + to add one.',
      );
    }
    final list = ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        if (invites.isNotEmpty)
          Card.filled(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: ListTile(
              leading: const Icon(Icons.mail_outline),
              title: Text(
                invites.length == 1
                    ? '1 invitation'
                    : '${invites.length} invitations',
              ),
              subtitle: Text(
                invites.map((e) => e.title).take(3).join(', '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Text('Reply'),
              onTap: () => showInvites(context, google!),
            ),
          ),
        for (final (i, s) in sections.indexed) ...[
          if (s.project case final project?)
            _projectHeader(_store.project(project), s.tasks.length)
          else
            _header(s.title, s.tasks.length),
          for (final entry in agenda(s))
            switch (entry) {
              TaskEntry(:final task) => SwipeToComplete(
                key: ValueKey(task.id),
                onComplete: () => _toggle(task, true),
                child: TaskTile(
                  task: task,
                  blocking: blockingStatus(task, _store.sessionsFor(task.id)),
                  showProject: view != _View.projects,
                  onToggle: (v) => _toggle(task, v),
                  onTap: () => _edit(task),
                ),
              ),
              SessionEntry(:final session, :final task) => SwipeToComplete(
                key: ValueKey('${s.title}/${session.id}'),
                onComplete: () => _toggle(task, true),
                child: SessionTile(
                  session: session,
                  task: task,
                  color: _store.project(task.project).color,
                  onToggle: (v) => _toggle(task, v),
                  onTap: () => _edit(task),
                ),
              ),
              EventEntry(:final event) => EventTile(
                key: ValueKey('${s.title}/${event.id}'),
                event: event,
                feed: _calendar.feed(event.feedId),
                day: view == _View.today
                    ? today
                    : DateTime(today.year, today.month, today.day + 1 + i),
                onTap: () => _openEvent(event),
              ),
            },
        ],
      ],
    );
    return view == _View.projects
        ? list
        : RefreshIndicator(onRefresh: _calendar.refresh, child: list);
  }

  Widget _buildDone() {
    final tasks = _store.completedTasks;
    if (tasks.isEmpty) return _message('No completed tasks yet.');
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        for (final t in tasks)
          TaskTile(
            key: ValueKey(t.id),
            task: t,
            onToggle: (v) => _toggle(t, v),
            onTap: () => _edit(t),
          ),
      ],
    );
  }

  /// A project's heading on the Projects tab, with buttons to add a task to
  /// it and to edit it. Empty projects say so.
  Widget _projectHeader(ProjectCalendar p, int count) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(radius: 5, backgroundColor: Color(p.color)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  count == 0 ? p.displayName : '${p.displayName}  ($count)',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'New task in ${p.displayName}',
                icon: const Icon(Icons.add, size: 20),
                onPressed: () => _addTask(_View.projects, project: p.name),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Edit project',
                icon: const Icon(Icons.more_horiz, size: 20),
                onPressed: () => editProject(context, _store, p),
              ),
            ],
          ),
          if (count == 0)
            Padding(
              padding: const EdgeInsets.only(left: 20, bottom: 4),
              child: Text(
                'No open tasks',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(String title, int count) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        count == 0 ? title : '$title  ($count)',
        style: theme.textTheme.titleSmall?.copyWith(
          color: title == 'Overdue'
              ? theme.colorScheme.error
              : theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}
