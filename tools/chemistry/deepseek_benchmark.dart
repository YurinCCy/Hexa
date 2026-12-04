import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/deepseek.dart';
import 'package:hexa/molecule_renderer.dart' show RouteMoleculeIssue;

const _enabled = bool.fromEnvironment('HEXA_RUN_LIVE_BENCHMARK');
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
