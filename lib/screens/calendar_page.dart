import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../calendar/calendar_controller.dart';
import '../calendar/calendar_event.dart';
import '../calendar/event_draft.dart';
import '../data/planner_store.dart';
import '../google/google_calendar_client.dart';
import '../google/google_calendars.dart';
import '../logic/calendar_layout.dart';
import '../logic/task_views.dart';
import '../logic/time_blocking.dart';
import '../models/task.dart';
import '../models/work_session.dart';
import '../widgets/event_tile.dart';
import '../widgets/google_event_actions.dart';
import '../widgets/task_panel.dart';
import '../widgets/task_tile.dart';
import '../widgets/week_calendar.dart';

typedef EditTask = Future<void> Function(Task task, {bool isNew});

/// Desktop planner: task list on the left, week calendar on the right.
/// Drag tasks onto the calendar to schedule work sessions; a task can have
/// as many sessions as you like.
class CalendarPage extends StatefulWidget {
  const CalendarPage({
    super.key,
    required this.store,
    required this.feeds,
    required this.editTask,
    required this.onManageFeeds,
    this.onImport,
    this.menu,
    this.now,
  });

  final PlannerStore store;
  final CalendarController? feeds;
  final EditTask editTask;
  final VoidCallback onManageFeeds;

  /// Opens "Tasks from images".
  final VoidCallback? onImport;

  /// Shown at the right end of the toolbar (account menu etc.).
  final Widget? menu;

  /// Overrides the clock (demo and tests).
  final DateTime? now;

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

enum _Span {
  day(1, 'Day', 'D'),
  threeDays(3, '3 days', '3'),
  workWeek(5, 'Work week', 'X'),
  week(7, 'Week', 'W');

  const _Span(this.days, this.label, this.key);
  final int days;
  final String label;
  final String key;
}

class _CalendarPageState extends State<CalendarPage> {
  final _focusNode = FocusNode(debugLabel: 'calendar');
  late DateTime _focusDay = dateOnly(_now);

  /// First visible day once the view has been scrolled by days (so a week
  /// can start on any day). Null: the range around [_focusDay], e.g. the
  /// Sunday-to-Saturday week containing it.
  DateTime? _start;

  /// Swipes move by days in every view except the work week, whose days
  /// aren't consecutive.
  bool get _snapsToDays => _span != _Span.workWeek;

  /// The view the user picked; until then, a week on desktop and three
  /// days on a phone.
  _Span? _spanChoice;
  _Span get _span => _spanChoice ?? (_isPhone ? _Span.threeDays : _Span.week);

  /// Phone-sized: no sidebar (tasks come from a tray instead), touch-sized
  /// hours.
  bool get _isPhone => MediaQuery.sizeOf(context).width < 700;
  bool _loadedRange = false;
  String? _selectedId;
  bool _sidebarOpen = true;
  final _calendarKey = GlobalKey<WeekCalendarState>();
  final _panelKey = GlobalKey();

  /// A block being dragged out of the calendar, and whether it's over the
  /// task list.
  ({String title, bool over})? _unschedule;

  PlannerStore get store => widget.store;
  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Needs the screen size (to pick the view), so not in initState.
    if (!_loadedRange) {
      _loadedRange = true;
      store.ensureSessionsFrom(_daysAround(-1).first);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  List<DateTime> get _days => _daysAround(0);

  int get _step => _span == _Span.workWeek ? 7 : _span.days;

  /// The days of the page [offset] pages away from the current one.
  List<DateTime> _daysAround(int offset) {
    final DateTime start;
    if (_start case final s? when _snapsToDays) {
      start = DateTime(s.year, s.month, s.day + offset * _step);
    } else {
      final f0 = _focusDay;
      final f = DateTime(f0.year, f0.month, f0.day + offset * _step);
      start = switch (_span) {
        // Weeks start on Sunday; the work week on Monday.
        _Span.week => DateTime(f.year, f.month, f.day - f.weekday % 7),
        _Span.workWeek => DateTime(f.year, f.month, f.day - (f.weekday - 1)),
        _ => f,
      };
    }
    return [
      for (var i = 0; i < _span.days; i++)
        DateTime(start.year, start.month, start.day + i),
    ];
  }

  /// Switches pages immediately (after a swipe has finished animating).
  void _go(int direction) {
    if (_start != null && _snapsToDays) return _scrollDays(direction * _step);
    setState(() {
      _focusDay = DateTime(
        _focusDay.year,
        _focusDay.month,
        _focusDay.day + direction * _step,
      );
    });
    store.ensureSessionsFrom(_daysAround(-1).first);
  }

  /// Moves the view by [days] days (after a swipe has finished animating).
  void _scrollDays(int days) {
    final first = _days.first;
    setState(() {
      _start = DateTime(first.year, first.month, first.day + days);
      _focusDay = _start!;
    });
    store.ensureSessionsFrom(_daysAround(-1).first);
  }

  /// Switches view, keeping today in view if it was, otherwise the first
  /// visible day.
  void _setSpan(_Span span) {
    final today = dateOnly(_now);
    final days = _days;
    setState(() {
      _focusDay = days.contains(today) ? today : days.first;
      _start = null;
      _spanChoice = span;
    });
    store.ensureSessionsFrom(_daysAround(-1).first);
  }

  /// Slides to the previous/next page (toolbar arrows, keyboard).
  void _page(int direction) {
    final calendar = _calendarKey.currentState;
    if (calendar != null) {
      calendar.page(direction);
    } else {
      _go(direction);
    }
  }

  void _today() {
    setState(() {
      _focusDay = dateOnly(_now);
      _start = null;
    });
    store.ensureSessionsFrom(_daysAround(-1).first);
  }

  void _run(Future<void> write) {
    write.catchError((Object e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Sync error: $e')));
    });
  }

  // ---- Lookups ---------------------------------------------------------

  WorkSession? _session(String itemId) => itemId.startsWith('s:')
      ? store.sessions.where((s) => 's:${s.id}' == itemId).firstOrNull
      : null;

  Task? _deadlineTask(String itemId) =>
      itemId.startsWith('t:') ? store.taskById(itemId.substring(2)) : null;

  CalendarEvent? _event(String itemId) {
    if (!itemId.startsWith('e:')) return null;
    // Same range as _items, so the feed controller's cache is reused.
    final first = _daysAround(-1).first, last = _daysAround(1).last;
    return widget.feeds
        ?.eventsBetween(first, _dayAfter(last))
        .where((e) => 'e:${e.feedId}:${e.id}' == itemId)
        .firstOrNull;
  }

  static DateTime _dayAfter(DateTime d) => DateTime(d.year, d.month, d.day + 1);

  // ---- Actions ---------------------------------------------------------

  void _schedule(Task task, DateTime start, DateTime end) {
    final session = WorkSession(
      id: store.newSessionId(),
      taskId: task.id,
      title: task.title,
      project: task.project,
      start: start,
      end: end,
    );
    setState(() => _selectedId = 's:${session.id}');
    _run(store.saveSession(session));
  }

  GoogleCalendars? get _google => widget.feeds?.google;

  /// Where the last block drawn went: null for a project task, otherwise a
  /// Google calendar's key. The dialog starts there next time.
  String? _lastDestination;

  /// The block just drawn, shown as a placeholder while the dialog asking
  /// what it's for is open (the calendar itself lets go of it on release).
  (DateTime, DateTime)? _newBlock;

  Future<void> _createFromSelection(DateTime start, DateTime end) async {
    setState(() => _newBlock = (start, end));
    try {
      await _askAndCreate(start, end);
    } finally {
      // By now the real session or event (if any) is showing in its place.
      if (mounted) setState(() => _newBlock = null);
    }
  }

  Future<void> _askAndCreate(DateTime start, DateTime end) async {
    final google = _google;
    final calendars = google != null && google.connected
        ? google.writableCalendars
        : const <GoogleCalendarInfo>[];
    final choice = await showDialog<_NewSessionChoice>(
      context: context,
      // Light, so the new block stays visible behind the dialog.
      barrierColor: Colors.black12,
      builder: (_) => _NewSessionDialog(
        store: store,
        start: start,
        end: end,
        googleCalendars: calendars,
        showAccounts: google != null && google.accounts.length > 1,
        destination: calendars.any((c) => c.key == _lastDestination)
            ? _lastDestination
            : null,
      ),
    );
    if (choice == null) return;
    _lastDestination = choice.googleCalendarKey;
    if (choice.googleCalendarKey case final calendarKey?) {
      if (choice.moreOptions && mounted) {
        return createGoogleEvent(
          context,
          google!,
          start: start,
          end: end,
          title: choice.title,
          calendarKey: calendarKey,
        );
      }
      _run(
        google!.create(
          calendarKey,
          EventDraft(title: choice.title, start: start, end: end),
        ),
      );
      return;
    }
    var task = choice.existing;
    if (task == null) {
      task = Task(
        id: store.newTaskId(),
        title: choice.title,
        project: choice.project,
        createdAt: DateTime.now(),
      );
      _run(store.saveTask(task));
    }
    _schedule(task, start, end);
  }

  bool _overPanel(Offset global) {
    final box = _panelKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(global);
  }

  void _deleteSession(WorkSession s, {bool unscheduled = false}) {
    setState(() => _selectedId = null);
    _run(store.deleteSession(s));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          unscheduled
              ? 'Unscheduled "${s.title}"'
              : 'Removed session for "${s.title}"',
        ),
        // Hide after a while even with an Undo button (Flutter keeps
        // those until dismissed by default).
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _run(store.saveSession(s)),
        ),
      ),
    );
  }

  Future<void> _open(CalItem item) async {
    final session = _session(item.id);
    final task = session != null
        ? store.taskById(session.taskId)
        : _deadlineTask(item.id);
    if (task != null) return widget.editTask(task);
    final event = _event(item.id);
    if (event == null) return;
    final action = await showEventDetails(
      context,
      event,
      widget.feeds?.feed(event.feedId),
    );
    if (!mounted) return;
    if (action?.response case final response?) {
      return respondToInvite(context, _google!, event, response);
    }
    if (action == EventAction.edit) {
      return editGoogleEvent(context, _google!, event);
    }
    if (action == EventAction.delete) return _deleteGoogleEvent(event);
    if (action == EventAction.addTask) {
      await widget.editTask(
        Task(
          id: store.newTaskId(),
          title: '',
          project: event.title,
          due: dateOnly(event.start),
          createdAt: DateTime.now(),
        ),
        isNew: true,
      );
    }
  }

  Future<void> _contextMenu(CalItem item, Offset position) async {
    setState(() => _selectedId = item.id);
    final session = _session(item.id);
    final task = session != null
        ? store.taskById(session.taskId)
        : _deadlineTask(item.id);
    final googleEvent = switch (_event(item.id)) {
      final e? when e.editable => e,
      _ => null,
    };
    final invite = switch (_event(item.id)) {
      final e? when e.isInvite => e,
      _ => null,
    };
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (task != null) ...[
          const PopupMenuItem(value: 'edit', child: Text('Edit task…')),
          PopupMenuItem(
            value: 'done',
            child: Text(task.done ? 'Mark task not done' : 'Mark task done'),
          ),
        ] else
          const PopupMenuItem(value: 'open', child: Text('Details…')),
        if (session != null) ...[
          const PopupMenuItem(
            value: 'duplicate',
            child: Text('Add another session after this'),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(value: 'delete', child: Text('Delete session')),
        ],
        if (invite != null) ...[
          const PopupMenuDivider(),
          for (final (value, label, response) in [
            ('rsvp-yes', 'Going: Yes', Rsvp.accepted),
            ('rsvp-maybe', 'Going: Maybe', Rsvp.tentative),
            ('rsvp-no', 'Going: No', Rsvp.declined),
          ])
            CheckedPopupMenuItem(
              value: value,
              checked: invite.response == response,
              child: Text(label),
            ),
        ],
        if (googleEvent != null) ...[
          const PopupMenuItem(value: 'edit-event', child: Text('Edit event…')),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'delete-event',
            child: Text(
              googleEvent.repeats
                  ? 'Delete from Google Calendar…'
                  : 'Delete from Google Calendar',
            ),
          ),
        ],
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'edit' || 'open':
        await _open(item);
      case 'done':
        _run(store.setDone(task!, !task.done));
      case 'duplicate':
        // Same time the next day: a quick way to split work across days.
        final s = session!;
        final next = s.start.add(const Duration(days: 1));
        _schedule(
          store.taskById(s.taskId) ??
              Task(
                id: s.taskId,
                title: s.title,
                project: s.project,
                createdAt: DateTime.now(),
              ),
          next,
          next.add(s.duration),
        );
      case 'delete':
        _deleteSession(session!);
      case 'rsvp-yes' || 'rsvp-maybe' || 'rsvp-no':
        await respondToInvite(context, _google!, invite!, switch (choice) {
          'rsvp-yes' => Rsvp.accepted,
          'rsvp-maybe' => Rsvp.tentative,
          _ => Rsvp.declined,
        });
      case 'edit-event':
        await editGoogleEvent(context, _google!, googleEvent!);
      case 'delete-event':
        await _deleteGoogleEvent(googleEvent!);
    }
  }

  // ---- Build -----------------------------------------------------------

  ({List<CalItem> timed, List<CalItem> allDay}) _items(List<DateTime> days) {
    final from = days.first;
    final to = _dayAfter(days.last);
    final timed = <CalItem>[];
    final allDay = <CalItem>[];

    for (final s in store.sessions) {
      if (!s.end.isAfter(from) || !s.start.isBefore(to)) continue;
      final project = store.project(s.project);
      if (project.hidden) continue;
      final task = store.taskById(s.taskId);
      final siblings = store.sessionsFor(s.taskId);
      timed.add(
        CalItem(
          id: 's:${s.id}',
          kind: CalKind.session,
          start: s.start,
          end: s.end,
          title: s.title,
          color: project.color,
          editable: true,
          done: task == null || task.done,
          label: siblings.length > 1
              ? '${siblings.indexWhere((o) => o.id == s.id) + 1}/${siblings.length}'
              : '',
        ),
      );
    }

    for (final e in widget.feeds?.eventsBetween(from, to) ?? const []) {
      final item = CalItem(
        // The same event can come from more than one feed.
        id: 'e:${e.feedId}:${e.id}',
        start: e.start,
        end: e.end,
        title: e.title,
        color: widget.feeds?.feed(e.feedId)?.color ?? 0xFF616161,
        allDay: e.allDay,
        // Events in Google calendars you can edit move like sessions.
        editable: e.editable && !e.allDay,
        pending: e.awaitingReply,
      );
      (e.allDay ? allDay : timed).add(item);
    }

    for (final t in [...store.openTasks, ...store.completedTasks]) {
      final due = t.due;
      if (due == null || due.isBefore(from) || !due.isBefore(to)) continue;
      final project = store.project(t.project);
      if (project.hidden) continue;
      final day = dateOnly(due);
      // How much of its estimate is blocked: "· 2h/5h", or ✓ when all of it.
      final blocking = t.done
          ? null
          : blockingStatus(t, store.sessionsFor(t.id));
      final progress = switch (blocking) {
        null => '',
        final b when b.complete => ' ✓',
        final b =>
          ' · ${formatDuration(b.blocked)}/${formatDuration(b.estimate)}',
      };
      allDay.add(
        CalItem(
          id: 't:${t.id}',
          kind: CalKind.deadline,
          start: day,
          end: _dayAfter(day),
          title:
              '${t.hasTime ? '${DateFormat.jm().format(due).replaceAll(':00', '')} ' : ''}'
              '${t.title}$progress',
          color: project.color,
          done: t.done,
          allDay: true,
        ),
      );
    }
    if (_newBlock case (final start, final end)) {
      timed.add(
        CalItem(
          id: 'new-block',
          start: start,
          end: end,
          title: '(No title)',
          color: Theme.of(context).colorScheme.primary.toARGB32(),
        ),
      );
    }
    return (timed: timed, allDay: allDay);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, ?widget.feeds]),
      builder: (context, _) {
        final days = _days;
        final prev = _daysAround(-1), next = _daysAround(1);
        // Include the neighbouring pages, which show while swiping.
        final items = _items([...prev, ...days, ...next]);
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _page(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _page(1),
            const SingleActivator(LogicalKeyboardKey.keyT): _today,
            for (final s in _Span.values)
              SingleActivator(
                LogicalKeyboardKey(s.key.toLowerCase().codeUnitAt(0)),
              ): () =>
                  _setSpan(s),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                setState(() => _selectedId = null),
            const SingleActivator(LogicalKeyboardKey.delete): _deleteSelected,
            const SingleActivator(LogicalKeyboardKey.backspace):
                _deleteSelected,
          },
          child: Focus(
            focusNode: _focusNode,
            autofocus: true,
            child: Listener(
              // Clicking anywhere in the planner gives it keyboard focus.
              onPointerDown: (_) {
                if (!_focusNode.hasFocus) _focusNode.requestFocus();
              },
              child: Row(
                children: [
                  if (_sidebarOpen && !_isPhone) ...[
                    SizedBox(
                      key: _panelKey,
                      // Narrower in small windows so the calendar keeps room.
                      width: MediaQuery.sizeOf(context).width < 1100
                          ? 250
                          : 300,
                      child: TaskPanel(
                        store: store,
                        unschedule: _unschedule,
                        feeds: widget.feeds,
                        onImport: widget.onImport,
                        onEditTask: (t) => widget.editTask(t),
                        onNewTask: (project) => widget.editTask(
                          Task(
                            id: store.newTaskId(),
                            title: '',
                            project: project,
                            createdAt: DateTime.now(),
                          ),
                          isNew: true,
                        ),
                        onToggleTask: (t, v) => _run(store.setDone(t, v)),
                        onManageFeeds: widget.onManageFeeds,
                      ),
                    ),
                    const VerticalDivider(width: 1),
                  ],
                  Expanded(
                    child: Column(
                      children: [
                        _toolbar(context, days),
                        Expanded(
                          child: WeekCalendar(
                            key: _calendarKey,
                            hourHeight: _isPhone ? 56 : 48,
                            days: days,
                            prevDays: prev,
                            nextDays: next,
                            now: widget.now,
                            items: items.timed,
                            allDayItems: items.allDay,
                            selectedId: _selectedId,
                            colorForTask: (t) => store.project(t.project).color,
                            onSelect: (i) =>
                                setState(() => _selectedId = i?.id),
                            onOpen: _open,
                            onContextMenu: _contextMenu,
                            onSwipe: _go,
                            snapToDays: _snapsToDays,
                            onScrollDays: _scrollDays,
                            onChanged: (item, start, end) {
                              final s = _session(item.id);
                              if (s != null) {
                                _run(
                                  store.saveSession(
                                    s.copyWith(start: start, end: end),
                                  ),
                                );
                              }
                              final e = _event(item.id);
                              if (e != null && e.editable) {
                                _run(_google!.move(e, start, end));
                              }
                            },
                            onCreate: _createFromSelection,
                            onDragOutside: (item, pos) => setState(
                              () => _unschedule = pos == null
                                  ? null
                                  : (title: item.title, over: _overPanel(pos)),
                            ),
                            onDropOutside: (item, pos) {
                              final s = _session(item.id);
                              if (s != null && _overPanel(pos)) {
                                _deleteSession(s, unscheduled: true);
                              }
                            },
                            onDropTask: _schedule,
                            // What's left of the task's estimate.
                            dropDurationFor: (t) =>
                                blockLengthFor(t, store.sessionsFor(t.id)),
                          ),
                        ),
                        if (_isPhone)
                          _TaskTray(
                            store: store,
                            now: _now,
                            onEditTask: (t) => widget.editTask(t),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _deleteSelected() {
    final id = _selectedId;
    if (id == null) return;
    final s = _session(id);
    if (s != null) return _deleteSession(s);
    final e = _event(id);
    if (e != null && e.editable) _deleteGoogleEvent(e);
  }

  Future<void> _deleteGoogleEvent(CalendarEvent e) async {
    setState(() => _selectedId = null);
    await deleteGoogleEvent(context, _google!, e);
  }

  Widget _toolbar(BuildContext context, List<DateTime> days) {
    final theme = Theme.of(context);
    final first = days.first, last = days.last;
    final title = first.month == last.month
        ? DateFormat.yMMMM().format(first)
        : first.year == last.year
        ? '${DateFormat.MMM().format(first)} – ${DateFormat.yMMM().format(last)}'
        : '${DateFormat.yMMM().format(first)} – ${DateFormat.yMMM().format(last)}';
    return LayoutBuilder(
      builder: (context, constraints) {
        // In narrow windows the buttons shrink to icons and the title
        // shortens instead of overflowing.
        final compact = constraints.maxWidth < 560;
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 8, 4),
          child: Row(
            children: [
              if (_isPhone)
                const SizedBox(width: 8)
              else ...[
                IconButton(
                  tooltip: _sidebarOpen ? 'Hide task list' : 'Show task list',
                  icon: Icon(_sidebarOpen ? Icons.menu_open : Icons.menu),
                  onPressed: () => setState(() => _sidebarOpen = !_sidebarOpen),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  title,
                  style: compact
                      ? theme.textTheme.titleMedium
                      : theme.textTheme.titleLarge,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (compact)
                IconButton(
                  tooltip: 'Today (T)',
                  icon: const Icon(Icons.today),
                  onPressed: _today,
                )
              else
                OutlinedButton(onPressed: _today, child: const Text('Today')),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Previous (←)',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _page(-1),
              ),
              IconButton(
                tooltip: 'Next (→)',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _page(1),
              ),
              const SizedBox(width: 4),
              PopupMenuButton<_Span>(
                tooltip: 'View',
                initialValue: _span,
                onSelected: _setSpan,
                itemBuilder: (_) => [
                  for (final s in _Span.values)
                    PopupMenuItem(
                      value: s,
                      child: Row(
                        children: [
                          Expanded(child: Text(s.label)),
                          Text(s.key, style: theme.textTheme.labelSmall),
                        ],
                      ),
                    ),
                ],
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 6 : 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      compact
                          ? const Icon(Icons.view_week_outlined, size: 18)
                          : Text(_span.label),
                      const Icon(Icons.expand_more, size: 18),
                    ],
                  ),
                ),
              ),
              if (_google case final google? when google.connected)
                if (google.pendingInvites(now: widget.now) case final invites
                    when invites.isNotEmpty)
                  IconButton(
                    tooltip: 'Invitations',
                    onPressed: () =>
                        showInvites(context, google, now: widget.now),
                    icon: Badge.count(
                      count: invites.length,
                      child: const Icon(Icons.mail_outline),
                    ),
                  ),
              ?widget.menu,
            ],
          ),
        );
      },
    );
  }
}

class _NewSessionChoice {
  const _NewSessionChoice({
    this.existing,
    this.title = '',
    this.project = '',
    this.googleCalendarKey,
    this.moreOptions = false,
  });
  final Task? existing;
  final String title;
  final String project;

  /// Set when the block should be an event in this Google calendar (its
  /// [GoogleCalendarInfo.key]) instead of a work session for a task.
  final String? googleCalendarKey;

  /// Open the full event editor (location, repeat, …) instead of creating
  /// the event right away.
  final bool moreOptions;
}

/// Asks what a block drawn on empty calendar space is for: an existing task
/// (another session for it) or a new one.
class _NewSessionDialog extends StatefulWidget {
  const _NewSessionDialog({
    required this.store,
    required this.start,
    required this.end,
    this.googleCalendars = const [],
    this.showAccounts = false,
    this.destination,
  });

  final PlannerStore store;
  final DateTime start;
  final DateTime end;

  /// Google calendars that can take a new event (empty: not connected).
  final List<GoogleCalendarInfo> googleCalendars;

  /// More than one Google account is connected: say which each calendar
  /// belongs to.
  final bool showAccounts;

  /// Preselected Google calendar key; null for a task.
  final String? destination;

  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  Task? _existing;
  String _title = '';
  String _project = '';
  late String? _calendarId = widget.destination;

  void _save() {
    if (_calendarId != null) {
      if (_title.trim().isEmpty) return;
      Navigator.pop(
        context,
        _NewSessionChoice(title: _title.trim(), googleCalendarKey: _calendarId),
      );
    } else if (_existing != null) {
      Navigator.pop(context, _NewSessionChoice(existing: _existing));
    } else if (_title.trim().isNotEmpty) {
      Navigator.pop(
        context,
        _NewSessionChoice(title: _title.trim(), project: _project.trim()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final time = DateFormat.jm();
    final tasks = widget.store.openTasks;
    final toGoogle = _calendarId != null;
    return AlertDialog(
      title: Text(toGoogle ? 'New event' : 'New session'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${DateFormat.MMMEd().format(widget.start)}, '
              '${time.format(widget.start)} – ${time.format(widget.end)}',
            ),
            if (widget.googleCalendars.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _calendarId,
                // Full width, so long calendar names can be shortened.
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Add to'),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('A task in a project'),
                  ),
                  for (final c in widget.googleCalendars)
                    DropdownMenuItem(
                      value: c.key,
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 6,
                            backgroundColor: Color(c.color),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              widget.showAccounts
                                  ? '${c.name} · ${c.account}'
                                  : 'Google · ${c.name}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _calendarId = v),
              ),
            ],
            const SizedBox(height: 12),
            if (toGoogle)
              TextField(
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Event title'),
                onChanged: (v) => _title = v,
                onSubmitted: (_) => _save(),
              )
            else ...[
              Autocomplete<Task>(
                displayStringForOption: (t) => t.title,
                optionsBuilder: (value) {
                  final q = value.text.trim().toLowerCase();
                  if (q.isEmpty) return const [];
                  return tasks.where((t) => t.title.toLowerCase().contains(q));
                },
                onSelected: (t) => setState(() => _existing = t),
                fieldViewBuilder: (context, controller, focusNode, onSubmit) =>
                    TextField(
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Task',
                        hintText: 'Type a new task or pick an existing one',
                      ),
                      onChanged: (v) => setState(() {
                        _title = v;
                        if (_existing?.title != v) _existing = null;
                      }),
                      onSubmitted: (_) => _save(),
                    ),
              ),
              const SizedBox(height: 12),
              if (_existing != null)
                Text(
                  'Adds another session to this task'
                  '${_existing!.project.isEmpty ? '' : ' in ${_existing!.project}'}.',
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                Autocomplete<String>(
                  optionsBuilder: (value) {
                    final q = value.text.toLowerCase();
                    return widget.store.projectNameSuggestions.where(
                      (p) => p.toLowerCase().contains(q),
                    );
                  },
                  onSelected: (p) => _project = p,
                  fieldViewBuilder:
                      (context, controller, focusNode, onSubmit) => TextField(
                        controller: controller,
                        focusNode: focusNode,
                        decoration: const InputDecoration(
                          labelText: 'Project',
                          hintText: 'Inbox',
                        ),
                        onChanged: (v) => _project = v,
                        onSubmitted: (_) => _save(),
                      ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        if (toGoogle)
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              _NewSessionChoice(
                title: _title.trim(),
                googleCalendarKey: _calendarId,
                moreOptions: true,
              ),
            ),
            child: const Text('More options'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Create')),
      ],
    );
  }
}

/// Phone stand-in for the sidebar: a strip of open tasks along the bottom.
/// Long-press a task and drag it up onto the calendar to schedule it; tap
/// it to edit. Tasks with nothing scheduled yet come first.
class _TaskTray extends StatefulWidget {
  const _TaskTray({
    required this.store,
    required this.now,
    required this.onEditTask,
  });
  final PlannerStore store;
  final DateTime now;
  final void Function(Task task) onEditTask;

  @override
  State<_TaskTray> createState() => _TaskTrayState();
}

class _TaskTrayState extends State<_TaskTray> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = widget.store;
    final now = widget.now;
    bool scheduled(Task t) =>
        store.sessionsFor(t.id).any((s) => s.end.isAfter(now));
    final tasks = [...store.openTasks]
      ..sort((a, b) {
        final byScheduled = (scheduled(a) ? 1 : 0) - (scheduled(b) ? 1 : 0);
        return byScheduled != 0 ? byScheduled : compareTasks(a, b);
      });
    final unscheduled = tasks.where((t) => !scheduled(t)).length;

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 1),
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      unscheduled == 0
                          ? 'Tasks · all scheduled'
                          : 'Tasks · $unscheduled to schedule',
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  if (_open)
                    Text(
                      'Hold & drag onto the calendar',
                      style: theme.textTheme.labelSmall,
                    ),
                  Icon(_open ? Icons.expand_more : Icons.expand_less),
                ],
              ),
            ),
          ),
          if (_open)
            SizedBox(
              height: 64,
              child: tasks.isEmpty
                  ? Center(
                      child: Text(
                        'No open tasks',
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      itemCount: tasks.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, i) {
                        final t = tasks[i];
                        final color = store.project(t.project).color;
                        final chip = _TrayChip(
                          task: t,
                          color: color,
                          scheduled: scheduled(t),
                        );
                        return LongPressDraggable<Task>(
                          data: t,
                          hapticFeedbackOnStart: true,
                          dragAnchorStrategy: pointerDragAnchorStrategy,
                          // Shown above the finger so you can see where it
                          // lands.
                          feedback: Transform.translate(
                            offset: const Offset(-70, -64),
                            child: Material(
                              color: Colors.transparent,
                              child: Opacity(opacity: 0.9, child: chip),
                            ),
                          ),
                          childWhenDragging: Opacity(opacity: 0.4, child: chip),
                          child: GestureDetector(
                            onTap: () => widget.onEditTask(t),
                            child: chip,
                          ),
                        );
                      },
                    ),
            ),
        ],
      ),
    );
  }
}

class _TrayChip extends StatelessWidget {
  const _TrayChip({
    required this.task,
    required this.color,
    required this.scheduled,
  });

  final Task task;
  final int color;
  final bool scheduled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(maxWidth: 180, minWidth: 90),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: Color(color), width: 3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            task.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge,
          ),
          Text(
            [
              if (task.due != null) 'Due ${formatDue(task, DateTime.now())}',
              if (scheduled) 'scheduled',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}
