import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taskflow/data/memory_planner_store.dart';
import 'package:taskflow/import/due_text.dart';
import 'package:taskflow/import/image_reader.dart';
import 'package:taskflow/models/project_calendar.dart';
import 'package:taskflow/models/task.dart';
import 'package:taskflow/screens/import_screen.dart';

final now = DateTime(2026, 12, 25, 10); // a Friday

class FakeReader implements ImageReader {
  FakeReader(this.answers, {this.current = ReaderStatus.ready});
  final List<Object> answers;
  ReaderStatus current;
  var reads = 0;

  @override
  Future<ReaderStatus> status() async => current;

  @override
  Stream<double> downloadModel() async* {
    yield 0.5;
    current = ReaderStatus.ready;
  }

  @override
  Future<List<FoundTask>> read(Uint8List image) async {
    final a = answers[reads++];
    if (a is Completer<List<FoundTask>>) return a.future;
    if (a is List<FoundTask>) return a;
    throw a;
  }
}

Future<Uint8List> png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.white, BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  group('parseDueText', () {
    void reads(String text, DateTime date, {bool time = true}) => test(
      text,
      () => expect(parseDueText(text, now), (date: date, hasTime: time)),
    );

    reads('Jan 16 at 11:59pm', DateTime(2027, 1, 16, 23, 59));
    reads('Feb 6 at 5pm', DateTime(2027, 2, 6, 17));
    reads('Feb 13 at 1:30pm', DateTime(2027, 2, 13, 13, 30));
    reads('1/14, 11:59 PM', DateTime(2027, 1, 14, 23, 59));
    reads('Mini-Project 1 (1/14, 11:59 PM)', DateTime(2027, 1, 14, 23, 59));
    reads('March 1, 2027, 11:59 PM PST', DateTime(2027, 3, 1, 23, 59));
    reads('Thu, January 14th', DateTime(2027, 1, 14), time: false);
    reads('Sept. 3', DateTime(2027, 9, 3), time: false);
    reads('14 May 2027 17:00', DateTime(2027, 5, 14, 17));
    reads('2027-01-14T23:59:00', DateTime(2027, 1, 14, 23, 59));
    reads('3/15/27 at noon', DateTime(2027, 3, 15, 12));
    reads('Jan 5 at 12:00 a.m.', DateTime(2027, 1, 5));
    reads('Jan 5 midnight', DateTime(2027, 1, 5, 23, 59));
    reads('tonight at 11:59pm', DateTime(2026, 12, 25, 23, 59));
    reads('Tomorrow', DateTime(2026, 12, 26), time: false);
    reads('by Monday', DateTime(2026, 12, 28), time: false);
    reads('Friday 5pm', DateTime(2026, 12, 25, 17));
    reads('next Friday', DateTime(2027, 1, 1), time: false);
    // Recently past, not almost a year away.
    reads('Dec 18 at 11:59pm', DateTime(2026, 12, 18, 23, 59));
    reads('Feb 29', DateTime(2028, 2, 29), time: false);

    for (final text in ['No Due Date', 'TBD', '', 'Feb 30', '100 pts']) {
      test('"$text" has no date', () => expect(parseDueText(text, now), null));
    }
    test('null has no date', () => expect(parseDueText(null, now), null));
  });

  group('OllamaReader', () {
    OllamaReader reader(
      FutureOr<http.Response> Function(http.Request) handler, {
      String model = 'm:1',
    }) => OllamaReader(
      ReaderSettings(model: model),
      client: MockClient((r) async => handler(r)),
    );
    http.Response tags(List<String> names) => http.Response(
      jsonEncode({
        'models': [
          for (final n in names) {'name': n},
        ],
      }),
      200,
    );
    http.Response answer(Object content, {String reason = 'stop'}) =>
        http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'message': {'content': content},
              'done_reason': reason,
            }),
          ),
          200,
        );

    test('status: ready, model missing, not running', () async {
      expect(await reader((_) => tags(['m:1'])).status(), ReaderStatus.ready);
      expect(
        await reader((_) => tags(['m:latest']), model: 'm').status(),
        ReaderStatus.ready,
      );
      expect(
        await reader((_) => tags(['x:1'])).status(),
        ReaderStatus.modelMissing,
      );
      expect(
        await reader((_) => throw http.ClientException('refused')).status(),
        ReaderStatus.notRunning,
      );
    });

    testWidgets('sends the image and reads the answer', (tester) async {
      await tester.runAsync(() async {
        final image = await png(20, 10);
        late Map<String, dynamic> sent;
        final found = await reader((r) {
          sent = jsonDecode(r.body) as Map<String, dynamic>;
          return answer(
            '{"tasks":[{"title":" HW 1 – é ","due":"Jan 16","details":"10 pts"},'
            '{"title":"Survey","due":null,"details":""},'
            '{"title":"","due":"Jan 1","details":""}]}',
          );
        }).read(image);
        expect(found, [
          (title: 'HW 1 – é', due: 'Jan 16', details: '10 pts'),
          (title: 'Survey', due: null, details: ''),
        ]);
        expect(sent['model'], 'm:1');
        final message = (sent['messages'] as List).single as Map;
        expect(
          base64Decode((message['images'] as List).single as String),
          image,
        );
      });
    });

    test('a due date repeated in the name is dropped', () {
      final found = OllamaReader.parseAnswer(
        '{"tasks":[{"title":"Report (3/15, 5 PM)","due":"3/15, 5 PM",'
        '"details":""},{"title":"Quiz (ch. 3)","due":"3/1","details":""}]}',
      );
      expect(found.map((t) => t.title), ['Report', 'Quiz (ch. 3)']);
    });

    testWidgets('problems are explained', (tester) async {
      await tester.runAsync(() async {
        final image = await png(4, 4);
        Matcher says(String text) => throwsA(
          isA<ImageReadException>().having(
            (e) => e.message,
            'message',
            contains(text),
          ),
        );
        await expectLater(
          reader((_) => answer('{"tasks":[', reason: 'length')).read(image),
          says('too much'),
        );
        await expectLater(
          reader((_) => answer('hello')).read(image),
          says('make sense'),
        );
        await expectLater(
          reader((_) => http.Response('{"error":"no vision support"}', 400))
              .read(image),
          says('no vision support'),
        );
        await expectLater(
          reader((_) => answer('{}')).read(Uint8List.fromList([1, 2, 3])),
          says('isn\'t an image'),
        );
      });
    });

    testWidgets('big images are shrunk, small ones left alone', (tester) async {
      await tester.runAsync(() async {
        final small = await png(100, 50);
        expect(await shrinkImage(small), same(small));
        final shrunk = await shrinkImage(await png(400, 200), maxPixels: 20000);
        final frame = await (await ui.instantiateImageCodec(shrunk))
            .getNextFrame();
        expect((frame.image.width, frame.image.height), (200, 100));
      });
    });

    test('download progress, and a failed download', () async {
      http.Response lines(List<Map<String, Object>> l) =>
          http.Response(l.map(jsonEncode).join('\n'), 200);
      expect(
        await reader(
          (_) => lines([
            {'status': 'pulling manifest'},
            {'status': 'pulling', 'total': 2000000000, 'completed': 500000000},
            {'status': 'pulling', 'total': 500, 'completed': 500},
            {'status': 'success'},
          ]),
        ).downloadModel().toList(),
        [0.25],
      );
      await expectLater(
        reader(
          (_) => lines([
            {'error': 'not found'},
          ]),
        ).downloadModel().toList(),
        throwsA(isA<ImageReadException>()),
      );
    });

    test('server addresses', () {
      const f = ReaderSettings.normalizeServer;
      expect(f(''), 'http://localhost:11434');
      expect(f('192.168.1.5'), 'http://192.168.1.5:11434');
      expect(f('mac.local:9000'), 'http://mac.local:9000');
      expect(f('http://10.0.0.2:11434/'), 'http://10.0.0.2:11434');
    });

    test('overlapping screenshots list a task once', () {
      const a = (title: 'HW 1', due: 'Jan 16', details: '');
      const b = (title: 'hw 1', due: 'jan 16', details: '5 pts');
      const c = (title: 'HW 1', due: 'Jan 30', details: '');
      expect(
        mergeFound([
          [a],
          [b, c],
        ]),
        [a, c],
      );
    });
  });

  group('ImportScreen', () {
    late Uint8List image;
    late MemoryPlannerStore store;

    Future<void> pump(
      WidgetTester tester,
      ImageReader reader, {
      int images = 1,
    }) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      image = (await tester.runAsync(() => png(8, 8)))!;
      store = MemoryPlannerStore(
        projects: const [ProjectCalendar(name: 'CSE 446', color: 0xFF8E24AA)],
        tasks: [
          Task(
            id: 'old',
            title: 'Homework 0',
            project: 'CSE 446',
            createdAt: DateTime(2026),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ImportScreen(
                      store: store,
                      project: 'CSE 446',
                      reader: reader,
                      pickImages: () async => List.filled(images, image),
                      now: now,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> findTasks(WidgetTester tester) async {
      await tester.tap(find.text('Add images'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find tasks'));
      await tester.pumpAndSettle();
    }

    const hw1 = (
      title: 'Homework 1',
      due: 'Jan 16 at 11:59pm',
      details: '100 pts',
    );
    const survey = (title: 'Survey', due: null, details: '');
    const old = (title: 'homework 0', due: 'Jan 9', details: '');

    testWidgets('checked tasks are added to the project', (tester) async {
      await pump(
        tester,
        FakeReader([
          [old, hw1],
          [hw1, survey],
        ]),
        images: 2,
      );
      await findTasks(tester);
      expect(find.text('Image says “Jan 16 at 11:59pm”'), findsOneWidget);
      expect(find.text('Sat, Jan 16, 2027 11:59\u202fPM'), findsOneWidget);
      // Already there, so not ticked.
      expect(find.text('Already in this project'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Survey'),
        'Course survey',
      );
      await tester.pump();
      await tester.tap(find.text('Add 2 tasks'));
      await tester.pumpAndSettle();
      expect(find.text('Added 2 tasks to CSE 446'), findsOneWidget);
      expect(
        store.openTasks
            .where((t) => t.id != 'old')
            .map((t) => (t.title, t.notes, t.project, t.due, t.hasTime)),
        [
          (
            'Homework 1',
            '100 pts',
            'CSE 446',
            DateTime(2027, 1, 16, 23, 59),
            true,
          ),
          ('Course survey', '', 'CSE 446', null, false),
        ],
      );
    });

    testWidgets('nothing is added without pressing Add', (tester) async {
      await pump(
        tester,
        FakeReader([
          [hw1],
        ]),
      );
      await findTasks(tester);
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: find.text('Add 0 tasks'),
                matching: find.bySubtype<ButtonStyleButton>(),
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(store.openTasks, hasLength(1));
    });

    testWidgets('a failed read is shown, and can be retried', (tester) async {
      await pump(
        tester,
        FakeReader([
          const ImageReadException('Lost the connection to Ollama.'),
          [hw1],
        ]),
      );
      await findTasks(tester);
      expect(find.text('Lost the connection to Ollama.'), findsOneWidget);
      await tester.tap(find.text('Find tasks'));
      await tester.pumpAndSettle();
      expect(find.text('Add 1 task'), findsOneWidget);
      expect(find.text('Lost the connection to Ollama.'), findsNothing);
    });

    testWidgets('a cancelled read is ignored when it finishes', (tester) async {
      final slow = Completer<List<FoundTask>>();
      await pump(tester, FakeReader([slow]));
      await tester.tap(find.text('Add images'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find tasks'));
      await tester.pump();
      expect(find.text('Reading the image…'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      slow.complete([hw1]);
      await tester.pumpAndSettle();
      expect(find.text('Add 1 task'), findsNothing);
      expect(find.text('Find tasks'), findsOneWidget);
    });

    testWidgets('setup: install Ollama, then download the model', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final reader = FakeReader([], current: ReaderStatus.notRunning);
      await pump(tester, reader);
      expect(find.text('Get Ollama'), findsOneWidget);
      reader.current = ReaderStatus.modelMissing;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download model'));
      await tester.pumpAndSettle();
      expect(find.text('Download model'), findsNothing);
      expect(find.text('Add images'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('on a phone, asks for the computer\'s address', (tester) async {
      await pump(tester, FakeReader([], current: ReaderStatus.notRunning));
      expect(find.text('Set address'), findsOneWidget);
      expect(find.text('Get Ollama'), findsNothing);
    });
  });
}
