import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/attachment_vision.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/deepseek.dart';
import 'package:hexa/molecule_renderer.dart'
    show MoleculeRenderer, RouteMoleculeIssue;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'r02_review.dart';

const _enabled = bool.fromEnvironment('HEXA_RUN_LIVE_BENCHMARK');
const _paired = bool.fromEnvironment('HEXA_RUN_PAIRED_COMPARISON');
const _usagePattern =
    r'^answer(?:_retry)? prompt_tokens=(\d+) completion_tokens=(\d+)$';

Future<List<Object?>> _chemistryCheck(
  String operation,
  List<Object?> input,
) async {
  final result = await Process.run('node', [
    '--input-type=module',
    '-e',
    "import './assets/chemistry/depict.js'; "
        'process.stdout.write(globalThis[process.argv[1]](JSON.parse(process.argv[2])));',
    operation,
    jsonEncode(input),
  ]);
  if (result.exitCode != 0) throw StateError('OpenChemLib check failed');
  return (jsonDecode(result.stdout as String) as List).cast<Object?>();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('R02 preflight enforces independent per-batch request limits', () async {
    for (var batch = 0; batch < 2; batch++) {
      final limits = _R02BatchLimits();
      final forwarded = <String>[];
      _ComparisonTransport transport() => _ComparisonTransport(
        (request) {
          limits.reserve(request);
          return {};
        },
        saveAnswers: false,
        key: 'synthetic-key',
        delegate: MockClient((request) async {
          forwarded.add(request.url.path);
          return http.Response('{}', forwarded.length == 2 ? 503 : 200);
        }),
      );

      final uploader = transport();
      final model = transport();
      addTearDown(uploader.close);
      addTearDown(model.close);
      Future<int> send(http.Client client, String path) async {
        final request = http.Request(
          'POST',
          Uri.https('api.deepseek.com', path),
        );
        return (await http.Response.fromStream(await client.send(request)))
            .statusCode;
      }

      expect(await send(uploader, '/files'), 200);
      await expectLater(
        send(model, '/files'),
        throwsA(_R02RequestRejected.uploadLimit),
      );
      await expectLater(
        send(model, '/unexpected'),
        throwsA(_R02RequestRejected.unsupportedRequest),
      );
      expect(await send(model, '/chat/completions'), 503);
      for (var request = 0; request < 5; request++) {
        expect(await send(model, '/chat/completions'), 200);
      }
      await expectLater(
        send(model, '/chat/completions'),
        throwsA(_R02RequestRejected.modelLimit),
      );
      expect(forwarded, ['/files', ...List.filled(6, '/chat/completions')]);
    }
  });
  test(
    'R02 preflight reviews candidates locally and writes only scores and metrics',
    _preflightR02Report,
  );
  test(
    'R02 preflight records only a sanitized 400 category after upload rejection',
    () => _preflightR02Report(rejectUpload: true),
  );
  test(
    'Run A through Hexa and retain the exact initial answer request for direct comparisons',
    _compareWithApplication,
    skip: !_paired,
    timeout: const Timeout(Duration(minutes: 30)),
  );
  test(
    'Compare DeepSeek modes on the fixed organic chemistry text set',
    () async {
      final key = Platform.environment['DEEPSEEK_API_KEY']?.trim();
      if (key == null || key.isEmpty) {
        fail('Set DEEPSEEK_API_KEY before running the live benchmark.');
      }
      final fixture = File('tools/chemistry/fixtures/chemistry-rubric.json');
      final rubric = (jsonDecode(await fixture.readAsString()) as List)
          .cast<Map>();
      final output = File(
        'build/chemistry/deepseek-text-${DateTime.now().millisecondsSinceEpoch}.json',
      );
      await output.parent.create(recursive: true);
      // Fail locally before sending requests if the packaged checks are unavailable.
      expect(await _chemistryCheck('hexaRouteMoleculeIssues', ['CCO']), [null]);
      final usage = RegExp(_usagePattern);
      final runs = [
        for (final mode in DeepSeekAnswerMode.values)
          {
            'mode': mode.name,
            'model': mode.model,
            'source': 'live',
            'cases': <String, Object?>{},
          },
      ];
      for (final item in rubric) {
        // Alternate modes per question so a temporary outage does not affect one mode only.
        for (final (index, mode) in DeepSeekAnswerMode.values.indexed) {
          var calls = 0;
          var meteredCalls = 0;
          var promptTokens = 0;
          var completionTokens = 0;
          final client = DeepSeekClient(
            checkRouteMolecules: (input) async => [
              for (final value in await _chemistryCheck(
                'hexaRouteMoleculeIssues',
                input,
              ))
                value == null
                    ? null
                    : RouteMoleculeIssue.fromJson(value) ??
                          RouteMoleculeIssue.unsupported,
            ],
            checkRouteStructures: (steps) async => [
              for (final value in await _chemistryCheck('hexaRouteStepChecks', [
                for (final (kind, start, target) in steps)
                  [kind, start, target],
              ]))
                value as bool?,
            ],
            onDiagnostic: (event) {
              if (event == 'answer started' ||
                  event == 'answer_retry started') {
                calls++;
              }
              final match = usage.firstMatch(event);
              if (match == null) return;
              meteredCalls++;
              promptTokens += int.parse(match[1]!);
              completionTokens += int.parse(match[2]!);
            },
          );
          final stopwatch = Stopwatch()..start();
          Object? response;
          String? failure;
          try {
            final reply = await client.answer(
              apiKey: key,
              messages: [
                ChatMessage(ChatRole.user, item['question'] as String),
              ],
              mode: mode,
              stream: true,
            );
            response = jsonDecode(reply.toJson()['content']! as String);
          } catch (error) {
            failure = error.runtimeType.toString();
          }
          stopwatch.stop();
          (runs[index]['cases'] as Map<String, Object?>)[item['id']
              as String] = {
            'response': response,
            'milliseconds': stopwatch.elapsedMilliseconds,
            'requests': calls,
            'unmeteredRequests': calls > meteredCalls
                ? calls - meteredCalls
                : 0,
            'promptTokens': calls > 0 && calls == meteredCalls
                ? promptTokens
                : null,
            'completionTokens': calls > 0 && calls == meteredCalls
                ? completionTokens
                : null,
            'failure': ?failure,
          };
          await output.writeAsString(
            const JsonEncoder.withIndent('  ').convert({'runs': runs}),
          );
        }
      }
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 50)),
  );
}

Future<void> _preflightR02Report({bool rejectUpload = false}) async {
  const prompt = 'synthetic-r02-private-prompt';
  const key = 'synthetic-r02-private-key';
  const fileId = 'file-api-synthetic-r02-private-ref';
  const answerText = 'synthetic-r02-private-answer';
  const candidateOnly = '<script>synthetic-r02-candidate-only</script>';
  const uploadErrorEcho = 'synthetic-r02-private-upload-error';
  final directory = await Directory.systemTemp.createTemp('hexa-r02-');
  addTearDown(() async {
    await for (final entity in directory.list()) {
      if (entity is File) await entity.delete();
    }
    await directory.delete();
  });
  final image = File('${directory.path}/synthetic-r02-image.png');
  await image.writeAsBytes(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGfcAAAAASUVORK5CYII=',
    ),
  );
  final manifest = File('${directory.path}/input.json');
  await manifest.writeAsString(
    jsonEncode({
      'cases': [
        {
          'id': 'mock-page',
          'question': prompt,
          'image': image.path,
          'review_labels': ['17', '18', '22'],
        },
      ],
    }),
  );
  final forwarded = <String>[];
  final ready = Completer<Uri>();
  final run = _compareWithApplication(
    environment: {
      'DEEPSEEK_API_KEY': key,
      'HEXA_COMPARISON_CASES': manifest.path,
      'HEXA_COMPARISON_R02': '1',
      'HEXA_COMPARISON_SAVE_ANSWERS': '1',
      'HEXA_COMPARISON_GROUPS': 'B',
    },
    reportDirectory: directory,
    onReviewReady: ready.complete,
    createTransportClient: () => MockClient((request) async {
      forwarded.add(request.url.path);
      if (request.url.path == '/files') {
        if (rejectUpload) {
          return http.Response(
            jsonEncode({
              'error': {
                'param': 'filename',
                'code': uploadErrorEcho,
                'message': uploadErrorEcho,
              },
            }),
            400,
          );
        }
        return http.Response(jsonEncode({'id': fileId}), 201);
      }
      expect(request.body, contains(fileId));
      final output = switch (forwarded.length) {
        2 => {
          'questions': [
            for (final label in ['17', '18'])
              {
                'label': label,
                'kind': 'completion',
                'blanks': 1,
                'synthesis': false,
              },
          ],
        },
        3 => {
          'checks': [
            {
              'question_id': '1',
              'blanks': ['CCO'],
              'blank_checks': [
                {'reactants': [], 'rule': null},
              ],
            },
            {
              'question_id': '2',
              'blanks': ['CCCC'],
              'blank_checks': [
                {'reactants': [], 'rule': null},
              ],
            },
          ],
        },
        4 || 5 => {
          'answers': [
            {
              'question_id': '1',
              'label': '17',
              'kind': 'completion',
              'markdown': answerText,
              'internal_fixture': candidateOnly,
              'molecules': [
                {'name': '第一空', 'smiles': 'CCO'},
              ],
            },
            {
              'question_id': '2',
              'label': '18',
              'kind': 'completion',
              'markdown': 'synthetic-r02-rejected-answer',
              'molecules': [
                {'name': '第二题候选', 'smiles': 'CO'},
              ],
            },
          ],
        },
        _ => throw StateError('Unexpected synthetic request.'),
      };
      if (forwarded.length == 4) expect(request.body, contains(prompt));
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': jsonEncode(output)},
              'finish_reason': 'stop',
            },
          ],
          'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );
  final address = await Future.any([
    ready.future,
    run.then<Uri>((_) => throw StateError('Synthetic review did not start.')),
  ]).timeout(const Duration(seconds: 15));
  final browser = HttpOverrides.runWithHttpOverrides(
    http.Client.new,
    _R02LoopbackOverrides(),
  );
  addTearDown(browser.close);
  final preview = await browser.get(address);
  final unauthorized = await browser.get(address.replace(path: '/wrong'));
  final invalid = await browser.post(
    address,
    body: {'q0': prompt, 'q1': 'pending', 'q2': 'missing'},
  );
  final submit = await browser.post(
    address,
    body: {
      'q0': rejectUpload ? 'missing' : 'correct',
      'q1': rejectUpload ? 'missing' : 'pending',
      'q2': 'missing',
    },
  );
  await run;
  expect(preview.statusCode, 200);
  expect(preview.headers['cache-control'], 'no-store');
  expect(unauthorized.statusCode, 404);
  expect(invalid.statusCode, 400);
  expect(submit.statusCode, 200);
  final files = await directory.list().toList();
  expect(files, hasLength(3));
  final report = files.whereType<File>().singleWhere(
    (file) => file.uri.pathSegments.last.startsWith('r02-'),
  );
  final contents = await report.readAsString();
  for (final value in [
    prompt,
    key,
    fileId,
    answerText,
    uploadErrorEcho,
    'synthetic-r02-candidate-only',
    'synthetic-r02-rejected-answer',
    image.path,
    'baselineRequest',
    'finalAnswer',
  ]) {
    expect(contents, isNot(contains(value)));
  }
  final result = (jsonDecode(contents)['results'] as List).single as Map;
  expect(result.containsKey('response'), isFalse);
  if (rejectUpload) {
    expect(forwarded, ['/files']);
    expect(result['requests'], 1);
    expect((result['calls'] as List).single, containsPair('status', 400));
    expect(result['upload_bad_request_category'], 'filename');
    expect(preview.body, isNot(contains(uploadErrorEcho)));
    return;
  }
  expect(forwarded, ['/files', ...List.filled(4, '/chat/completions')]);
  final rows = RegExp(
    r'<fieldset>.*?</fieldset>',
    dotAll: true,
  ).allMatches(preview.body).map((match) => match[0]!).toList();
  expect(rows, hasLength(3));
  expect(rows[0], contains('第 17 题'));
  expect(rows[0], contains('&lt;script&gt;synthetic-r02-candidate-only'));
  expect(rows[0], isNot(contains(candidateOnly)));
  expect(rows[0].split('<h2>最终展示</h2>').last, contains(answerText));
  expect(
    rows[0].split('<h2>最终展示</h2>').last,
    isNot(contains('candidate-only')),
  );
  expect(rows[1], contains('第 18 题'));
  expect(rows[1], contains('首轮'));
  expect(rows[1], contains('重试'));
  expect(
    rows[1].split('<h2>最终展示</h2>').first,
    contains('synthetic-r02-rejected-answer'),
  );
  expect(rows[1].split('<h2>最终展示</h2>').last, contains('待核对'));
  expect(rows[2], contains('第 22 题'));
  expect(rows[2], contains('该题无最终展示条目'));
  expect(result['requests'], 5);
  expect(result.containsKey('failure'), isFalse);
  expect(result.containsKey('upload_bad_request_category'), isFalse);
  expect(result['review'], {
    'status': 'submitted',
    'questions': [
      {'label': '17', 'verdict': 'correct'},
      {'label': '18', 'verdict': 'pending'},
      {'label': '22', 'verdict': 'missing'},
    ],
  });
  expect((result['calls'] as List).last, containsPair('prompt_tokens', 10));
  expect((result['calls'] as List).last, containsPair('finish', 'stop'));
}

class _R02LoopbackOverrides extends HttpOverrides {}

Future<void> _compareWithApplication({
  Map<String, String>? environment,
  http.Client Function()? createTransportClient,
  Directory? reportDirectory,
  void Function(Uri)? onReviewReady,
}) async {
  final env = environment ?? Platform.environment;
  final r02 = env['HEXA_COMPARISON_R02'] == '1';
  final key = env['DEEPSEEK_API_KEY']?.trim();
  final path = env['HEXA_COMPARISON_CASES'];
  final cap = r02
      ? 14
      : int.tryParse(env['HEXA_COMPARISON_A_MAX_REQUESTS'] ?? '');
  if (key == null || key.isEmpty || path == null || cap == null || cap < 1) {
    fail(
      'Set the API credential, fixture manifest and maximum A-group HTTP requests.',
    );
  }
  final manifest = jsonDecode(await File(path).readAsString()) as Map;
  final selected = env['HEXA_COMPARISON_IDS']?.split(',');
  final cases = (manifest['cases'] as List)
      .cast<Map<String, dynamic>>()
      .where((item) => selected == null || selected.contains(item['id']))
      .toList();
  if (selected != null && selected.length != cases.length) {
    fail('Unknown or duplicated comparison case ID.');
  }
  if (cases.isEmpty ||
      cases.any(
        (item) =>
            (item['question'] ?? item['standardizedQuestion']) is! String ||
            (item['image'] != null && item['question'] is! String),
      )) {
    fail(
      'Each A-group fixture needs a question and an optional local image path.',
    );
  }
  if (r02 &&
      (cases.length > 2 ||
          cases.any(
            (item) =>
                item['image'] is! String ||
                (item['image'] as String).trim().isEmpty ||
                item['id'] is! String ||
                !RegExp(r'^[a-zA-Z0-9_-]{1,32}$')
                    .hasMatch(item['id'] as String) ||
                r02ReviewLabels(item['review_labels']) == null,
          ))) {
    fail(
      'R02 needs up to two batches with a short ID, one image and review_labels.',
    );
  }
  final save = !r02 && env['HEXA_COMPARISON_SAVE_ANSWERS'] == '1';
  final directory = reportDirectory?.path ?? 'build/chemistry';
  final prefix = r02 ? 'r02' : 'paired';
  final base = '$directory/$prefix-${DateTime.now().millisecondsSinceEpoch}';
  final output = File('$base-A.json');
  await output.parent.create(recursive: true);
  expect(await _chemistryCheck('hexaMoleculeIds', ['CCO']), [isA<String>()]);
  var calls = 0;
  final results = <Map<String, Object?>>[];
  final pairedCases = <Map<String, Object?>>[];
  for (final item in cases) {
    final limits = r02 ? _R02BatchLimits() : null;
    final labels = r02 ? r02ReviewLabels(item['review_labels'])! : null;
    final candidates = <R02Candidate>[];
    Map<String, Object?>? baseline;
    final events = <String>[];
    final requests = <Map<String, Object?>>[];
    var stage = 'upload';
    final client = DeepSeekClient(
      createClient: () => _ComparisonTransport(
        (request) {
          limits?.reserve(request);
          if (calls >= cap) {
            throw StateError('A-group API request limit reached');
          }
          calls++;
          final record = <String, Object?>{'stage': stage};
          if (request is http.Request &&
              request.url.path == '/chat/completions') {
            final body = (jsonDecode(request.body) as Map)
                .cast<String, Object?>();
            if (!r02 && stage == 'answer') baseline ??= body;
            record['expectsJson'] = true;
            for (final field in [
              'model',
              'thinking',
              'reasoning_effort',
              'max_tokens',
              'stream',
              'response_format',
            ]) {
              if (body[field] case final Object value) record[field] = value;
            }
          }
          requests.add(record);
          return record;
        },
        saveAnswers: save,
        key: key,
        delegate: createTransportClient?.call(),
        onCandidate: r02 ? candidates.add : null,
      ),
      onDiagnostic: (event) {
        if (!r02) events.add(event);
        if (event.endsWith(' started')) stage = event.split(' ').first;
      },
      identifyMolecules: (smiles) async =>
          (await _chemistryCheck('hexaMoleculeIds', smiles)).cast<String?>(),
      inspectStructure: (smiles) async => MoleculeRenderer.readStructureFacts(
        (await _chemistryCheck('hexaMoleculeFacts', [smiles])).single,
      ),
      alignAbsoluteStereo: (smiles, configuration) async =>
          (await _chemistryCheck('hexaAlignAbsoluteStereo', [
                smiles,
                configuration,
              ])).single
              as String?,
      checkRouteMolecules: (smiles) async => [
        for (final result in await _chemistryCheck(
          'hexaRouteMoleculeIssues',
          smiles,
        ))
          if (result == null)
            null
          else
            RouteMoleculeIssue.fromJson(result) ??
                RouteMoleculeIssue.unsupported,
      ],
      checkRouteStructures: (steps) async =>
          (await _chemistryCheck('hexaRouteStepChecks', [
            for (final (kind, start, target) in steps) [kind, start, target],
          ])).cast<bool?>(),
    );
    final watch = Stopwatch()..start();
    ChatMessage? response;
    String? failure;
    String? uploadBadRequestCategory;
    try {
      final files = <DraftAttachment>[
        if (item['image'] case final String image)
          await DraftAttachment.read(XFile(image)),
      ];
      final attachments = [
        for (final file in files)
          await client.upload(apiKey: key, attachment: file),
      ];
      response = await client.answer(
        apiKey: key,
        stream: true,
        messages: [
          ChatMessage(
            ChatRole.user,
            (item['question'] ?? item['standardizedQuestion']) as String,
            attachments: attachments,
          ),
        ],
        imageViews: await prepareAttachmentViews(files, uploaded: attachments),
      );
    } catch (error) {
      failure = error is _R02RequestRejected
          ? error.name
          : error.runtimeType.toString();
      if (error is ChatFailure) {
        uploadBadRequestCategory = error.uploadBadRequestCategory?.name;
      }
    }
    watch.stop();
    final grades = labels == null
        ? null
        : await reviewR02Batch(
            labels: labels,
            candidates: candidates,
            answers: response?.answers ?? const [],
            onReady:
                onReviewReady ??
                (uri) => stdout.writeln('R02 ${item['id']} 本地阅卷 $uri'),
          );
    results.add({
      'id': item['id'],
      'group': 'A',
      'repetition': 1,
      if (!r02) 'events': events,
      'requests': requests.length,
      'calls': requests,
      'milliseconds': watch.elapsedMilliseconds,
      'failure': ?failure,
      if (r02) 'upload_bad_request_category': ?uploadBadRequestCategory,
      if (labels != null)
        'review': {
          'status': grades == null ? 'unreviewed' : 'submitted',
          'questions':
              grades ??
              [
                for (final label in labels)
                  {'label': label, 'verdict': 'unreviewed'},
              ],
        },
      if (save && response != null)
        'response': jsonDecode(
          _redact(response.toJson()['content']! as String, key),
        ),
    });
    if (!r02) {
      pairedCases.add({
        'id': item['id'],
        'baselineRequest': ?baseline,
        'standardizedQuestion': item['standardizedQuestion'],
        'standardizedHistory': item['standardizedHistory'],
        'inputTokenEstimate': item['inputTokenEstimate'],
      });
    }
    await output.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert({'source': 'liveApplication', 'results': results}),
    );
    if (r02 && grades == null) break;
  }
  if (r02) return;
  final groups = env['HEXA_COMPARISON_GROUPS'];
  if (groups == null) return;
  final runDirect = env['HEXA_RUN_DIRECT_COMPARISON'] == '1';
  final process = await Process.start('node', [
    'tools/chemistry/compare-models.mjs',
    '--cases',
    '-',
    '--groups',
    groups,
    '--repeats',
    env['HEXA_COMPARISON_REPEATS'] ?? '1',
    if (runDirect) ...[
      '--execute',
      '--out',
      '$base-direct.json',
      '--max-requests',
      env['HEXA_COMPARISON_DIRECT_MAX_REQUESTS'] ?? '0',
      '--max-estimated-usd',
      env['HEXA_COMPARISON_DIRECT_MAX_ESTIMATED_USD'] ?? '0',
      if (save) '--save-answers',
    ],
  ]);
  final planJson = utf8.decoder.bind(process.stdout).join();
  final stderr = utf8.decoder.bind(process.stderr).join();
  process.stdin.write(jsonEncode({'cases': pairedCases}));
  await process.stdin.close();
  final status = await process.exitCode;
  await File('$base-plan.json').writeAsString(await planJson);
  final error = await stderr;
  if (status != 0) fail('Direct comparison failed: $error');
}

enum _R02RequestRejected { uploadLimit, modelLimit, unsupportedRequest }

class _R02BatchLimits {
  final _remaining = {'/files': 1, '/chat/completions': 6};

  void reserve(http.BaseRequest request) {
    final path = request.url.path;
    final remaining = _remaining[path];
    if (request.method != 'POST' ||
        request.url.origin != 'https://api.deepseek.com' ||
        remaining == null) {
      throw _R02RequestRejected.unsupportedRequest;
    }
    if (remaining == 0) {
      throw path == '/files'
          ? _R02RequestRejected.uploadLimit
          : _R02RequestRejected.modelLimit;
    }
    _remaining[path] = remaining - 1;
  }
}

String _redact(String content, String key) => content
    .replaceAll(key, '[redacted]')
    .replaceAll(
      RegExp(r'\b(?:file-api-|sk-)[\w-]+|data:image/[^\s"`]+'),
      '[redacted]',
    );

class _ComparisonTransport extends http.BaseClient {
  _ComparisonTransport(
    this.onStart, {
    required this.saveAnswers,
    required this.key,
    http.Client? delegate,
    this.onCandidate,
  }) : _delegate = delegate ?? http.Client();

  final Map<String, Object?> Function(http.BaseRequest) onStart;
  final bool saveAnswers;
  final String key;
  final void Function(R02Candidate)? onCandidate;
  final http.Client _delegate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final record = onStart(request);
    final stopwatch = Stopwatch()..start();
    request.followRedirects = false;
    try {
      final response = await _delegate.send(request);
      record['status'] = response.statusCode;
      final collect =
          response.statusCode == 200 && request.url.path == '/chat/completions';
      final stream =
          response.headers['content-type']?.contains('text/event-stream') ??
          false;
      return http.StreamedResponse(
        _observe(
          response.stream,
          record,
          stopwatch,
          collect: collect,
          stream: stream,
        ),
        response.statusCode,
        headers: response.headers,
      );
    } catch (error) {
      record['failure'] = error.runtimeType.toString();
      record['milliseconds'] = stopwatch.elapsedMilliseconds;
      rethrow;
    }
  }

  Stream<List<int>> _observe(
    Stream<List<int>> input,
    Map<String, Object?> record,
    Stopwatch stopwatch, {
    required bool collect,
    required bool stream,
  }) async* {
    final bytes = <int>[];
    try {
      await for (final chunk in input) {
        if (collect) bytes.addAll(chunk);
        yield chunk;
      }
    } finally {
      record['milliseconds'] = stopwatch.elapsedMilliseconds;
      if (collect) {
        _readReply(utf8.decode(bytes, allowMalformed: true), stream, record);
      }
    }
  }

  void _readReply(String raw, bool stream, Map<String, Object?> record) {
    final content = StringBuffer();
    final lines = stream
        ? const LineSplitter()
              .convert(raw)
              .where((line) => line.startsWith('data:'))
              .map((line) => line.substring(5).trim())
        : [raw];
    for (final line in lines) {
      if (line == '[DONE]') break;
      try {
        final payload = jsonDecode(line);
        if (payload case {'usage': final Map usage}) {
          for (final field in [
            'prompt_tokens',
            'completion_tokens',
            'total_tokens',
            'prompt_cache_hit_tokens',
          ]) {
            if (usage[field] case final int count) record[field] = count;
          }
          if (usage['completion_tokens_details'] case {
            'reasoning_tokens': final int count,
          }) {
            record['reasoning_tokens'] = count;
            if (usage['completion_tokens'] case final int completion) {
              final details = usage['completion_tokens_details'] as Map;
              final safety = details['safety_tokens'];
              if (safety == null || safety is int) {
                final visible = completion - count - (safety as int? ?? 0);
                if (visible >= 0) record['finalTokens'] = visible;
              }
            }
          }
        }
        if (payload case {'choices': [final Map choice, ...]}) {
          if (choice['finish_reason'] case final String reason
              when const {
                'stop',
                'length',
                'aborted',
                'content_filter',
                'insufficient_system_resource',
                'tool_calls',
              }.contains(reason)) {
            record['finish'] = reason;
          }
          if (choice[stream ? 'delta' : 'message'] case {
            'content': final String delta,
          }) {
            content.write(delta);
          }
        }
      } on FormatException {
        record['malformedEnvelope'] = true;
      }
    }
    final finalAnswer = content.toString();
    record['contentChars'] = finalAnswer.trim().length;
    try {
      record['jsonParsed'] = jsonDecode(finalAnswer) is Map;
    } on FormatException {
      record['jsonParsed'] = false;
    }
    if (saveAnswers) record['finalAnswer'] = _redact(finalAnswer, key);
    if (record['stage'] case 'answer' || 'answer_retry'
        when finalAnswer.isNotEmpty) {
      onCandidate?.call((
        stage: record['stage'] as String,
        content: finalAnswer,
      ));
    }
  }

  @override
  void close() => _delegate.close();
}
