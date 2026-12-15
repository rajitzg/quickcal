import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:path_provider/path_provider.dart';

/// The private key your data is stored under in Firestore
/// (`users/{key}/…`). There's no sign-in: the database rules allow only
/// this key, so anyone without it can't read or write anything. Each
/// device asks for it once and keeps it in a file in the app's own folder.
///
/// If you used the app when it had email sign-in, your key is your old
/// Firebase user ID (Firebase console → Authentication → Users → User UID),
/// so your data stays where it is.
abstract final class SyncKey {
  static Future<File> defaultFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/sync_key.txt');

  /// The saved key, or null on a device that hasn't been set up.
  static Future<String?> load({Future<File> Function()? file}) async {
    try {
      final f = await (file ?? defaultFile)();
      if (!await f.exists()) return null;
      final key = (await f.readAsString()).trim();
      return isValid(key) ? key : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String key, {Future<File> Function()? file}) async {
    final f = await (file ?? defaultFile)();
    await f.parent.create(recursive: true);
    await f.writeAsString(key.trim());
  }

  static Future<void> clear({Future<File> Function()? file}) async {
    final f = await (file ?? defaultFile)();
    if (await f.exists()) await f.delete();
  }

  static const _alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  /// A new random key: 32 letters and digits (about 190 bits), so it can't
  /// be guessed.
  static String generate() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 32; i++) _alphabet[random.nextInt(_alphabet.length)],
    ].join();
  }

  /// Long enough not to be guessable, and usable as a Firestore document id.
  static bool isValid(String key) =>
      RegExp(r'^[A-Za-z0-9_-]{20,128}$').hasMatch(key.trim());

  /// The Firestore security rules that allow only [key]. Paste them in the
  /// Firebase console → Firestore Database → Rules.
  static String rulesFor(String key) =>
      '''rules_version = '2';

// Taskflow: there's no sign-in; only the app's sync key can read or
// write, and only its own data.
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{key}/{document=**} {
      allow read, write: if key == '$key';
    }
  }
}
''';

  /// Checks with the server that the database rules accept [key]. Returns
  /// a problem to show, or null if it works (or the device is offline,
  /// in which case it's checked when it next syncs).
  static Future<String?> check(
    String key, {
    FirebaseFirestore? firestore,
  }) async {
    final db = firestore ?? FirebaseFirestore.instance;
    try {
      await db
          .collection('users')
          .doc(key)
          .collection('settings')
          .doc('projects')
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));
      return null;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        return 'The database doesn\'t accept this key. Check that it\'s '
            'typed right, and that your Firestore rules allow it (copy them '
            'below).';
      }
      return null; // Offline or unreachable: try when it syncs.
    } catch (_) {
      return null;
    }
  }
}
