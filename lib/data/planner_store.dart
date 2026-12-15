import 'package:flutter/foundation.dart';

import '../logic/task_views.dart';
import '../models/project_calendar.dart';
import '../models/task.dart';
import '../models/work_session.dart';

/// What [PlannerStore.deleteTask] removed, so it can be undone.
class DeletedTask {
  const DeletedTask(this.task, this.sessions);
  final Task task;
  final List<WorkSession> sessions;
}

/// Tasks, scheduled sessions and project calendars for one user.
///
/// Screens read from this and call its write methods; implementations are
/// backed by Firestore ([FirestorePlannerStore]) or memory (tests and the
/// browser demo). Writes update the in-memory lists immediately.
abstract class PlannerStore extends ChangeNotifier {
  bool get loaded;
  Object? get error;

  List<Task> get openTasks;

  /// Most recently completed tasks.
  List<Task> get completedTasks;

  /// Sessions starting on or after the earliest date passed to
  /// [ensureSessionsFrom] (by default, two weeks ago).
  List<WorkSession> get sessions;

  /// Saved projects with their calendar settings. A project is saved when
  /// it's created or first used, and stays until it's deleted, even with no
  /// tasks in it.
  List<ProjectCalendar> get savedProjects;

  /// [savedProjects] has loaded. Until then nothing is added to it, so as
  /// not to overwrite the saved list.
  bool get projectsLoaded => true;

  /// Makes sure [sessions] covers everything from [from] onward.
  void ensureSessionsFrom(DateTime from);

  String newTaskId();
  String newSessionId();

  /// Creates or updates a task. Renames propagate to its sessions.
  Future<void> saveTask(Task task);
  Future<void> setDone(Task task, bool done);

  /// Deletes a task and all of its sessions.
  Future<DeletedTask> deleteTask(Task task);
  Future<void> restoreTask(DeletedTask deleted);

  Future<void> saveSession(WorkSession session);
  Future<void> deleteSession(WorkSession session);

  Future<void> saveProjects(List<ProjectCalendar> projects);

  /// Changes the saved projects: [change] gets the current list and returns
  /// the new one. Stores that sync apply it to the server's copy, so a
  /// device with an out-of-date (or not yet loaded) list can't overwrite
  /// projects it doesn't know about.
  Future<void> updateProjects(
    List<ProjectCalendar> Function(List<ProjectCalendar> current) change,
  ) => saveProjects(change(savedProjects));

  // ---- Derived helpers -------------------------------------------------

  Task? taskById(String id) =>
      openTasks.where((t) => t.id == id).firstOrNull ??
      completedTasks.where((t) => t.id == id).firstOrNull;

  /// Settings for [name], falling back to its default color.
  ProjectCalendar project(String name) =>
      savedProjects.where((p) => p.name == name.trim()).firstOrNull ??
      ProjectCalendar.defaults(name.trim());

  /// Every project that has open tasks, sessions or saved settings: Inbox
  /// first, then A–Z.
  List<ProjectCalendar> get allProjects {
    final names = <String>{
      for (final t in openTasks) t.project.trim(),
      for (final s in sessions) s.project.trim(),
      for (final p in savedProjects) p.name,
    };
    final sorted = names.toList()
      ..sort((a, b) {
        if (a.isEmpty) return -1;
        if (b.isEmpty) return 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    return [for (final n in sorted) project(n)];
  }

  /// Project names for autocomplete, including empty projects.
  List<String> get projectNameSuggestions => {
    ...projectNames(openTasks),
    for (final p in savedProjects)
      if (p.name.isNotEmpty) p.name,
  }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// Saves any of [names] that isn't a saved project yet, with default
  /// settings, so it stays around after its tasks are done or deleted.
  Future<void> rememberProjects(Iterable<String> names) async {
    if (!projectsLoaded) return;
    List<String> missingFrom(List<ProjectCalendar> projects) {
      final known = {for (final p in projects) p.name};
      return {
        for (final n in names)
          if (n.trim().isNotEmpty && !known.contains(n.trim())) n.trim(),
      }.toList();
    }

    if (missingFrom(savedProjects).isEmpty) return;
    await updateProjects(
      (current) => [
        ...current,
        for (final n in missingFrom(current)) ProjectCalendar.defaults(n),
      ],
    );
  }

  /// Deletes a project. Its tasks (and their sessions) move to the Inbox.
  Future<void> deleteProject(String name) async {
    for (final t in [...openTasks, ...completedTasks]) {
      if (t.project.trim() == name) await saveTask(t.copyWith(project: ''));
    }
    await updateProjects(
      (current) => [
        for (final p in current)
          if (p.name != name) p,
      ],
    );
  }

  /// Creates or updates one project's settings.
  Future<void> saveProject(ProjectCalendar p) => updateProjects(
    (current) => [
      for (final o in current)
        if (o.name != p.name) o,
      p,
    ],
  );

  /// Renames a project everywhere: settings, tasks and sessions.
  Future<void> renameProject(String from, String to) async {
    to = to.trim();
    if (from == to) return;
    await updateProjects((current) {
      final settings =
          (current.where((p) => p.name == from).firstOrNull ??
                  ProjectCalendar.defaults(from))
              .copyWith(name: to);
      return [
        for (final o in current)
          if (o.name != from && o.name != to) o,
        settings,
      ];
    });
    for (final t in [...openTasks, ...completedTasks]) {
      if (t.project.trim() == from) await saveTask(t.copyWith(project: to));
    }
  }

  List<WorkSession> sessionsFor(String taskId) =>
      sessions.where((s) => s.taskId == taskId).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
}
