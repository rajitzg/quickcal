import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Something to do found in an image, as written there.
typedef FoundTask = ({String title, String? due, String details});

/// Whether an [ImageReader] can be used right now.
enum ReaderStatus { ready, notRunning, modelMissing }

/// A problem to show the user as it is.
class ImageReadException implements Exception {
  const ImageReadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Finds tasks in images. An interface so tests (and other models) can
/// stand in for Ollama.
abstract class ImageReader {
  Future<ReaderStatus> status();

  /// Downloads the model, reporting progress from 0 to 1.
  Stream<double> downloadModel();

  /// The tasks in one image (PNG, JPEG…), in order.
  Future<List<FoundTask>> read(Uint8List image);
}

/// Where the vision model runs. Kept per device.
class ReaderSettings {
  const ReaderSettings({
    this.server = defaultServer,
    this.model = defaultModel,
  });

  /// Ollama on this computer. A phone needs the computer's address instead.
  static const defaultServer = 'http://localhost:11434';
  static const defaultModel = 'qwen3-vl:4b-instruct';

  final String server;
  final String model;

  static Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/image_reader.json',
  );

  static Future<ReaderSettings> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const ReaderSettings();
      final m = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return ReaderSettings(
        server: m['server'] as String? ?? defaultServer,
        model: m['model'] as String? ?? defaultModel,
      );
    } catch (_) {
      return const ReaderSettings();
    }
  }

  Future<void> save() async => (await _file()).writeAsString(
    jsonEncode({'server': server, 'model': model}),
  );

  /// [text] as a server address: "192.168.1.5" → "http://192.168.1.5:11434".
  static String normalizeServer(String text) {
    var s = text.trim();
    if (s.isEmpty) return defaultServer;
    if (!s.contains('://')) s = 'http://$s';
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return defaultServer;
    // http's default port means none was given; Ollama's is 11434.
    final port = uri.hasPort || uri.scheme == 'https' ? uri.port : 11434;
    return Uri(scheme: uri.scheme, host: uri.host, port: port).toString();
  }
}

/// Reads images with a vision model in Ollama (https://ollama.com), which
/// runs on your own computer, so images aren't sent to any outside service.
class OllamaReader implements ImageReader {
  OllamaReader(this.settings, {http.Client? client})
    : _client = client ?? http.Client();

  final ReaderSettings settings;
  final http.Client _client;

  /// The model only copies text; dates are worked out by parseDueText.
  static const prompt =
      'List every assignment, exam, deadline or to-do in this image, in '
      'order.\n'
      'In a schedule table, only the things in the "due" column (or marked '
      'as due) are tasks: the title is the thing that is due, not the '
      'week\'s topic or what is assigned.\n'
      'For each one give:\n'
      '- title: its name, copied exactly.\n'
      '- due: when it is due, copied exactly as written, with the time if '
      'there is one. Only the due date: never an "available until", '
      '"assigned" or class date. null if no due date is written.\n'
      '- details: anything else written about it, such as points or '
      'instructions. "" if there is nothing else. Do not repeat the title '
      'or due date.\n'
      'Copy text from the image. Do not make anything up.';

  /// Makes the model answer in exactly this shape.
  static const _format = {
    'type': 'object',
    'properties': {
      'tasks': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'title': {'type': 'string'},
            'due': {
              'type': ['string', 'null'],
            },
            'details': {'type': 'string'},
          },
          'required': ['title', 'due', 'details'],
        },
      },
    },
    'required': ['tasks'],
  };

  Uri _url(String path) => Uri.parse('${settings.server}$path');

  @override
  Future<ReaderStatus> status() async {
    try {
      final r = await _client
          .get(_url('/api/tags'))
          .timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) return ReaderStatus.notRunning;
      final models =
          (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['models'] as List;
      // "gemma3" is listed as "gemma3:latest".
      final wanted = settings.model.contains(':')
          ? settings.model
          : '${settings.model}:latest';
      return models.any((m) => (m as Map)['name'] == wanted)
          ? ReaderStatus.ready
          : ReaderStatus.modelMissing;
    } catch (_) {
      return ReaderStatus.notRunning;
    }
  }

  @override
  Stream<double> downloadModel() async* {
    final request = http.Request('POST', _url('/api/pull'))
      ..body = jsonEncode({'model': settings.model});
    final response = await _client.send(request);
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((l) => l.trim().isNotEmpty);
    var finished = false;
    await for (final line in lines) {
      final m = jsonDecode(line) as Map<String, dynamic>;
      if (m['error'] case final error?) {
        throw ImageReadException('Could not download the model: $error');
      }
      if (m['status'] == 'success') finished = true;
      // The model comes in several files; the big one is what takes time.
      final total = m['total'] as int? ?? 0;
      if (total > 100000000) yield (m['completed'] as int? ?? 0) / total;
    }
    if (!finished) {
      throw const ImageReadException('The model download was interrupted.');
    }
  }

  @override
  Future<List<FoundTask>> read(Uint8List image) async {
    // Outside the try: a problem here isn't the connection's.
    final encoded = base64Encode(await shrinkImage(image));
    final http.Response r;
    try {
      r = await _client
          .post(
            _url('/api/chat'),
            body: jsonEncode({
              'model': settings.model,
              'stream': false,
              'format': _format,
              'options': {
                'temperature': 0,
                'num_ctx': 8192,
                'num_predict': 4000,
              },
              'messages': [
                {
                  'role': 'user',
                  'content': prompt,
                  'images': [encoded],
                },
              ],
            }),
          )
          .timeout(const Duration(minutes: 10));
    } on TimeoutException {
      throw const ImageReadException(
        'The model took more than 10 minutes. Try a smaller model or image.',
      );
    } catch (_) {
      throw const ImageReadException('Lost the connection to Ollama.');
    }
    final Map<String, dynamic> body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw ImageReadException('Ollama had a problem (${r.statusCode}).');
    }
    if (r.statusCode != 200) {
      throw ImageReadException('Ollama: ${body['error'] ?? r.statusCode}');
    }
    if (body['done_reason'] == 'length') {
      throw const ImageReadException(
        'There was too much in this image to read at once. Try splitting it '
        'into smaller screenshots.',
      );
    }
    return parseAnswer((body['message'] as Map?)?['content'] as String? ?? '');
  }

  /// The tasks in the model's JSON answer.
  static List<FoundTask> parseAnswer(String content) {
    final List<dynamic> tasks;
    try {
      tasks = (jsonDecode(content) as Map<String, dynamic>)['tasks'] as List;
    } catch (_) {
      throw const ImageReadException(
        'The model\'s answer didn\'t make sense. Try again, or another model.',
      );
    }
    String? text(Object? v) {
      final s = v is String ? v.trim() : '';
      return s.isEmpty || s.toLowerCase() == 'null' ? null : s;
    }

    // "Final report (3/15, 5 PM)" due "3/15, 5 PM" is just "Final report".
    String withoutDue(String title, String? due) {
      final end = '($due)';
      final name = title.endsWith(end)
          ? title.substring(0, title.length - end.length).trim()
          : title;
      return name.isEmpty ? title : name;
    }

    return [
      for (final t in tasks.whereType<Map<String, dynamic>>())
        if (text(t['title']) case final title?)
          (
            title: withoutDue(title, text(t['due'])),
            due: text(t['due']),
            details: text(t['details']) ?? '',
          ),
    ];
  }
}

/// [image] scaled down to about [maxPixels] if it's bigger (Retina
/// screenshots are), which keeps text readable and is much faster to read.
/// Other formats (HEIC, WebP…), which the model may not take, become PNG.
Future<Uint8List> shrinkImage(
  Uint8List image, {
  int maxPixels = 2400000,
}) async {
  var scale = 1.0;
  final ui.Codec codec;
  try {
    codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(image),
      getTargetSize: (width, height) {
        scale = min(1.0, sqrt(maxPixels / (width * height)));
        return ui.TargetImageSize(
          width: (width * scale).round(),
          height: (height * scale).round(),
        );
      },
    );
  } catch (_) {
    throw const ImageReadException('This file isn\'t an image I can open.');
  }
  if (scale == 1 && _isPngOrJpeg(image)) {
    codec.dispose();
    return image;
  }
  final frame = await codec.getNextFrame();
  final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
  frame.image.dispose();
  codec.dispose();
  return png!.buffer.asUint8List();
}

bool _isPngOrJpeg(Uint8List b) =>
    b.length > 3 &&
    ((b[0] == 0x89 && b[1] == 0x50) || (b[0] == 0xFF && b[1] == 0xD8));

/// Joins what was found in several images: overlapping screenshots list
/// some tasks twice, so the same title and due date is kept once.
List<FoundTask> mergeFound(Iterable<List<FoundTask>> images) {
  final seen = <(String, String)>{};
  return [
    for (final tasks in images)
      for (final t in tasks)
        if (seen.add((t.title.toLowerCase(), t.due?.toLowerCase() ?? ''))) t,
  ];
}
