import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/project_calendar.dart';

/// Project calendar settings live in one document:
/// `users/{uid}/settings/projects`.
class ProjectRepository {
  ProjectRepository(this.uid, {FirebaseFirestore? firestore})
    : _db = firestore ?? FirebaseFirestore.instance;

  final String uid;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _doc =>
      _db.collection('users').doc(uid).collection('settings').doc('projects');

  static List<ProjectCalendar> _parse(Map<String, dynamic>? data) => [
    for (final m in data?['projects'] as List<dynamic>? ?? const [])
      ProjectCalendar.fromMap(Map<String, dynamic>.from(m as Map)),
  ];

  /// The saved projects, and whether that list can be trusted: it came
  /// from the server, or the document is in the local cache. A missing
  /// document read only from the cache (e.g. right after installing) says
  /// nothing about what the server has.
  Stream<({List<ProjectCalendar> projects, bool confirmed})> watch() => _doc
      .snapshots(includeMetadataChanges: true)
      .map(
        (snap) => (
          projects: _parse(snap.data()),
          confirmed: snap.exists || !snap.metadata.isFromCache,
        ),
      );

  /// Replaces the whole list. Prefer [update].
  Future<void> save(List<ProjectCalendar> projects) => _doc.set({
    'projects': [for (final p in projects) p.toMap()],
  });

  /// Applies [change] to the server's current list, atomically, so projects
  /// another device saved (or this one hasn't loaded) are kept.
  Future<void> update(
    List<ProjectCalendar> Function(List<ProjectCalendar> current) change,
  ) => _db.runTransaction((tx) async {
    final snap = await tx.get(_doc);
    tx.set(_doc, {
      'projects': [for (final p in change(_parse(snap.data()))) p.toMap()],
    });
  });
}
