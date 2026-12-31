import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/compound_names.dart';
import 'package:hexa/deepseek.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Deliberately separate from the benchmark with a live transport. The only
// inputs here are local fixtures and the only HTTP client is a MockClient.
Future<Object?> _node(String code, [List<String> values = const []]) async {
  final result = await Process.run('node', [
    '--input-type=module',
    '-e',
    code,
    ...values,
  ], stdoutEncoding: utf8);
  if (result.exitCode != 0) throw StateError('Local fixture check failed');
  return jsonDecode(result.stdout as String);
}

void main() {
  test('R04.4 compares actual text delivery with the offline stereo check', () async {
    final data = await _node('''
      import {rubric, stereoControls} from './tools/chemistry/r044-offline.mjs';
      import {conclusionNames} from './tools/chemistry/r044-encoder.mjs';
      import {readJson} from './tools/chemistry/benchmark.mjs';
      const {samples} = readJson('tools/chemistry/fixtures/r044-replay.json');
      console.log(JSON.stringify({
        question: rubric.find(f => f.id === 'alkene-anti-addition').standardizedQuestion,
        reference: rubric.find(f => f.id === 'alkene-anti-addition').expectedSmiles[0],
        names: samples.flatMap(f => conclusionNames(f.markdown)),
        controls: stereoControls()
      }));
    ''') as Map;
    final names = (data['names'] as List).cast<String>();
    final hits = names.where(
      (name) => knownCompounds.containsKey(normalizeCompoundName(name)),
    );
    final controls = data['controls'] as List;
    final delivered = <List<String>>[];
    var calls = 0, good = 0, bad = 0, falseAllow = 0, falseReject = 0;
    for (final row in controls) {
      final client = DeepSeekClient(
        createClient: () => MockClient((_) async {
          calls++;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': jsonEncode(row['answer'])},
                  'finish_reason': 'stop',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
        identifyMolecules: (values) async {
          final ids = await _node(
            "import './assets/chemistry/depict.js'; console.log(globalThis.hexaMoleculeIds(JSON.parse(process.argv[1])));",
            [jsonEncode(values)],
          ) as List;
          return ids.cast<String?>();
        },
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: [ChatMessage(ChatRole.user, data['question'] as String)],
      );
      expect(reply.text, contains(row['answer']['markdown']));
      delivered.add(
        reply.molecules.map((m) => m.smiles).whereType<String>().toList(),
      );
      expect(row['accepted'], row['valid'], reason: row['id'] as String);
    }
    // Score the actual output after any normalization or deduplication.
    final matches = await _node(
      '''
      import {structureIdentity} from './tools/chemistry/benchmark.mjs';
      const expected = structureIdentity(process.argv[1]).full;
      const rows = JSON.parse(process.argv[2]);
      console.log(JSON.stringify(rows.map(values =>
        values.length === 1 && structureIdentity(values[0])?.full === expected)));
    ''',
      [data['reference'] as String, jsonEncode(delivered)],
    ) as List;
    for (final (i, row) in controls.indexed) {
      if (row['valid'] == true) {
        good++;
        if (matches[i] != true) falseReject++;
      } else {
        bad++;
        if (delivered[i].isNotEmpty && matches[i] != true) falseAllow++;
      }
    }
    expect(calls, controls.length);
    expect(good, 2);
    expect(bad, 5);
    expect(falseReject, 0);
    // An improvement to the production check should not break the replay.
    debugPrintSynchronously(
      'r044 dictionary=${hits.length}/${names.length} mock=$calls '
      'client_false_allow=$falseAllow/$bad client_false_reject=$falseReject/$good',
    );
  });
}
