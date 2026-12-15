import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/sync_key.dart';
import 'package:taskflow/screens/sync_key_screen.dart';

void main() {
  group('SyncKey', () {
    test('new keys are long, random and valid', () {
      final a = SyncKey.generate(), b = SyncKey.generate();
      expect(a, hasLength(32));
      expect(a, isNot(b));
      expect(SyncKey.isValid(a), isTrue);
    });

    test('an old Firebase user ID works as a key', () {
      expect(SyncKey.isValid('8r2cSbz9uVXH7TpiaXbK5VeE1Wa2'), isTrue);
    });

    test('short or path-like keys are refused', () {
      expect(SyncKey.isValid('short'), isFalse);
      expect(SyncKey.isValid('abcdefghij/klmnopqrstuvw'), isFalse);
      expect(SyncKey.isValid(''), isFalse);
    });

    test('saved, loaded and cleared in a file', () async {
      final dir = await Directory.systemTemp.createTemp('synckey');
      addTearDown(() => dir.delete(recursive: true));
      Future<File> file() async => File('${dir.path}/sync_key.txt');
      expect(await SyncKey.load(file: file), isNull);
      await SyncKey.save(' 8r2cSbz9uVXH7TpiaXbK5VeE1Wa2\n', file: file);
      expect(await SyncKey.load(file: file), '8r2cSbz9uVXH7TpiaXbK5VeE1Wa2');
      await SyncKey.clear(file: file);
      expect(await SyncKey.load(file: file), isNull);
    });

    test('the rules allow exactly that key', () {
      final rules = SyncKey.rulesFor('8r2cSbz9uVXH7TpiaXbK5VeE1Wa2');
      expect(
        rules,
        contains(
          "allow read, write: if key == '8r2cSbz9uVXH7TpiaXbK5VeE1Wa2';",
        ),
      );
      expect(rules, contains('match /users/{key}/{document=**}'));
    });
  });

  group('setup screen', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('synckey'));
    tearDown(() => dir.delete(recursive: true));

    Future<List<String>> pump(WidgetTester tester, {String? problem}) async {
      final connected = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SyncKeySetupScreen(
            onConnected: connected.add,
            check: (_) async => problem,
            keyFile: () async => File('${dir.path}/sync_key.txt'),
          ),
        ),
      );
      return connected;
    }

    testWidgets('a key that is too short is explained', (tester) async {
      final connected = await pump(tester);
      await tester.enterText(find.byType(TextField), 'abc');
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('at least 20 letters'), findsOneWidget);
      expect(connected, isEmpty);
    });

    testWidgets('a key the database refuses is not saved', (tester) async {
      final connected = await pump(tester, problem: 'Not allowed');
      await tester.enterText(
        find.byType(TextField),
        '8r2cSbz9uVXH7TpiaXbK5VeE1Wa2',
      );
      await tester.tap(find.text('Connect'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.text('Not allowed'), findsOneWidget);
      expect(connected, isEmpty);
    });

    testWidgets('a good key is saved and connects', (tester) async {
      final connected = await pump(tester);
      await tester.enterText(
        find.byType(TextField),
        '8r2cSbz9uVXH7TpiaXbK5VeE1Wa2',
      );
      // Once a whole key is typed, the rules can be copied.
      await tester.pump();
      expect(find.text('Copy rules'), findsOneWidget);
      await tester.tap(find.text('Connect'));
      // Saving the key is real file I/O.
      for (var i = 0; i < 20 && connected.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(connected, ['8r2cSbz9uVXH7TpiaXbK5VeE1Wa2']);
      final saved = await tester.runAsync(
        () => File('${dir.path}/sync_key.txt').readAsString(),
      );
      expect(saved, '8r2cSbz9uVXH7TpiaXbK5VeE1Wa2');
    });

    testWidgets('a first device can make a new key', (tester) async {
      await pump(tester);
      await tester.tap(find.text('First device? Create a new key'));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(SyncKey.isValid(field.controller!.text), isTrue);
      expect(find.text('Copy rules'), findsOneWidget);
    });
  });
}
