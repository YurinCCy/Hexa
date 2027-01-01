import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/deepseek.dart';
import 'package:hexa/molecule_renderer.dart';
import 'package:hexa/synthesis_route.dart';
import 'package:hexa/worksheet_correction.dart';
import 'package:hexa/worksheet_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Agreed mechanism endpoints cannot conceal a second unsupported ring closure', () async {
    const start = 'CCOC(=O)C1CC=CCC1C(C)=O';
    const product = 'O=C1CC(=O)C2CC=CCC12';
    var checked = 0;
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      checkRouteStructures: (steps) async {
        expect(steps, [('two_ring_closures', start, product)]);
        checked++;
        return [false];
      },
      createClient: () => MockClient((request) async {
        final messages = jsonDecode(request.body)['messages'] as List;
        final system = messages.first['content'] as String;
        if (system.contains('本轮只记录原题题号')) {
          return _reply(
            jsonEncode({
              'questions': [
                {'label': '五、2', 'kind': 'mechanism'},
              ],
            }),
          );
        }
        if (system.contains('独立核对这些题号对应的反应')) {
          return _reply(
            jsonEncode({
              'checks': [
                {
                  'question_id': '1',
                  'reactants': [start],
                  'product': product,
                },
              ],
            }),
          );
        }
        return _reply(
          jsonEncode({
            'question_count': 1,
            'answers': [
              {
                'label': '五、2',
                'question_id': '1',
                'markdown': '经 Dieckmann 缩合关环，再次发生分子内羟醛缩合。',
                'source_starting_materials': [
                  {'name': '底物', 'smiles': start},
                ],
                'source_target': product,
                'electron_arrows': [
                  {'from': '烯醇负离子', 'to': '酯羰基'},
                ],
              },
            ],
          }),
        );
      }),
    );
    final answer = await client.answer(
      apiKey: 'fixture',
      messages: _worksheet(),
    );
    expect(checked, 2);
    expect(answer.answers.single.routeNote, contains('连续两次关环'));
    expect(answer.answers.single.electronArrows, isEmpty);
  });

  for (final (name, smiles, issue) in [
    ('1，3-二氯丙烷', 'ClCCCl', '名称与结构不一致'),
    ('1,3-dichloropropane', 'ClCCCCl', '有 3 个碳'),
    ('1,2-二氯乙烷', 'CC(Cl)Cl', '名称与结构不一致'),
    ('1,2-二氯乙烷', 'C(CCl)Cl', null),
    ('1,2-二氯乙烷', 'ClCCCl', null),
  ]) {
    test(
      'Confirmed repair checks the actual feedstock $name ($smiles)',
      () async {
        var calls = 0;
        final client = DeepSeekClient(
          identifyMolecules: (values) async => [
            for (final value in values) value == 'C(CCl)Cl' ? 'ClCCCl' : value,
          ],
          inspectStructure: (value) async => (
            aromaticRings: 0,
            bromine: 0,
            chlorine: 2,
            carbonCount: value == 'ClCCCCl' ? 3 : 2,
            ketoneBranchDistance: null,
            singleRingSize: null,
            acyclicHydrocarbon: false,
            complexRings: false,
            stereoCenters: 0,
            stereo: <String>[],
          ),
          createClient: () => MockClient((request) async {
            calls++;
            if (calls == 2) {
              expect(request.body, contains('第 1 步的原料'));
              expect(request.body, contains(issue!));
              expect(request.body, contains('已确认目标产物'));
            }
            final answer = _routeAnswer('五、2', 'CCCC', 'CCCCO');
            final step = ((answer['route'] as Map)['steps'] as List).single;
            step['substrates'] = [
              {'name': name, 'smiles': smiles},
            ];
            step['conditions'] = '四氢呋喃作溶剂，随后酸化';
            return _reply(
              jsonEncode({
                'answers': [answer],
              }),
            );
          }),
        );
        final result = await client.repairWorksheet(
          apiKey: 'fixture',
          original: _worksheet().single,
          correction: const WorksheetCorrection(
            '五、2',
            start: 'CCCC',
            target: 'CCCCO',
          ),
          sourceCandidates: const WorksheetCandidates(
            materialConstraint: '不超过两碳',
          ),
        );
        expect(calls, issue == null ? 1 : 2);
        expect(result.answers.single.hasDrawableRoute, issue == null);
        if (issue != null) {
          expect(result.answers.single.routeNote, contains(issue));
        }
      },
    );
  }

  for (final (description, shortChain, conflictingProduct) in [
    ('accepts a verified pair despite conflicting candidates', false, false),
    ('holds a short chain even when both candidates agree', true, false),
    ('holds the pair when the printed product disagrees', false, true),
  ]) {
    test('Reverse completion $description', () async {
      const product = 'CCOC(=O)C(CCc1ccccc1)C=O';
      const formate = 'O=COCC';
      const short = 'CCOC(=O)CCc1ccccc1';
      final ester = shortChain ? short : 'CCOC(=O)CCCc1ccccc1';
      var checks = 0;
      final reply = await DeepSeekClient(
        identifyMolecules: (values) async => values,
        checkRouteStructures: (steps) async {
          checks++;
          expect(steps.single, (
            'blank_ethyl_formate_formylation',
            '$formate.$ester',
            product,
          ));
          return [!shortChain];
        },
        createClient: () => MockClient((request) async {
          final messages = jsonDecode(request.body)['messages'] as List;
          final system = messages.first['content'] as String;
          if (system.contains('本轮只记录原题题号')) {
            return _reply(
              jsonEncode({
                'questions': [
                  {'label': '15', 'kind': 'completion', 'blanks': 2},
                ],
              }),
            );
          }
          if (system.contains('独立核对这些题号对应的反应')) {
            return _reply(
              jsonEncode({
                'checks': [
                  {
                    'question_id': '1',
                    'blanks': [formate, short],
                    'blank_side': 'reactant',
                    'printed_product': conflictingProduct
                        ? 'CCOC(=O)C(Cc1ccccc1)C=O'
                        : product,
                    'reactant_rule': 'ethyl_formate_formylation',
                  },
                ],
              }),
            );
          }
          return _reply(
            jsonEncode({
              'answers': [
                {
                  'question_id': '1',
                  'label': '15',
                  'kind': 'completion',
                  'source_target': product,
                  'markdown': '按两空顺序填写反应物。',
                  'molecules': [
                    {'name': '(a)', 'smiles': formate},
                    {'name': '(b)', 'smiles': ester},
                  ],
                  'blank_inputs': [[], []],
                },
              ],
            }),
          );
        }),
      ).answer(apiKey: 'fixture', messages: _worksheet());
      final answer = reply.answers.single;
      expect(answer.label, '15');
      if (shortChain || conflictingProduct) {
        expect(answer.molecules.map((m) => m.smiles), [formate, ester]);
        expect(answer.molecules.map((m) => m.name), everyElement(contains('待核对')));
        expect(answer.blankNotes, hasLength(2));
        expect(answer.blankNotes, everyElement(isNotNull));
      } else {
        expect(answer.molecules.map((item) => item.smiles), [formate, ester]);
        expect(answer.blankNotes, isEmpty);
      }
      expect(checks > 0, !conflictingProduct);
    });
  }

  for (final timeout in [true, false]) {
    test('保留单空题待核对的讲解与结构（${timeout ? '辅助核验超时' : '数量不符'}）', () async {
      final reply = await DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        createClient: () => MockClient((request) async {
          final messages = jsonDecode(request.body)['messages'] as List;
          final system = messages.first['content'] as String;
          if (system.contains('本轮只记录原题题号')) {
            return _reply(jsonEncode({
              'questions': [
                {'label': '17', 'kind': 'completion', 'blanks': 1},
              ],
            }));
          }
          if (system.contains('独立核对这些题号对应的反应')) {
            if (timeout) throw TimeoutException('reaction_evidence');
            return _reply(jsonEncode({
              'checks': [
                {'question_id': '1', 'blanks': ['CCO']},
              ],
            }));
          }
          return _reply(jsonEncode({
            'question_count': 1,
            'answers': [
              {
                'label': '17',
                'question_id': '1',
                'kind': 'completion',
                'markdown': '还原后生成乙醇。',
                'molecules': [
                  if (!timeout) {'name': '乙醛', 'smiles': 'CC=O'},
                  {'name': '乙醇', 'smiles': 'CCO'},
                ],
              },
            ],
          }));
        }),
      ).answer(apiKey: 'fixture', messages: _worksheet());
      final answer = reply.answers.single;
      expect(answer.routeNote, contains('待核对'));
      expect(answer.blankNotes.single,
          contains(timeout ? '独立读图' : '题面 1 空，作答给了 2 个结构'));
      final saved = QuestionAnswer.parse(answer.toJson())!;
      expect(saved.text, '还原后生成乙醇。');
      expect(saved.molecules.map((m) => m.smiles), [if (!timeout) 'CC=O', 'CCO']);
      expect(saved.molecules.last.name, contains('待核对'));
      final request = reply.toRequestJson(DateTime.now())['content'] as String;
      expect(request, isNot(contains('乙醇')));
      expect(request, isNot(contains('CCO')));
    });
  }

  group('Confirmed worksheet completion', () {
    const printedProduct = 'CCOC(=O)C(CCc1ccccc1)C=O';
    const formate = 'CCOC=O';
    const ester = 'CCOC(=O)CCCc1ccccc1';
    const diester = 'CCOC(=O)CCCCCC(=O)OCC';
    const cyclicEster = 'CCOC(=O)C1CCCCC1=O';
    const ketone = 'O=C1CCCCC1';

    Future<ChatMessage> solve({
      required String label,
      required String confirmation,
      required Map<String, Object?> evidence,
      required Map<String, Object?> answer,
      CheckRouteStructures? check,
      bool invalidFirstAnswer = false,
    }) async {
      final stages = <String>[];
      final reply =
          await DeepSeekClient(
            identifyMolecules: (values) async => values,
            checkRouteStructures: check,
            createClient: () => MockClient((request) async {
              final messages = jsonDecode(request.body)['messages'] as List;
              final system = messages.first['content'] as String;
              final payload = jsonEncode(messages);
              expect(payload, contains('file-api-fixture'));
              expect(payload, isNot(contains('file-api-other')));
              if (system.contains('本轮只记录原题题号')) {
                stages.add('inventory');
                return _reply(
                  jsonEncode({
                    'questions': [
                      for (final number in ['15', '16'])
                        {'label': number, 'kind': 'completion', 'blanks': 2},
                    ],
                  }),
                );
              }
              expect(payload, contains(confirmation.split('\n').first));
              expect(payload, contains(confirmation.split('\n').last));
              expect(payload, isNot(contains('只清点这次追问')));
              expect(system, contains(label == '15' ? '空位是反应物' : '空位是产物'));
              expect(system, contains('优先于视觉转写'));
              if (system.contains('独立核对这些题号对应的反应')) {
                stages.add('evidence');
                for (final field in [
                  'molecules',
                  'blank_inputs',
                  'source_start',
                  'source_target',
                ]) {
                  expect(
                    system,
                    isNot(contains(field)),
                    reason: '核对不应要求 $field',
                  );
                }
                expect(system, contains('"checks"'));
                expect(system, contains('blanks'));
                expect(system, contains('blank_checks'));
                expect(
                  system,
                  contains(
                    label == '15'
                        ? 'printed_product'
                        : 'blank_checks[0].reactants',
                  ),
                );
                expect(system, isNot(contains('reactant_rule')));
                return _reply(
                  jsonEncode({
                    'checks': [
                      {'question_id': '1', ...evidence},
                    ],
                  }),
                );
              }
              final retry = stages.last == 'answer';
              stages.add('answer');
              expect(system, contains('"answers"'));
              expect(system, contains('molecules'));
              expect(system, contains('blank_inputs'));
              expect(
                system,
                contains(label == '15' ? 'source_target' : 'source_start'),
              );
              for (final field in [
                '"checks"',
                'blanks',
                'blank_checks',
                'printed_product',
                'reactant_rule',
              ]) {
                expect(system, isNot(contains(field)), reason: '作答不应要求 $field');
              }
              if (retry) {
                expect(payload, isNot(contains('先完成每题的路线字段')));
                expect(payload, isNot(contains('补齐这些小题或其合成路线')));
                expect(payload, contains('只重答这道填空题'));
              } else if (invalidFirstAnswer) {
                return _reply('not JSON');
              }
              return _reply(
                jsonEncode({
                  'answers': [
                    {
                      'label': label,
                      'question_id': '1',
                      'kind': 'completion',
                      'markdown': '按空位顺序作答。',
                      ...answer,
                    },
                    {
                      'label': label == '15' ? '16' : '15',
                      'markdown': '误附其他小题。',
                    },
                  ],
                }),
              );
            }),
          ).answer(
            apiKey: 'fixture',
            messages: [
              ..._worksheet(),
              const ChatMessage(ChatRole.assistant, '部分填空待核对。'),
              if (label == '16') ...[
                ChatMessage(
                  ChatRole.user,
                  '另一份题图',
                  attachments: [
                    ChatAttachment(
                      name: '另一份.jpg',
                      fileId: 'file-api-other',
                      isImage: true,
                      expiresAt: DateTime.now().add(const Duration(days: 1)),
                    ),
                  ],
                ),
                const ChatMessage(ChatRole.assistant, '另一份题图的回答。'),
              ],
              ChatMessage(
                ChatRole.user,
                '请重算${label == '16' ? '原图「题图.jpg」' : ''}第$label题\n$confirmation',
              ),
            ],
          );
      expect(stages, [
        'inventory',
        'evidence',
        'answer',
        if (invalidFirstAnswer || reply.answers.single.blankNotes.isNotEmpty)
          'answer',
      ]);
      return reply;
    }

    for (final (description, wrongPair, changeConditions) in [
      ('accepts the correct reactant pair', false, false),
      ('holds a conflicting reactant pair', true, false),
      ('holds an answer outside the confirmed conditions', false, true),
    ]) {
      test(description, () async {
        final second = wrongPair ? 'CCOC(=O)CCC(=O)OCC' : ester;
        final conditions = changeConditions ? 'NaOH → H3O+' : 'NaOEt → H3O+';
        var checks = 0;
        final reply = await solve(
          label: '15',
          confirmation: '已确认印刷产物 SMILES：$printedProduct\n箭头条件：$conditions',
          evidence: {
            'blanks': [formate, second],
            'printed_product': 'O=CCc1ccccc1',
            'reactant_rule': changeConditions
                ? 'ethyl_formate_formylation'
                : null,
          },
          answer: {
            'source_target': printedProduct,
            'molecules': [
              {'name': '(a)', 'smiles': formate},
              {'name': '(b)', 'smiles': second},
            ],
          },
          check: (steps) async {
            checks++;
            expect(steps.single, (
              'blank_ethyl_formate_formylation',
              '$formate.$second',
              printedProduct,
            ));
            return [!wrongPair];
          },
        );
        final result = reply.answers.single;
        expect(result.label, '15');
        expect(checks, changeConditions ? 0 : greaterThan(0));
        if (changeConditions || wrongPair) {
          final message = changeConditions ? '箭头条件' : '反应物与已确认印刷产物';
          expect(result.molecules.map((m) => m.smiles), [formate, second]);
          expect(result.blankNotes, [contains(message), contains(message)]);
        } else {
          expect(result.molecules.map((item) => item.smiles), [formate, ester]);
          expect(result.blankNotes, isEmpty);
        }
      });
    }

    void testProductBlanks(
      String description, {
      bool wrongSecond = false,
      bool wrongSource = false,
      bool missingBlanks = false,
      bool invalidFirstAnswer = false,
      bool aliasFields = false,
    }) {
      test(description, () async {
        final reply = await solve(
          label: '16',
          invalidFirstAnswer: invalidFirstAnswer,
          confirmation:
              '已确认起始物 SMILES：$diester\n箭头条件：NaOEt → H3O+；OH-/H2O → H+、加热',
          evidence: {
            if (missingBlanks)
              'molecules': [
                {'name': '(a)', 'smiles': cyclicEster},
                {'name': '(b)', 'smiles': ketone},
              ]
            else
              'blanks': [cyclicEster, ketone],
            'blank_checks': [
              {
                'reactants': [diester],
              },
              {'reactants': []},
            ],
          },
          answer: {
            'source_start': wrongSource ? 'CCOC(=O)CCCCC(=O)OCC' : diester,
            'blank_inputs': [
              [],
              [diester],
              [],
            ],
            'molecules': [
              {'name': '庚二酸二乙酯', 'smiles': diester},
              {
                'name': '(a)',
                (aliasFields ? '异构 smiles' : 'smiles'): cyclicEster,
              },
              {
                'name': '(b)',
                (aliasFields ? 'isomeric_smiles' : 'smiles'): wrongSecond
                    ? 'O=C1CCCC1'
                    : ketone,
              },
            ],
          },
        );
        final result = reply.answers.single;
        expect(result.label, '16');
        if (missingBlanks) {
          expect(result.molecules.map((m) => m.smiles), [cyclicEster, ketone]);
          expect(result.blankNotes, [contains('独立读图'), contains('独立读图')]);
          return;
        }
        if (wrongSource) {
          expect(result.molecules.map((m) => m.smiles), [cyclicEster, ketone]);
          expect(result.blankNotes, everyElement(contains('未能核对已确认的起始物')));
          return;
        }
        expect(result.molecules.map((item) => item.smiles), [
          cyclicEster,
          wrongSecond ? 'O=C1CCCC1' : ketone,
        ]);
        expect(
          result.blankNotes,
          wrongSecond ? [null, contains('产物结构不同')] : isEmpty,
        );
      });
    }

    testProductBlanks('keeps the confirmed substrate out of both slots');
    testProductBlanks(
      'accepts both SMILES aliases without another model request',
      aliasFields: true,
    );
    testProductBlanks(
      'still checks an alias against the independent second product',
      aliasFields: true,
      wrongSecond: true,
    );
    testProductBlanks(
      'holds the disputed second slot and keeps the first slot',
      wrongSecond: true,
    );
    testProductBlanks(
      'holds both slots when a solver rewrites the confirmed substrate',
      wrongSource: true,
    );
    testProductBlanks(
      'does not use answer-shaped molecules as independent blanks',
      missingBlanks: true,
    );
    testProductBlanks(
      'keeps the completion format on an invalid reply retry',
      invalidFirstAnswer: true,
    );

    test(
      'does not send a confirmed filling request without an original image',
      () async {
        final client = DeepSeekClient(
          createClient: () {
            fail(
              'No HTTP client should be opened for an unbound confirmation.',
            );
          },
        );
        await expectLater(
          client.answer(
            apiKey: 'fixture',
            messages: const [
              ChatMessage(
                ChatRole.user,
                '请重算第15题\n已确认印刷产物 SMILES：$printedProduct\n箭头条件：NaOEt → H3O+',
              ),
            ],
          ),
          throwsA(
            isA<ChatFailure>().having(
              (error) => error.message,
              'message',
              contains('原题图'),
            ),
          ),
        );
      },
    );
  });

  test('Completion accepts locally checked products and preserves unresolved slots', () async {
    const lactone = 'O=C1OCCC1';
    const grignard = 'c1ccccc1[Mg]Br';
    const ester = 'CCOC(=O)C(Cc1ccccc1)C(C)=O';
    const ketone = 'CC(=O)CCc1ccccc1';
    const diol = 'OCCCC(O)(c1ccccc1)c2ccccc2';
    var checked = 0;
    final diagnostics = <String>[];
    final reply = await DeepSeekClient(
      onDiagnostic: diagnostics.add,
      identifyMolecules: (smiles) async => smiles,
      checkRouteStructures: (checks) async {
        checked++;
        final (rule, substrates, product) = checks.single;
        expect(
          (substrates, product),
          switch (rule) {
            'blank_lactone_phenylgrignard' => ('$lactone.$grignard', diol),
            'blank_acetoacetate_benzylation' => (
              'CCOC(=O)CC(C)=O.BrCc1ccccc1',
              ester,
            ),
            'blank_acetoacetate_hydrolysis' => (ester, ketone),
            _ => throw StateError('Unexpected rule'),
          },
        );
        return [true];
      },
      createClient: () => MockClient((request) async {
        final messages = jsonDecode(request.body)['messages'] as List;
        final system = messages.first['content'] as String;
        if (system.contains('本轮只记录原题题号')) {
          return _reply(
            jsonEncode({
              'questions': [
                {'label': '18', 'kind': 'completion', 'blanks': 1},
                {'label': '20', 'kind': 'completion', 'blanks': 3},
                {'label': '22', 'kind': 'completion', 'blanks': 2},
              ],
            }),
          );
        }
        if (system.contains('独立核对这些题号对应的反应')) {
          return _reply(
            jsonEncode({
              'checks': [
                {
                  'question_id': 1,
                  'blanks': [null],
                  'blank_checks': [
                    {
                      'reactants': [lactone, grignard],
                      'rule': 'lactone_phenylgrignard',
                    },
                  ],
                },
                {
                  'question_id': '2',
                  'blanks': ['C', 'CC', 'CCC'],
                },
                {
                  'question_id': '3',
                  'blanks': ['CC', 'C'],
                  'blank_checks': [
                    {
                      'reactants': ['CCOC(=O)CC(C)=O', 'BrCc1ccccc1'],
                      'rule': 'acetoacetate_benzylation',
                    },
                    {'reactants': [], 'rule': 'acetoacetate_hydrolysis'},
                  ],
                },
              ],
            }),
          );
        }
        return _reply(
          jsonEncode({
            'answers': [
              {
                'label': '18',
                'question_id': '1',
                'kind': 'completion',
                'markdown': '开环后加成。',
                'blank_inputs': [
                  [lactone, grignard],
                ],
                'molecules': [
                  {'name': '二醇', 'smiles': diol},
                ],
              },
              {
                'label': '20',
                'question_id': '2',
                'kind': 'completion',
                'markdown': '未经检查的解释。',
                'molecules': [
                  {'name': 'a', 'smiles': 'C'},
                  null,
                  {'name': 'c', 'smiles': 'CCC'},
                ],
              },
              {
                'label': '22',
                'question_id': '3',
                'kind': 'completion',
                'markdown': '先苄基化，再脱羧。',
                'blank_inputs': [
                  ['CCOC(=O)CC(C)=O', 'BrCc1ccccc1'],
                  [],
                ],
                'molecules': [
                  {'name': 'a', 'smiles': ester},
                  {'name': 'b', 'smiles': ketone},
                ],
              },
            ],
          }),
        );
      }),
    ).answer(apiKey: 'fixture', messages: _worksheet());
    expect(checked, greaterThanOrEqualTo(3));
    expect(
      diagnostics,
      contains(
        'reaction_evidence items=3 requested=3 invalid_ids=0 duplicates=0',
      ),
    );
    expect(diagnostics, contains('completion rule_match'));
    expect(diagnostics, contains('completion rule_slots_mismatch'));
    expect(diagnostics, contains('completion candidate_missing'));
    expect(reply.answers.map((answer) => answer.label), ['18', '20', '22']);
    expect(reply.answers.first.molecules.single.smiles, diol);
    expect(reply.answers.last.molecules.map((item) => item.smiles), [
      ester,
      ketone,
    ]);
    final partial = reply.answers[1];
    expect(partial.blankNotes, [null, contains('未给出完整结构'), null]);
    expect(partial.molecules.map((item) => item.smiles), ['C', 'CCC']);
    expect(partial.text, '未经检查的解释。');
    expect(
      QuestionAnswer.parse(partial.toJson())?.blankNotes,
      partial.blankNotes,
    );
  });

  test('Repair counts a named carbon donor with provenance even without substrates', () async {
    const start = 'C1=CCCCC1';
    const target = 'O=C1C=C2CCCC2CC1';
    const donor = 'O=C1C=CCC1';
    var calls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (values) async => values,
      inspectStructure: (value) async {
        expect(value, donor);
        return (
          aromaticRings: 0,
          bromine: 0,
          chlorine: 0,
          carbonCount: 5,
          ketoneBranchDistance: null,
          singleRingSize: 5,
          acyclicHydrocarbon: false,
          complexRings: false,
          stereoCenters: 0,
          stereo: <String>[],
        );
      },
      createClient: () => MockClient((request) async {
        if (++calls == 2) expect(request.body, contains('有 5 个碳'));
        final answer = _routeAnswer('六、3', start, target);
        final step = ((answer['route'] as Map)['steps'] as List).single;
        step['reagents'] = '环戊-2-烯-1-酮（由环戊二烯部分加氢制得）';
        step['conditions'] = '无水乙醚为溶剂';
        return _reply(
          jsonEncode({
            'answers': [answer],
          }),
        );
      }),
    );
    final reply = await client.repairWorksheet(
      apiKey: 'fixture',
      original: _worksheet().single,
      correction: const WorksheetCorrection(
        '六、3',
        start: start,
        target: target,
      ),
      sourceCandidates: const WorksheetCandidates(materialConstraint: '不超过四碳'),
    );
    expect(calls, 2);
    expect(reply.answers.single.hasDrawableRoute, isFalse);
    expect(reply.answers.single.routeNote, contains('环戊-2-烯-1-酮'));
  });

  test('Partial worksheet inventory does not silently discard independently recounted rows', () async {
    int scans = 0;
    final client = DeepSeekClient(
      createClient: () => MockClient((request) async {
        final messages = jsonDecode(request.body)['messages'] as List;
        final system = messages.first['content'] as String;
        if (system.contains('本轮只记录原题题号')) {
          scans++;
          return _reply(
            jsonEncode({
              'questions': [
                {'label': '15', 'kind': 'discussion'},
                if (scans > 1) {'label': '16', 'kind': 'discussion'},
              ],
            }),
          );
        }
        return _reply(
          jsonEncode({
            'question_count': 3,
            'answers': [
              {'label': '15', 'question_id': '1', 'markdown': '原题第一行。'},
              {'label': '16', 'question_id': '2', 'markdown': '原题第二行。'},
              {'label': '99', 'question_id': '3', 'markdown': '图外条目。'},
            ],
          }),
        );
      }),
    );
    final answer = await client.answer(
      apiKey: 'fixture',
      messages: _worksheet(),
    );
    expect(scans, 2);
    expect(answer.answers.map((item) => item.label), ['15', '16']);
  });

  test('Image task types keep blanks, mechanisms and discussion out of route recovery', () async {
    const reactants = [
      {'name': '苯甲酸', 'smiles': 'O=C(O)c1ccccc1'},
      {'name': '2-丁醇', 'smiles': 'CCC(C)O'},
    ];
    const ester = 'CCC(C)OC(=O)c1ccccc1';
    var answerCalls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((request) async {
        final messages = jsonDecode(request.body)['messages'] as List;
        final system = messages.first['content'] as String;
        if (system.contains('本轮只记录原题题号')) {
          return _reply(
            jsonEncode({
              'questions': [
                {
                  'label': '19',
                  'kind': 'completion',
                  'synthesis': true,
                  'blanks': 2,
                  'targets': [
                    {'smiles': null},
                  ],
                },
                {'label': '五、1', 'kind': 'mechanism'},
                {'label': '六、1', 'kind': 'discussion'},
                {'label': '六、2', 'kind': 'discussion'},
              ],
            }),
          );
        }
        if (system.contains('独立核对这些题号对应的反应')) {
          return _reply(
            jsonEncode({
              'checks': [
                {
                  'question_id': '1',
                  'blanks': ['O=C1Cc2ccccc2C1', 'O=C1CCc2ccccc21'],
                },
                {
                  'question_id': '2',
                  'reactants': ['O=C(O)c1ccccc1', 'CCC(C)O'],
                  'product': ester,
                },
              ],
            }),
          );
        }
        answerCalls++;
        final retry = answerCalls == 2;
        return _reply(
          jsonEncode({
            'question_count': retry ? 1 : 4,
            'answers': [
              {
                'label': '19',
                'question_id': '1',
                'synthesis': true,
                'markdown': '按空格依次填写。',
                'molecules': [
                  {
                    'name': 'a',
                    'smiles': retry ? 'O=C1Cc2ccccc2C1' : 'O=C1CCCC1',
                  },
                  {'name': 'b', 'smiles': 'O=C1CCc2ccccc21'},
                ],
              },
              if (!retry) ...[
                {
                  'label': '五、1',
                  'question_id': '2',
                  'markdown': '羰基活化后发生酰基取代。',
                  'source_starting_materials': reactants,
                  'source_target': ester,
                  'electron_arrows': [
                    {'from': '醇氧孤对电子', 'to': '质子化羰基的碳'},
                  ],
                },
                {
                  'label': '六、1',
                  'question_id': '3',
                  'synthesis': true,
                  'markdown': '第一问解释。',
                },
                {'label': '六、2', 'question_id': '4', 'markdown': '第二问解释。'},
              ],
            ],
          }),
        );
      }),
    );
    final reply = await client.answer(
      apiKey: 'fixture',
      messages: _worksheet(),
    );
    expect(answerCalls, 2);
    expect(reply.answers.map((answer) => answer.label), [
      '19',
      '五、1',
      '六、1',
      '六、2',
    ]);
    expect(
      reply.answers.every(
        (answer) => !answer.synthesis && answer.routeNote.isEmpty,
      ),
      isTrue,
    );
    expect(reply.answers.first.molecules.first.smiles, 'O=C1Cc2ccccc2C1');
    final mechanism = reply.answers[1];
    expect(
      QuestionAnswer.parse(mechanism.toJson())!.electronArrows,
      mechanism.electronArrows,
    );
  });

  test('Repair rejects an additional four-carbon feedstock under a three-carbon limit', () async {
    var calls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      inspectStructure: (_) async => (
        aromaticRings: 0,
        bromine: 1,
        chlorine: 0,
        carbonCount: 4,
        ketoneBranchDistance: null,
        singleRingSize: null,
        acyclicHydrocarbon: false,
        complexRings: false,
        stereoCenters: 0,
        stereo: <String>[],
      ),
      createClient: () => MockClient((request) async {
        calls++;
        final result = _routeAnswer(
          '六、2',
          'CCOC(=O)CC(=O)OCC',
          'O=C1CCC(=O)O1',
        );
        final steps = (result['route'] as Map)['steps'] as List;
        steps.single['reagents'] = 'NaOEt，溴乙酸乙酯';
        return _reply(
          jsonEncode({
            'question_count': 1,
            'answers': [result],
          }),
        );
      }),
    );
    final reply = await client.repairWorksheet(
      apiKey: 'fixture',
      original: _worksheet().single,
      correction: const WorksheetCorrection(
        '六、2',
        start: 'CCOC(=O)CC(=O)OCC',
        target: 'O=C1CCC(=O)O1',
      ),
      sourceCandidates: const WorksheetCandidates(
        materialConstraint: '不超过三碳的原料',
      ),
    );
    expect(calls, 2);
    expect(reply.answers.single.route, isNull);
    expect(reply.answers.single.routeNote, contains('溴乙酸乙酯有 4 个碳'));
  });

  const namedMaterials = [
    {'name': '乙酰乙酸乙酯', 'smiles': 'CC(=O)CC(=O)OCC'},
    {'name': '苯', 'smiles': 'c1ccccc1'},
  ];
  const namedTarget = 'CC(=O)C(CC)Cc1ccccc1';

  test('Recognizes explicit single-target worksheet retries', () {
    bool matches(String request, String label) =>
        WorksheetRetryRequest.parse(request)?.matches(label) ?? false;
    const label = '六、2（目标 2）';
    expect(matches('我确认的目标结构完全正确。请重算六、2（目标2）', label), isTrue);
    expect(matches('请重新计算第二题目标二。', label), isTrue);
    expect(matches('重算六、2（目标1）', label), isFalse);
    expect(matches('重算五、2（目标2）', label), isFalse);
    expect(matches('请重算本题。', label), isTrue);
    expect(WorksheetRetryRequest.parse('请重算收率'), isNull);
    expect(WorksheetRetryRequest.parse('不用重算第2题'), isNull);
  });

  test(
    'Thinking is opt-in and worksheets keep the non-thinking Flash path',
    () async {
      final payloads = <Map<String, dynamic>>[];
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (payloads.length == 4) {
            return _reply('{"questions":[{"label":"1","synthesis":false}]}');
          }
          if (payloads.length > 4) {
            return _reply('{"answers":[{"label":"1","markdown":"课堂讲解。"}]}');
          }
          return _reply('{"markdown":"课堂讲解。"}');
        }),
      );
      for (final mode in DeepSeekAnswerMode.values) {
        await client.answer(
          apiKey: 'fixture',
          mode: mode,
          messages: const [ChatMessage(ChatRole.user, '解释芳香性')],
        );
      }
      await client.answer(
        apiKey: 'fixture',
        mode: DeepSeekAnswerMode.proThinking,
        messages: _worksheet(),
      );
      expect(payloads.take(3).map((body) => body['model']), [
        'deepseek-flash',
        'deepseek-flash',
        'deepseek-v4-pro',
      ]);
      expect(payloads.take(3).map((body) => body['thinking']['type']), [
        'disabled',
        'enabled',
        'enabled',
      ]);
      expect(payloads.take(3).map((body) => body['reasoning_effort']), [
        null,
        'high',
        'high',
      ]);
      for (final body in payloads.skip(3)) {
        expect(body['model'], 'deepseek-flash');
        expect(body['thinking']['type'], 'disabled');
      }
      expect(payloads.length, greaterThan(3));
    },
  );

  test(
    'A visibly unclear target stays a candidate without asking for a route',
    () async {
      final image = _worksheet().single;
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((_) async {
          calls++;
          return _reply(
            '''{"questions":[{"label":"六、1","synthesis":true,
          "start_smiles":"C=C","targets":[{"smiles":"CCO","structure_unclear":true}]}]}''',
          );
        }),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: [
          ChatMessage(ChatRole.user, '只答第一题', attachments: image.attachments),
        ],
      );
      expect(calls, 1);
      expect(reply.answers.single.route, isNull);
      expect(reply.answers.single.routeNote, contains('关键结构细节看不清'));
      expect(reply.answers.single.reviewCandidates?.target?.smiles, 'CCO');
      expect(
        reply.toRequestJson(DateTime(2026))['content'],
        isNot(contains('CCO')),
      );
    },
  );

  test(
    'Route review uses structured reagents and persists pending status',
    () async {
      final client = DeepSeekClient(
        createClient: () => MockClient(
          (_) async => _reply(
            '''
        {"markdown":"课堂讲解。","route":{"start":{"name":"丙酮","smiles":"CC(=O)C"},
        "steps":[{"reaction":"还原","reagents":"NaBH₄ 或 LiAlH₄",
        "product":{"name":"异丙醇","smiles":"CC(O)C"}}]}}
      '''
                .trim(),
          ),
        ),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: const [ChatMessage(ChatRole.user, '绘制还原路线')],
      );
      expect(reply.route, isNull);
      expect(reply.routeReviewPending, isTrue);
      expect(reply.text, contains('分别核对'));
      expect(reply.text, isNot(contains('课堂讲解')));
      expect(reply.toJson()['content'], contains('route_review_pending'));
    },
  );

  test(
    'Structured reaction details survive route rewrites and history JSON',
    () {
      const product = MoleculeStructure('乙醇', 'CCO');
      const step = SynthesisStep(
        '水合',
        '酸催化',
        product,
        reagents: '水',
        workup: '分离产物',
        selectivity: '两端等价',
        byproducts: '无',
      );
      final route = SynthesisRoute(const MoleculeStructure('乙烯', 'C=C'), [
        step.copyWith(product: const MoleculeStructure('已确认产物', 'CCO')),
      ]);
      final reopened = SynthesisRoute.parse(
        jsonDecode(jsonEncode(route.toJson())),
      )!.steps.single;
      expect(reopened.product.name, '已确认产物');
      expect(
        reopened.displayConditions,
        '试剂 水\n酸催化\n后处理 分离产物\n选择性 两端等价\n副产物 无',
      );
    },
  );

  test(
    'Reads short scope commands, explicit exclusions and combined requests',
    () {
      const labels = ['六、1', '六、2', '六、3'];
      List<String>? select(String text, [List<String> questions = labels]) =>
          WorksheetScope.parse(text)?.select(questions, (value) => value);
      expect(select('只答第一题。'), ['六、1']);
      expect(select('第一题不用做，只做第二题。'), ['六、2']);
      expect(select('第一题不用做，只做第二题。', ['六、2']), ['六、2']);
      expect(select('只做第一题。第三题也做。'), ['六、1', '六、3']);
      expect(select('请完成原图的第一题。'), ['六、1']);
      expect(select('跳过第二题。'), ['六、1', '六、3']);
      expect(select('只答第六大题的第1到2小题。'), ['六、1', '六、2']);
    },
  );

  test(
    'Conflicting IDs do not move answers between unscoped worksheet questions',
    () async {
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((_) async {
          calls++;
          if (calls == 1) {
            return _reply('{"questions":[{"label":"六、1"},{"label":"六、2"}]}');
          }
          final answers = [
            {
              'label': '六、1',
              'question_id': calls == 2 ? '2' : '1',
              'markdown': calls == 2 ? '不应展示' : '一的正文',
            },
            {
              'label': '六、2',
              'question_id': calls == 2 ? '1' : '2',
              'markdown': calls == 2 ? '不应展示' : '二的正文',
            },
          ];
          return _reply(jsonEncode({'answers': answers}));
        }),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: _worksheet(),
      );
      expect(calls, 3);
      expect(reply.answers.map((answer) => (answer.label, answer.text)), [
        ('六、1', '一的正文'),
        ('六、2', '二的正文'),
      ]);
    },
  );

  test(
    'A worksheet follow-up retains its valid source beyond the recent window',
    () async {
      var calls = 0;
      final fixture = _worksheet().single;
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          expect(request.body, contains(fixture.attachments.single.fileId));
          calls++;
          return calls == 1
              ? _reply('{"questions":[{"label":"六、1"},{"label":"六、2"}]}')
              : _reply(
                  '{"answers":[{"label":"六、2","markdown":"越界"},{"label":"六、1","markdown":"作答"}]}',
                );
        }),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: [
          fixture,
          const ChatMessage(ChatRole.assistant, '初次解答'),
          for (var index = 0; index < 5; index++) ...[
            const ChatMessage(ChatRole.user, '解释术语。'),
            const ChatMessage(ChatRole.assistant, '术语解释。'),
          ],
          const ChatMessage(ChatRole.user, '请完成原图的第一题。'),
        ],
      );
      expect(calls, 2);
      expect(reply.answers.single.text, '作答');
    },
  );

  test(
    'Model-invented materials cannot replace the confirmed list during repair',
    () async {
      const label = '六、2';
      const start = 'CC(=O)OCC';
      const target = 'CCOC(=O)CC(=O)C';
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (inputs) async => inputs,
        createClient: () => MockClient((_) async {
          calls++;
          return _reply(
            jsonEncode({
              'answers': [
                {
                  ..._routeAnswer(label, start, target),
                  'material_clause': '乙酸乙酯与丙酮',
                  'source_starting_materials': [
                    {'name': '乙酸乙酯', 'smiles': start},
                    {'name': '丙酮', 'smiles': 'CC(C)=O'},
                  ],
                },
              ],
            }),
          );
        }),
      );
      const correction = WorksheetCorrection(
        label,
        start: start,
        target: target,
      );
      final result = await client.repairWorksheet(
        apiKey: 'fixture',
        original: _worksheet().single,
        correction: correction,
      );
      expect(calls, 1);
      expect(result.answers.single.route!.start.smiles, start);
      expect(result.answers.single.reviewCandidates, isNull);
      final incomplete = await client.repairWorksheet(
        apiKey: 'fixture',
        original: _worksheet().single,
        correction: correction,
        sourceCandidates: const WorksheetCandidates(
          materials: [
            MoleculeStructure('乙酸乙酯', start),
            MoleculeStructure('苯', 'c1ccccc1'),
          ],
        ),
      );
      expect(calls, 1);
      expect(incomplete.answers.single.routeNote, contains('原题记录'));
    },
  );

  for (final (product, expectedMatch) in [('CO', false), ('OCC', true)]) {
    test('Known route names use molecular identity ($product)', () async {
      final fixture = _routeAnswer('第1题', 'C=C', product);
      final route = fixture['route'] as Map;
      final steps = route['steps'] as List;
      (steps.single['product'] as Map)['name'] = '乙醇';
      final client = DeepSeekClient(
        checkRouteMolecules: (inputs) async => [for (final _ in inputs) null],
        identifyMolecules: (inputs) async => [
          for (final smiles in inputs) smiles == 'OCC' ? 'CCO' : smiles,
        ],
        createClient: () => MockClient(
          (_) async => _reply(
            jsonEncode({
              'answers': [fixture],
            }),
          ),
        ),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: const [ChatMessage(ChatRole.user, '给出制备乙醇的路线')],
      );
      final result = reply.answers.single;
      expect(result.hasDrawableRoute, expectedMatch);
      if (!expectedMatch) expect(result.routeNote, contains('名称与结构不一致'));
    });
  }

  for (final interrupted in [false, true]) {
    test(
      'Retains verified endpoints after optional visual review (TLS failure: $interrupted)',
      () async {
        const start = 'C1CCC2(CC1)OCCO2';
        const target = 'O=C1CCCCC1';
        var calls = 0;
        final diagnostics = <String>[];
        final client = DeepSeekClient(
          identifyMolecules: (smiles) async => smiles,
          inspectStructure: (smiles) async => (
            aromaticRings: 0,
            bromine: 0,
            chlorine: 0,
            carbonCount: smiles == start ? 8 : 6,
            ketoneBranchDistance: null,
            singleRingSize: smiles == start ? null : 6,
            acyclicHydrocarbon: false,
            complexRings: smiles == start,
            stereoCenters: 0,
            stereo: const <String>[],
          ),
          onDiagnostic: diagnostics.add,
          createClient: () => MockClient((_) async {
            return switch (++calls) {
              1 => _reply(
                jsonEncode({
                  'questions': [
                    _question('4', start, [target]),
                    _question('5', 'CCO', ['CC=O']),
                  ],
                }),
              ),
              2 => _reply(
                jsonEncode({
                  'answers': [
                    _routeAnswer('4', start, target, id: '1'),
                    {
                      'question_id': '2',
                      'label': '5',
                      'synthesis': true,
                      'route_note': '目标产物仍待核对。',
                    },
                  ],
                }),
              ),
              3 when interrupted => throw const HandshakeException(
                'private diagnostic detail',
              ),
              3 => _reply(
                jsonEncode({
                  'checks': [
                    {
                      'question_id': '1',
                      'start': {'total_carbons': 9},
                    },
                  ],
                }),
              ),
              _ => throw StateError('Unexpected additional request'),
            };
          }),
        );
        final reply = await client.answer(
          apiKey: 'fixture',
          messages: _worksheet(),
        );
        expect(calls, 3);
        expect(reply.answers, hasLength(2));
        expect(reply.answers.first.hasDrawableRoute, isTrue);
        expect(reply.answers.first.route?.start.smiles, start);
        expect(reply.answers.last.needsRouteReview, isTrue);
        expect(reply.answers.last.hasDrawableRoute, isFalse);
        if (interrupted) {
          expect(
            diagnostics,
            contains('endpoint_evidence transport=tls_handshake'),
          );
          expect(
            diagnostics.join(),
            isNot(contains('private diagnostic detail')),
          );
        }
      },
    );
  }

  test(
    'Retries the first worksheet answer once after a transport failure',
    () async {
      var calls = 0;
      final diagnostics = <String>[];
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        onDiagnostic: diagnostics.add,
        createClient: () => MockClient((_) async {
          return switch (++calls) {
            1 => _reply(
              jsonEncode({
                'questions': [
                  _question('4', 'CCO', ['CC=O']),
                ],
              }),
            ),
            2 => throw const HandshakeException('private TLS detail'),
            3 => _reply(
              jsonEncode({
                'answers': [_routeAnswer('4', 'CCO', 'CC=O', id: '1')],
              }),
            ),
            _ => throw StateError('Unexpected additional request'),
          };
        }),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: _worksheet(),
      );
      expect(calls, 3);
      expect(reply.answers.single.label, '4');
      expect(reply.answers.single.route?.steps.single.product.smiles, 'CC=O');
      expect(
        diagnostics,
        containsAll([
          'answer transport=tls_handshake',
          'answer_retry http=200',
        ]),
      );
      expect(diagnostics.join(), isNot(contains('private TLS detail')));
    },
  );

  test(
    'Reports DNS separately from the request error without logging its message',
    () async {
      final diagnostics = <String>[];
      final client = DeepSeekClient(
        createClient: () => MockClient(
          (_) async => throw const SocketException(
            'Failed host lookup: private diagnostic detail',
          ),
        ),
        onDiagnostic: diagnostics.add,
      );
      await expectLater(
        client.answer(
          apiKey: 'fixture',
          messages: const [ChatMessage(ChatRole.user, '解释水解')],
        ),
        throwsA(isA<ChatFailure>()),
      );
      expect(diagnostics, contains('answer transport=dns'));
      expect(diagnostics.join(), isNot(contains('private diagnostic detail')));
    },
  );

  for (final (kind, start, target, reaction, conditions, explanation, expected)
      in [
        (
          'spiro_ketal_hydrolysis',
          'C1CCC2(CC1)OCCO2',
          'O=C1CCCCC1',
          '缩酮酸水解',
          '稀盐酸（约 5%），加热回流。冷却后用碳酸氢钠溶液中和并饱和食盐水洗涤，干燥浓缩',
          '两个环为并环。',
          '形成半缩酮',
        ),
        (
          'diethyl_ester_hydrolysis',
          'CCOC(=O)[C@H](O)[C@@H](O)C(=O)OCC',
          'O=C(O)[C@H](O)[C@@H](O)C(=O)O',
          '酯的碱性水解',
          'NaOH 水溶液，随后稀盐酸酸化',
          '保留 R/R 构型。',
          '共生成 2 摩尔乙醇',
        ),
      ]) {
    test('Grounds the $kind explanation without another model call', () async {
      final answer = _routeAnswer('4', start, target);
      answer['markdown'] = explanation;
      final route = answer['route'] as Map;
      final step = (route['steps'] as List).single as Map;
      step['reaction'] = reaction;
      step['conditions'] = conditions;
      var calls = 0;
      final verified = <(String, String, String)>[];
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        checkRouteStructures: (checks) async {
          verified.addAll(checks);
          return List.filled(checks.length, true);
        },
        createClient: () => MockClient((_) async {
          calls++;
          return _reply(
            jsonEncode({
              'answers': [answer],
            }),
          );
        }),
      );
      final result = await client.repairWorksheet(
        apiKey: 'fixture',
        original: _worksheet().single,
        correction: WorksheetCorrection('4', start: start, target: target),
      );
      expect(calls, 1);
      expect(verified.first, (kind, start, target));
      final text = result.answers.single.text;
      expect(text, contains(expected));
      if (kind == 'spiro_ketal_hydrolysis') {
        expect(text, contains('螺环'));
        expect(text, isNot(contains('并环')));
        expect(
          result.answers.single.route?.steps.single.conditions,
          contains('中和，用有机溶剂萃取，再用饱和食盐水洗涤有机相，干燥浓缩'),
        );
      } else {
        expect(text, contains(explanation));
        expect(
          result.answers.single.route?.steps.single.conditions,
          conditions,
        );
      }
    });
  }

  test('Printed reagent names recover missing or mis-transcribed starting structures', () {
    final ester = WorksheetCandidates.readSpecifiedMaterials([
      {'name': '乙酸乙酯', 'smiles': 'CCOC(=O)CC(=O)OCC'},
    ], clause: '请以乙酸乙酯与不超过四碳的原料合成乙酰乙酸乙酯').single;
    expect((ester.name, ester.smiles), ('乙酸乙酯', 'CC(=O)OCC'));
    final alkene = WorksheetCandidates.readSpecifiedMaterials(
      null,
      clause: '环己烯及不超过四碳的羰基化合物',
    ).single;
    expect((alkene.name, alkene.smiles), ('环己烯', 'C1=CCCCC1'));
    final pair = WorksheetCandidates.readSpecifiedMaterials(
      null,
      clause: '乙酰乙酸乙酯、苯及不超过三碳的原料',
    );
    expect(pair.map((item) => item.name), ['乙酰乙酸乙酯', '苯']);
    expect(
      WorksheetCandidates.readSpecifiedMaterials(null, clause: '丙醇和不超过四碳的原料'),
      isEmpty,
    );
  });

  test('Repair rejects an internal loss of carbonyl when the endpoints still match', () async {
    const substrate = 'BrCC(=O)c1ccccc1';
    const missingCarbonyl = 'CCOC(=O)C(Cc1ccccc1)C(=O)C';
    var calls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (values) async => values,
      checkRouteStructures: (pairs) async {
        expect(pairs, [('alkylation', substrate, missingCarbonyl)]);
        return [false];
      },
      createClient: () => MockClient((request) async {
        calls++;
        if (calls == 2) expect(request.body, contains('产物未保留前一步的反应骨架'));
        return _reply(
          jsonEncode({
            'answers': [
              {
                'label': '七、3',
                'synthesis': true,
                'route': {
                  'start': {'name': '题设原料', 'components': namedMaterials},
                  'steps': [
                    {
                      'reaction': '制备起始试剂',
                      'product': {'name': '图示试剂', 'smiles': substrate},
                    },
                    {
                      'reaction': '烷基化',
                      'product': {'name': '中间体', 'smiles': missingCarbonyl},
                    },
                    {
                      'reaction': '后续转化',
                      'product': {'name': '最终产物', 'smiles': namedTarget},
                    },
                  ],
                },
              },
            ],
          }),
        );
      }),
    );
    final reply = await client.repairWorksheet(
      apiKey: 'fixture',
      original: _worksheet().single,
      correction: WorksheetCorrection(
        '七、3',
        target: namedTarget,
        materials: [
          for (final item in namedMaterials)
            (smiles: item['smiles'], description: item['name']),
        ],
      ),
    );
    expect(calls, 2);
    expect(reply.answers.single.route, isNull);
    expect(reply.answers.single.routeNote, contains('第 2 步'));
  });

  test(
    'An independently counted target carbon total also flags a held drawing',
    () async {
      const extraCarbon = 'CCC(CC(=O)C)Cc1ccccc1';
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (values) async => values,
        inspectStructure: (_) async => (
          aromaticRings: 1,
          bromine: 0,
          chlorine: 0,
          carbonCount: 13,
          ketoneBranchDistance: null,
          singleRingSize: 6,
          acyclicHydrocarbon: false,
          complexRings: false,
          stereoCenters: 0,
          stereo: const <String>[],
        ),
        createClient: () => MockClient((_) async {
          calls++;
          return _reply(
            jsonEncode(switch (calls) {
              1 => {
                'questions': [
                  {
                    'label': '七、3',
                    'synthesis': true,
                    'start_smiles': 'CC(=O)CC(=O)OCC',
                    'targets': [
                      {'smiles': extraCarbon},
                    ],
                  },
                ],
              },
              2 => {
                'answers': [
                  {
                    'question_id': '1',
                    'label': '七、3',
                    'synthesis': true,
                    'route_note': '侧链有疑问。',
                    'material_constraint': '不超过三碳的原料',
                    'source_target': extraCarbon,
                  },
                ],
              },
              _ => {
                'checks': [
                  {
                    'question_id': '1',
                    'material_clause': '乙酰乙酸乙酯、苯及不超过三碳的原料',
                    'target': {'total_carbons': 12},
                  },
                ],
              },
            }),
          );
        }),
      );
      final reply = await client.answer(
        apiKey: 'fixture',
        messages: _worksheet(),
      );
      expect(calls, 3);
      expect(reply.answers.single.routeNote, contains('当前转写有 13 个碳'));
      expect(
        reply.answers.single.reviewCandidates?.materials.map(
          (item) => item.name,
        ),
        ['乙酰乙酸乙酯', '苯'],
      );
      expect(
        reply.answers.single.reviewCandidates?.target?.smiles,
        extraCarbon,
      );
    },
  );

  test(
    'Carbon-limited choices cannot become required worksheet structures',
    () async {
      const examples = [
        (
          label: '六、2',
          name: '乙酸乙酯',
          start: 'CCOC(C)=O',
          target: 'CCC(C)C(C)O',
          constraint: '不超过四碳的原料',
          choice: '1-溴丙烷',
        ),
        (
          label: '六、3',
          name: '环己烯',
          start: 'C1=CCCCC1',
          target: 'CC(=O)CCC1CCCC1=O',
          constraint: '不超过四碳的羰基化合物',
          choice: '3-丁烯-2-酮',
        ),
      ];
      final items = [
        for (final item in examples)
          [
            {'name': item.name, 'smiles': item.start},
            {'name': item.choice, 'smiles': 'CC=O'},
            {'name': '乙醛', 'smiles': 'CC=O'},
          ],
      ];
      var requests = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => [
          for (final value in smiles)
            if (value == 'CC(=O)OCC') 'CCOC(C)=O' else value,
        ],
        inspectStructure: (_) async => (
          aromaticRings: 0,
          bromine: 0,
          chlorine: 0,
          carbonCount: 6,
          ketoneBranchDistance: null,
          singleRingSize: null,
          acyclicHydrocarbon: false,
          complexRings: false,
          stereoCenters: 0,
          stereo: const <String>[],
        ),
        createClient: () => MockClient((request) async {
          final data = jsonDecode(request.body) as Map;
          requests++;
          if (requests == 1) {
            return _reply(
              jsonEncode({
                'questions': [
                  for (final (index, item) in examples.indexed)
                    {
                      'label': item.label,
                      'synthesis': true,
                      'material_clause': '${item.name}与${item.constraint}',
                      'material_constraint': item.constraint,
                      'starting_materials': items[index],
                      'targets': [
                        {'smiles': item.target},
                      ],
                    },
                ],
              }),
            );
          }
          if (requests == 2) {
            expect(
              jsonEncode(data['messages']),
              contains('material_constraint'),
            );
            return _reply(
              jsonEncode({
                'answers': [
                  for (final (index, item) in examples.indexed)
                    {
                      ..._routeAnswer(
                        item.label,
                        item.start,
                        item.target,
                        id: '${index + 1}',
                      ),
                      'source_starting_materials': items[index],
                    },
                ],
              }),
            );
          }
          return _reply(
            jsonEncode({
              'checks': [
                {'question_id': '1', 'starting_material_count': 3},
                {'question_id': '2', 'starting_material_count': 2},
              ],
            }),
          );
        }),
      );
      final result = await client.answer(
        apiKey: 'fixture',
        messages: _worksheet(),
      );
      expect(requests, 3);
      for (final (index, item) in examples.indexed) {
        final answer = result.answers[index];
        expect(answer.hasDrawableRoute, isTrue);
        expect(
          answer.reviewCandidates!.materials.map((molecule) => molecule.name),
          [item.name],
        );
        expect(answer.reviewCandidates!.materialConstraint, item.constraint);
      }
    },
  );

  test('An excluded old candidate does not block reading the real starting material again', () async {
    const start = 'C1=CCCCC1';
    const extra = MoleculeStructure('3-丁烯-2-酮', 'CC(=O)C=C');
    const target = 'CC(=O)CCC1CCCC1=O';
    final materials = [
      const MoleculeStructure('环己烯', start).toJson(),
      extra.toJson(),
    ];
    var calls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      inspectStructure: (_) async => (
        aromaticRings: 0,
        bromine: 0,
        chlorine: 0,
        carbonCount: 6,
        ketoneBranchDistance: null,
        singleRingSize: null,
        acyclicHydrocarbon: false,
        complexRings: false,
        stereoCenters: 0,
        stereo: const <String>[],
      ),
      createClient: () => MockClient((_) async {
        if (++calls == 1) {
          return _reply(
            jsonEncode({'label': '六、3', 'starting_materials': materials}),
          );
        }
        return _reply(
          jsonEncode({
            'answers': [
              {
                ..._routeAnswer('六、3', start, target),
                'source_starting_materials': materials,
              },
            ],
          }),
        );
      }),
    );
    final correction = WorksheetCorrection(
      '六、3',
      target: target,
      excludedMaterialCandidates: [WorksheetCandidates.materialKey(extra)],
    );
    final result = await client.repairWorksheet(
      apiKey: 'fixture',
      original: _worksheet().single,
      correction: correction,
    );
    expect(calls, 2);
    expect(result.answers.single.route?.start.smiles, start);
  });

  for (final (dropsMaterial, addedLater) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    test(
      'Worksheet route checks every named material (omitted: $dropsMaterial, added later: $addedLater)',
      () async {
        var calls = 0;
        final client = DeepSeekClient(
          identifyMolecules: (smiles) async => [
            for (final value in smiles)
              value == 'C1=CC=CC=C1' ? 'c1ccccc1' : value,
          ],
          createClient: () => MockClient((request) async {
            calls++;
            if (calls == 1) {
              return _reply(
                jsonEncode({
                  'questions': [
                    {
                      'label': '七、3',
                      'synthesis': true,
                      'starting_materials': namedMaterials,
                      'targets': [
                        {'name': '目标酮', 'smiles': namedTarget},
                      ],
                    },
                  ],
                }),
              );
            }
            final result = _routeAnswer(
              '七、3',
              namedMaterials.first['smiles']!,
              namedTarget,
              id: '1',
            );
            result['source_starting_materials'] = namedMaterials;
            if (addedLater) {
              final steps = (result['route'] as Map)['steps'] as List;
              steps.single['substrates'] = [
                {'name': '苯', 'smiles': 'C1=CC=CC=C1'},
              ];
            } else if (!dropsMaterial) {
              (result['route'] as Map)['start'] = {
                'name': '题设原料',
                'components': [
                  {'name': '苯', 'smiles': 'C1=CC=CC=C1'},
                  namedMaterials.first,
                ],
              };
            }
            return _reply(
              jsonEncode({
                'question_count': 1,
                'answers': [result],
              }),
            );
          }),
        );
        final reply = await client.answer(
          apiKey: 'fixture',
          messages: [
            ChatMessage(
              ChatRole.user,
              '完成第三题。',
              attachments: _worksheet().single.attachments,
            ),
          ],
        );
        final answer = reply.answers.single;
        expect(answer.hasDrawableRoute, !dropsMaterial);
        if (dropsMaterial) expect(answer.routeNote, contains('题设原料'));
        final restored = QuestionAnswer.parse(answer.toJson())!;
        expect(restored.reviewCandidates!.materials.map((item) => item.name), [
          '乙酰乙酸乙酯',
          '苯',
        ]);
        expect(restored.reviewCandidates!.target?.smiles, namedTarget);
        expect(
          reply.toRequestJson(DateTime.now())['content'],
          isNot(contains('review_candidates')),
        );
        if (dropsMaterial) {
          expect(
            reply.toRequestJson(DateTime.now())['content'],
            isNot(contains(namedTarget)),
          );
        }
      },
    );
  }

  test('Recalculation sends each confirmed material and withholds an incomplete route', () async {
    final correction = WorksheetCorrection.parse({
      'label': '七、3',
      'starting_materials': [
        for (final item in namedMaterials)
          {'description': item['name'], 'smiles': item['smiles']},
      ],
      'target_smiles': namedTarget,
    })!;
    expect(
      WorksheetCorrection.parse(correction.toJson())?.startingMaterials,
      correction.startingMaterials,
    );
    var calls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((request) async {
        calls++;
        final prompt =
            jsonDecode(request.body)['messages'].last['content'] as String;
        expect(prompt, contains('已确认原料 1 SMILES：'));
        expect(prompt, contains('已确认原料 2 SMILES：c1ccccc1'));
        final result = _routeAnswer(
          '七、3',
          namedMaterials.first['smiles']!,
          namedTarget,
        );
        if (calls > 2) {
          (result['route'] as Map)['start'] = {
            'name': '题设原料',
            'components': namedMaterials.reversed.toList(),
          };
        }
        return _reply(
          jsonEncode({
            'question_count': 1,
            'answers': [result],
          }),
        );
      }),
    );
    final blocked = await client.repairWorksheet(
      apiKey: 'fixture',
      original: _worksheet().single,
      correction: correction,
    );
    expect(blocked.answers.single.route, isNull);
    expect(blocked.answers.single.routeNote, contains('原料清单'));
    expect(calls, 2);
    final reply = await client.repairWorksheet(
      apiKey: 'fixture',
      original: _worksheet().single,
      correction: correction,
    );
    expect(calls, 3);
    expect(reply.answers.single.route?.start.species.map((item) => item.name), [
      '乙酰乙酸乙酯',
      '苯',
    ]);
  });

  group('五、2 多原料重算', () {
    const malonate = 'CCOC(=O)CC(=O)OCC';
    const acetoacetate = 'CC(=O)CC(=O)OCC';
    const reorderedAcetoacetate = 'CCOC(=O)CC(=O)C';
    const target = 'C(CC1(C)CCCC(=O)C1)(=O)O';
    const first = {'name': '丙二酸二乙酯', 'smiles': malonate};
    const second = {'name': '乙酰乙酸乙酯', 'smiles': acetoacetate};
    final correction = WorksheetCorrection.parse({
      'label': '五、2',
      'starting_materials': [
        {'description': first['name'], 'smiles': malonate},
        {'description': second['name'], 'smiles': acetoacetate},
      ],
      'target_smiles': target,
    })!;

    Future<ChatMessage> recalculate({
      Object start = first,
      Map<String, Object> stepDetail = const {},
      String product = target,
      int requests = 1,
      bool rejectsStep = false,
    }) async {
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => [
          for (final entry in smiles)
            entry == reorderedAcetoacetate ? acetoacetate : entry,
        ],
        checkRouteStructures: rejectsStep
            ? (pairs) async => [
                for (final (kind, from, _) in pairs)
                  if (kind == 'alkylation') from != malonate else null,
              ]
            : null,
        createClient: () => MockClient((request) async {
          calls++;
          final messages = (jsonDecode(request.body)['messages'] as List);
          final prompt = messages.first['content'] as String;
          expect(prompt, contains('本题已确认 2 种题设原料'));
          expect(prompt, contains('包括后续步骤才加入的原料'));
          expect(
            prompt,
            contains(
              '"components":[${jsonEncode(first)},${jsonEncode(second)}]',
            ),
          );
          final result = _routeAnswer('五、2', malonate, product);
          final route = result['route'] as Map;
          route['start'] = start;
          (route['steps'] as List).single.addAll(stepDetail);
          return _reply(
            jsonEncode({
              'question_count': 1,
              'answers': [
                {
                  ...result,
                  'source_starting_materials': [first, second],
                },
              ],
            }),
          );
        }),
      );
      final reply = await client.repairWorksheet(
        apiKey: 'fixture',
        original: _worksheet().single,
        correction: correction,
      );
      expect(calls, requests);
      final route = reply.answers.single.route;
      if (route != null) {
        expect(route.start.species.map((item) => item.smiles), [
          malonate,
          acetoacetate,
        ]);
      }
      return reply;
    }

    test('Recovers two verified structures in a dotted start', () async {
      final reply = await recalculate(
        start: {'name': '题设原料', 'smiles': '$malonate.$reorderedAcetoacetate'},
      );
      expect(reply.answers.single.route, isNotNull);
    });

    test('Retains structural entries missing display names', () async {
      final reply = await recalculate(
        start: {
          'components': [
            first,
            {'smiles': reorderedAcetoacetate},
          ],
        },
      );
      expect(reply.answers.single.route, isNotNull);
    });

    test('Recovers and keeps a separately listed step substrate', () async {
      final reply = await recalculate(
        stepDetail: {
          'substrates': [
            {'name': second['name']!, 'smiles': reorderedAcetoacetate},
          ],
        },
      );
      final step = reply.answers.single.route!.steps.single;
      expect(step.substrates.single.smiles, reorderedAcetoacetate);
      expect(step.displayConditions, contains('加入 乙酰乙酸乙酯'));
      final reopened = SynthesisRoute.parse(
        reply.answers.single.route!.toJson(),
      );
      expect(reopened!.steps.single.substrates.single.name, second['name']);
    });

    test('Recovers exact named additions in legacy step text', () async {
      final reagent = await recalculate(stepDetail: {'reagents': '乙酰乙酸乙酯、乙醇'});
      expect(reagent.answers.single.route, isNotNull);
      final condition = await recalculate(
        stepDetail: {'conditions': '随后滴加乙酰乙酸乙酯，搅拌'},
      );
      expect(condition.answers.single.route, isNotNull);
    });

    test(
      'Does not use source transcription or similar names as step evidence',
      () async {
        final absent = await recalculate(requests: 2);
        expect(absent.answers.single.routeNote, contains('原料清单缺少'));
        final other = await recalculate(
          stepDetail: {'reagents': '乙酸乙酯或乙酰乙酸乙酯'},
          requests: 2,
        );
        expect(other.answers.single.route, isNull);
        final optional = await recalculate(
          stepDetail: {'conditions': '加入乙酰乙酸乙酯，或加入乙酸乙酯'},
          requests: 2,
        );
        expect(optional.answers.single.route, isNull);
      },
    );

    test(
      'Does not conceal a wrong starting material or a wrong endpoint',
      () async {
        final wrongStart = await recalculate(
          start: {'name': '苯', 'smiles': 'c1ccccc1'},
          stepDetail: {
            'substrates': [first, second],
          },
          requests: 2,
        );
        expect(wrongStart.answers.single.route, isNull);
        final wrongEnd = await recalculate(
          stepDetail: {'reagents': '乙酰乙酸乙酯'},
          product: 'CCO',
          requests: 2,
        );
        expect(wrongEnd.answers.single.route, isNull);
        expect(wrongEnd.answers.single.routeNote, contains('最后一步产物'));
      },
    );

    test(
      'Still checks the first reaction against its actual initial substrate',
      () async {
        final reply = await recalculate(
          stepDetail: {'reaction': '烷基化', 'reagents': '乙酰乙酸乙酯'},
          rejectsStep: true,
          requests: 2,
        );
        expect(reply.answers.single.route, isNull);
        expect(reply.answers.single.routeNote, contains('第 1 步标为烷基化'));
      },
    );
  });

  test(
    'Only answers the requested printed question and rejects mismatched ids',
    () async {
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          calls++;
          final tail =
              (jsonDecode(request.body)['messages'] as List).last['content'];
          if (calls == 1) {
            expect(jsonEncode(tail), contains('只处理用户指定的小题 1'));
            return _reply(
              jsonEncode({
                'questions': [
                  {'label': '六、1'},
                  {'label': '六、2'},
                  {'label': '六、3'},
                ],
              }),
            );
          }
          expect(tail, contains('六、1'));
          expect(tail, isNot(contains('六、2')));
          expect(tail, isNot(contains('六、3')));
          return _reply(
            jsonEncode({
              'markdown': '越界摘要',
              'question_count': 3,
              'answers': [
                {'label': '六、2', 'question_id': '1', 'markdown': '错误题号复用 ID'},
                {'label': '六、1', 'question_id': '1', 'markdown': '指定题的答案'},
                {'label': '六、3', 'markdown': '越界答案'},
              ],
            }),
          );
        }),
      );
      final result = await client.answer(
        apiKey: 'test-key',
        messages: [
          ChatMessage(
            ChatRole.user,
            '完成第一个问题。',
            attachments: _worksheet().single.attachments,
          ),
        ],
      );
      expect(calls, 2);
      expect(result.text, isEmpty);
      expect(result.answers.single.label, '六、1');
      expect(result.answers.single.text, '指定题的答案');
    },
  );

  for (final entryPoint in ['text', 'worksheet', 'recalculation']) {
    test(
      'Identifies an invalid intermediate component in $entryPoint',
      () async {
        const invalid = 'C1CCC2=C(C1)N3CCCC3';
        const start = 'O=C1CCCC1';
        const target = 'O=C1C(CCC(C)=O)CCC1';
        const label = '六、3';
        final item = _routeAnswer(label, start, target);
        final responseRoute = item['route'] as Map;
        responseRoute['steps'] = [
          {
            'reaction': '示意加成',
            'product': {
              'name': '粗产物',
              'components': [
                {'name': '组分 A', 'smiles': 'CCO'},
                {'name': '组分 B', 'smiles': invalid},
              ],
            },
          },
          ...(responseRoute['steps'] as List),
        ];
        var calls = 0;
        var validations = 0;
        final client = DeepSeekClient(
          identifyMolecules: (inputs) async => inputs,
          checkRouteMolecules: (inputs) async {
            validations++;
            expect(inputs, [start, 'CCO', invalid, target]);
            return [null, null, RouteMoleculeIssue.syntax, null];
          },
          createClient: () => MockClient((_) async {
            calls++;
            return entryPoint == 'worksheet' && calls == 1
                ? _reply(
                    jsonEncode({
                      'questions': [
                        _question(label, start, [target]),
                      ],
                    }),
                  )
                : _reply(
                    jsonEncode({
                      'answers': [item],
                    }),
                  );
          }),
        );
        final reply = entryPoint == 'recalculation'
            ? await client.repairWorksheet(
                apiKey: 'fixture',
                original: _worksheet().single,
                correction: const WorksheetCorrection(
                  label,
                  start: start,
                  target: target,
                ),
              )
            : await client.answer(
                apiKey: 'fixture',
                messages: entryPoint == 'text'
                    ? const [ChatMessage(ChatRole.user, '请写合成路线。')]
                    : _worksheet(),
              );
        expect(validations, entryPoint == 'text' ? 1 : 2);
        expect(reply.answers.single.route, isNull);
        expect(reply.answers.single.routeNote, contains('第 1 步产物的第 2 个组分'));
        expect(reply.answers.single.routeNote, contains('SMILES 格式有误'));
      },
    );
  }

  test('Restores the named enamine only with matching route evidence', () {
    const reported = 'C1CCC2=C(C1)N3CCCC3';
    SynthesisRoute route(String source) => SynthesisRoute.parse({
      'start': {'name': '环戊酮', 'smiles': source},
      'steps': [
        {
          'reaction': '成烯胺（活化环戊酮 α 位）',
          'conditions': '吡咯烷，TsOH',
          'product': {'name': '1-吡咯烷基环戊烯', 'smiles': reported},
        },
        {
          'reaction': '加成并水解',
          'product': {'name': '目标产物', 'smiles': 'O=C1C(CCC(C)=O)CCC1'},
        },
      ],
    })!;
    final restored = route('O=C1CCCC1');
    expect(restored.steps.first.product.smiles, 'C1CCC=C1N2CCCC2');
    expect(
      SynthesisRoute.parse(restored.toJson())!.steps.first.product.smiles,
      restored.steps.first.product.smiles,
    );
    expect(route('O=C1CCCCC1').steps.first.product.smiles, reported);
  });

  test(
    'Ambiguous subquestion numbering cannot fall back to answering the page',
    () async {
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((_) async {
          calls++;
          return _reply('{"questions":[{"label":"五、1"},{"label":"六、1"}]}');
        }),
      );
      final result = await client.answer(
        apiKey: 'test-key',
        messages: [
          ChatMessage(
            ChatRole.user,
            '只做第１小题。',
            attachments: _worksheet().single.attachments,
          ),
        ],
      );
      expect(calls, 2);
      expect(result.answers, isEmpty);
      expect(result.text, contains('大题编号'));
    },
  );

  test(
    'A plausible but mistaken dispiro target must be confirmed before solving',
    () async {
      const mistaken = 'O=C1OC2(CCCCC2)OC(=O)C3(CCCCC3)1';
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        inspectStructure: (smiles) async => (
          aromaticRings: 0,
          bromine: 0,
          chlorine: 0,
          carbonCount: 14,
          ketoneBranchDistance: null,
          singleRingSize: null as int?,
          acyclicHydrocarbon: false,
          complexRings: smiles == mistaken,
          stereoCenters: 0,
          stereo: <String>[],
        ),
        createClient: () => MockClient((request) async {
          calls++;
          if (calls == 1) {
            return _reply(
              jsonEncode({
                'questions': [
                  _question('六、1', 'OC1CCCCC1', [mistaken]),
                ],
              }),
            );
          }
          return _reply(
            jsonEncode({
              'label': '六、1',
              'smiles': mistaken,
              'stereo_labels': [],
              'stereo_unclear': false,
            }),
          );
        }),
      );
      final result = await client.answer(
        apiKey: 'test-key',
        messages: [
          ChatMessage(
            ChatRole.user,
            '完成第一题。',
            attachments: _worksheet().single.attachments,
          ),
        ],
      );
      expect(calls, 1);
      expect(result.answers.single.hasDrawableRoute, isFalse);
      expect(result.answers.single.routeNote, contains('螺环'));

      final repair = await client.repairWorksheet(
        apiKey: 'test-key',
        original: _worksheet().single,
        correction: const WorksheetCorrection('六、1', start: 'OC1CCCCC1'),
      );
      expect(calls, 2);
      expect(repair.answers.single.hasDrawableRoute, isFalse);
      expect(repair.answers.single.routeNote, contains('螺环'));
    },
  );

  testWidgets(
    'A stalled repair times out once and never starts a second network request',
    (tester) async {
      final stalled = Completer<http.Response>();
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((_) {
          calls++;
          return stalled.future;
        }),
        identifyMolecules: (smiles) async => smiles,
      );
      final result = client.repairWorksheet(
        apiKey: 'test-key',
        original: _worksheet().single,
        correction: const WorksheetCorrection('1', start: 'C=C', target: 'CCO'),
      );
      final checked = expectLater(
        result,
        throwsA(
          isA<ChatFailure>().having(
            (failure) => failure.message,
            'message',
            contains('重算本题超时'),
          ),
        ),
      );
      await tester.pump();
      expect(calls, 1);
      await tester.pump(const Duration(seconds: 56));
      await checked;
      expect(calls, 1);
      stalled.complete(_reply(''));
      await tester.pump();
      expect(calls, 1);
    },
  );

  test('Confirmed worksheet endpoints scope one call and preserve absolute configuration', () async {
    const start = 'CCOC(=O)[C@H](O)[C@@H](O)C(=O)OCC';
    const target = 'O=C(O)[C@H](O)[C@@H](O)C(=O)O';
    const alternateTarget = 'OC(=O)[C@H](O)[C@@H](O)C(O)=O';
    const label = '2（目标 2）';
    final diagnostics = <String>[];
    var calls = 0;
    final client = DeepSeekClient(
      createClient: () => MockClient((request) async {
        calls++;
        final sent = (jsonDecode(request.body) as Map)['messages'] as List;
        expect(sent, hasLength(3));
        expect(jsonEncode(sent[1]), contains('file-api-fixture'));
        expect(sent.last['content'], contains('重算本题 · $label'));
        expect(sent.last['content'], contains(start));
        expect(sent.last['content'], contains(target));
        return http.Response(
          jsonEncode({
            'usage': {'prompt_tokens': 120, 'completion_tokens': 34},
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content': jsonEncode({
                    'answers': [
                      _routeAnswer('第2题（目标2）', start, alternateTarget),
                    ],
                  }),
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
      identifyMolecules: (smiles) async => [
        for (final value in smiles)
          if (value == alternateTarget) target else value,
      ],
      onDiagnostic: diagnostics.add,
    );
    final result = await client.repairWorksheet(
      apiKey: 'test-key',
      original: _worksheet().single,
      correction: const WorksheetCorrection(
        label,
        start: start,
        target: target,
      ),
    );
    expect(calls, 1);
    expect(result.answers.single.label, label);
    expect(result.answers.single.route?.start.smiles, start);
    expect(result.answers.single.route?.steps.last.product.smiles, target);
    expect(
      diagnostics,
      contains('repair_answer prompt_tokens=120 completion_tokens=34'),
    );
    expect(
      diagnostics.any((line) => line.startsWith('repair_answer elapsed_ms=')),
      isTrue,
    );
    expect(diagnostics.join(), isNot(contains(start)));
  });

  test(
    'Repair withholds a mirrored endpoint and rejects a different goal label',
    () async {
      const label = '乙卷 1（目标 2）';
      const start = 'CCOC(=O)[C@H](C)O';
      const target = 'C[C@H](O)C(=O)O';
      const wrongTarget = 'C[C@@H](O)C(=O)O';
      for (final responseLabel in [label, '乙卷 1（目标 1）']) {
        var calls = 0;
        final client = DeepSeekClient(
          createClient: () => MockClient((_) async {
            calls++;
            return _reply(
              jsonEncode({
                'answers': [_routeAnswer(responseLabel, start, wrongTarget)],
              }),
            );
          }),
          identifyMolecules: (smiles) async => smiles,
        );
        final result = await client.repairWorksheet(
          apiKey: 'test-key',
          original: _worksheet().single,
          correction: const WorksheetCorrection(
            label,
            start: start,
            target: target,
          ),
        );
        expect(calls, 2);
        expect(result.answers.single.label, label);
        expect(result.answers.single.route, isNull);
        expect(result.answers.single.text, isEmpty);
        expect(result.answers.single.needsRouteReview, isTrue);
        if (responseLabel == label) {
          expect(result.answers.single.routeNote, contains('确'));
        }
      }
    },
  );

  test(
    'Repair recovers when an explanation is put in the review field',
    () async {
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          calls++;
          final candidate = {
            ..._routeAnswer('1', 'C=C', 'CCO'),
            if (calls == 1) 'route_note': '实际可用水合，试剂写在路线内。',
          };
          if (calls == 2) {
            expect(
              jsonDecode(request.body)['messages'].first['content'],
              contains('上次没有可展示的路线'),
            );
          }
          return _reply(
            jsonEncode({
              'answers': [candidate],
            }),
          );
        }),
        identifyMolecules: (smiles) async => smiles,
      );
      final result = await client.repairWorksheet(
        apiKey: 'test-key',
        original: _worksheet().single,
        correction: const WorksheetCorrection('1', start: 'C=C', target: 'CCO'),
      );
      expect(calls, 2);
      expect(result.answers.single.hasDrawableRoute, isTrue);
    },
  );

  test('Repair reads only the other endpoint and stops before solving if it is unclear', () async {
    var calls = 0;
    final client = DeepSeekClient(
      createClient: () => MockClient((request) async {
        calls++;
        final sent = (jsonDecode(request.body) as Map)['messages'] as List;
        expect(jsonEncode(sent), contains('只读取「4」的起始物'));
        expect(jsonEncode(sent), isNot(contains('CCO')));
        return _reply('{"label":"4","smiles":null,"stereo_unclear":true}');
      }),
      identifyMolecules: (smiles) async => smiles,
    );
    final result = await client.repairWorksheet(
      apiKey: 'test-key',
      original: _worksheet().single,
      correction: const WorksheetCorrection('4', target: 'CCO'),
    );
    expect(calls, 1);
    expect(result.answers.single.route, isNull);
    expect(result.answers.single.routeNote, contains('确认该端点'));
  });

  test('Repair requires agreement on the unconfirmed endpoint before displaying the route', () async {
    var calls = 0;
    final client = DeepSeekClient(
      createClient: () => MockClient((_) async {
        if (++calls == 1) {
          return _reply('{"label":"4","smiles":"CC=O","stereo_labels":[]}');
        }
        return _reply(
          jsonEncode({
            'answers': [
              _routeAnswer('4', 'CC=O', 'CCO', sourceStart: 'CC(=O)O'),
            ],
          }),
        );
      }),
      identifyMolecules: (smiles) async => smiles,
      inspectStructure: (_) async => (
        aromaticRings: 0,
        bromine: 0,
        chlorine: 0,
        carbonCount: 2,
        ketoneBranchDistance: null,
        singleRingSize: null,
        acyclicHydrocarbon: false,
        complexRings: false,
        stereoCenters: 0,
        stereo: const <String>[],
      ),
    );
    final result = await client.repairWorksheet(
      apiKey: 'test-key',
      original: _worksheet().single,
      correction: const WorksheetCorrection('4', target: 'CCO'),
    );
    expect(calls, 3);
    expect(result.answers.single.route, isNull);
    expect(result.answers.single.routeNote, contains('两次读图的起始物'));
  });

  for (final (wrongEnd, sameGraph, kind, feedback) in [
    ('CCCCC(C)CO', false, 'graph', '检查碳骨架、键级、官能团'),
    ('CCC[C@H](C)[C@H](C)O', true, 'stereo', '未指定的位置不补写构型'),
  ]) {
    test(
      'Confirmed endpoint gives specific retry feedback for $kind',
      () async {
        const start = 'CC(=O)OCC';
        const target = 'CCCC(C)C(C)O';
        const equivalent = 'CC(O)C(C)CCC';
        const label = '六、2（目标 2）';
        final diagnostics = <String>[];
        var calls = 0;
        final client = DeepSeekClient(
          createClient: () => MockClient((request) async {
            calls++;
            final payload = jsonDecode(request.body) as Map;
            final prompt =
                (payload['messages'] as List).first['content'] as String;
            expect(prompt, isNot(contains('示例')));
            expect(prompt, contains('路线的固定 JSON 格式'));
            if (calls == 2) {
              expect(prompt, contains(feedback));
              expect(prompt, contains(wrongEnd));
            }
            return _reply(
              jsonEncode({
                'answers': [
                  _routeAnswer(
                    label,
                    start,
                    calls == 1 ? wrongEnd : equivalent,
                    sourceTarget: calls == 1 ? target : wrongEnd,
                  ),
                ],
              }),
            );
          }),
          identifyMolecules: (inputs) async => [
            for (final smiles in inputs) smiles == equivalent ? target : smiles,
          ],
          checkRouteStructures: (checks) async {
            expect(checks, [('same_graph_without_stereo', target, wrongEnd)]);
            return [sameGraph];
          },
          onDiagnostic: diagnostics.add,
        );
        final reply = await client.repairWorksheet(
          apiKey: 'fixture',
          original: _worksheet().single,
          correction: const WorksheetCorrection(
            label,
            start: start,
            target: target,
          ),
        );
        expect(calls, 2);
        expect(
          diagnostics,
          contains('repair_result target_mismatch kind=$kind'),
        );
        expect(diagnostics.join(' '), isNot(contains(wrongEnd)));
        expect(reply.answers.single.route?.steps.single.product.smiles, target);
      },
    );
  }

  test(
    'Repair diagnoses an invalid product field and repeats the route schema',
    () async {
      final events = <String>[];
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          calls++;
          if (calls == 2) {
            expect(request.body, contains('未给出可解析的结构化路线'));
          }
          final answer = _routeAnswer('2', 'C=C', 'CCO')..['markdown'] = '解题说明';
          if (calls == 1) {
            final route = answer['route'] as Map;
            (route['steps'] as List).single['product'] = 'CCO';
          }
          return _reply(
            jsonEncode({
              'answers': [answer],
            }),
          );
        }),
        identifyMolecules: (inputs) async => inputs,
        onDiagnostic: events.add,
      );
      final reply = await client.repairWorksheet(
        apiKey: 'fixture',
        original: _worksheet().single,
        correction: const WorksheetCorrection('2', start: 'C=C', target: 'CCO'),
      );
      expect(calls, 2);
      expect(
        events,
        contains('repair_answer route_schema reason=invalid_product index=1'),
      );
      expect(reply.answers.single.hasDrawableRoute, isTrue);
    },
  );

  test(
    'A correct final SMILES cannot bypass a failed ketonic-hydrolysis check',
    () async {
      const source = 'CCOC(=O)C(CCC)C(C)=O';
      const aldehyde = 'CCCC(C)C=O';
      const target = 'CCCC(C)C(C)O';
      var calls = 0;
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          calls++;
          if (calls == 2) expect(request.body, contains('第 1 步水解并脱羧'));
          return _reply(
            jsonEncode({
              'answers': [
                {
                  'label': '2',
                  'synthesis': true,
                  'route': {
                    'start': {'name': '起始物', 'smiles': source},
                    'steps': [
                      {
                        'reaction': '酮式水解',
                        'product': {'name': '中间体', 'smiles': aldehyde},
                      },
                      {
                        'reaction': '格氏加成',
                        'reagents': 'CH3MgBr',
                        'product': {'name': '产物', 'smiles': target},
                      },
                    ],
                  },
                },
              ],
            }),
          );
        }),
        identifyMolecules: (inputs) async => inputs,
        checkRouteStructures: (checks) async {
          expect(checks, [
            ('hydrolysis_without_ring_formation', source, aldehyde),
            ('ester_decarboxylation', source, aldehyde),
            ('simple_methyl_grignard', aldehyde, target),
          ]);
          return [true, false, true];
        },
      );
      final reply = await client.repairWorksheet(
        apiKey: 'fixture',
        original: _worksheet().single,
        correction: const WorksheetCorrection(
          '2',
          start: source,
          target: target,
        ),
      );
      expect(calls, 2);
      expect(reply.answers.single.route, isNull);
      expect(reply.answers.single.routeNote, contains('第 1 步水解并脱羧'));
    },
  );

  test(
    'Matching worksheet guesses cannot pass conflicting repeated stereo labels',
    () async {
      const meso = 'OC(=O)[C@@H](O)[C@@H](O)C(=O)O';
      const start = 'CCOC(=O)[C@@H](O)[C@@H](O)C(=O)OCC';
      for (final (labels, drawable) in [
        (['R', 'R'], false),
        (['R'], false),
        (['R', 'S'], true),
      ]) {
        final replies = [
          {
            'questions': [
              _question('1', start, [meso]),
            ],
          },
          {
            'answers': [_routeAnswer('1', start, meso, id: '1')],
          },
          {
            'checks': [
              {
                'question_id': '1',
                'start': {'stereo_labels': labels},
                'target': {'stereo_labels': labels},
              },
            ],
          },
        ].iterator;
        final client = DeepSeekClient(
          createClient: () => MockClient((_) async {
            expect(replies.moveNext(), isTrue);
            return _reply(jsonEncode(replies.current));
          }),
          identifyMolecules: (smiles) async => smiles,
          inspectStructure: (_) async => (
            aromaticRings: 0,
            bromine: 0,
            chlorine: 0,
            carbonCount: 4,
            ketoneBranchDistance: null,
            singleRingSize: null,
            acyclicHydrocarbon: false,
            complexRings: false,
            stereoCenters: 2,
            stereo: const <String>['R', 'S'],
          ),
        );
        final result = await client.answer(
          apiKey: 'test-key',
          messages: _worksheet(),
        );
        expect(result.answers.single.hasDrawableRoute, drawable);
        if (!drawable) {
          expect(result.answers.single.route, isNull);
          expect(result.answers.single.text, isEmpty);
          expect(result.answers.single.routeNote, contains('起始物'));
        }
      }
    },
  );

  test(
    'A legacy recognition crop cannot be sent as an answer or repair',
    () async {
      final message = ChatMessage(
        ChatRole.user,
        '识别选区中的结构',
        legacyStructureReading: true,
        attachments: _worksheet().single.attachments,
      );
      final client = DeepSeekClient(
        createClient: () => throw StateError('旧选区触发了网络请求'),
      );
      await expectLater(
        client.answer(apiKey: 'test-key', messages: [message]),
        throwsA(isA<ChatFailure>()),
      );
      await expectLater(
        client.repairWorksheet(
          apiKey: 'test-key',
          original: message,
          correction: const WorksheetCorrection(
            '1',
            start: 'CCO',
            target: 'CC=O',
          ),
        ),
        throwsA(isA<ChatFailure>()),
      );
    },
  );

  test('An unrelated follow-up does not resend an old worksheet', () async {
    final client = DeepSeekClient(
      createClient: () => MockClient((request) async {
        final sent = jsonDecode(request.body) as Map;
        expect(jsonEncode(sent['messages']), isNot(contains('file-api-')));
        return _reply('教材条件下可用酸碱反应解释。');
      }),
    );
    final result = await client.answer(
      apiKey: 'test-key',
      messages: [
        ..._worksheet(),
        const ChatMessage(ChatRole.assistant, '先前的作答'),
        const ChatMessage(ChatRole.user, '苯酚为什么比乙醇酸性强？'),
      ],
    );
    expect(result.text, contains('酸碱反应'));
  });

  test(
    'Uses agreed printed R/S to correct a single stereochemical encoding',
    () async {
      const wrongStart = 'CCOC(=O)[C@@H](C)O';
      const wrongTarget = 'C[C@@H](O)C(=O)O';
      const expectedStart = 'CCOC(=O)[C@H](C)O';
      const expectedTarget = 'C[C@H](O)C(=O)O';
      final candidate = {
        ..._routeAnswer('1', wrongStart, wrongTarget, id: '1'),
        'source_start_configuration': 'S',
        'source_target_configuration': 'S',
      };
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        alignAbsoluteStereo: (smiles, label) async {
          expect(label, 'S');
          return switch (smiles) {
            wrongStart => expectedStart,
            wrongTarget => expectedTarget,
            _ => smiles,
          };
        },
        createClient: () => MockClient((_) async {
          return _reply(
            jsonEncode(
              ++calls == 1
                  ? {
                      'questions': [
                        {
                          ..._question('1', wrongStart, [wrongTarget]),
                          'start_configuration': 'S',
                          'targets': [
                            {'smiles': wrongTarget, 'configuration': 'S'},
                          ],
                        },
                      ],
                    }
                  : {
                      'answers': [candidate],
                    },
            ),
          );
        }),
      );
      final result = await client.answer(
        apiKey: 'test-key',
        messages: _worksheet(),
      );
      expect(result.answers.single.route?.start.smiles, expectedStart);
      expect(
        result.answers.single.route?.steps.last.product.smiles,
        expectedTarget,
      );
    },
  );

  test(
    'Corrects the recorded alkylation intermediate when its name matches',
    () {
      const invalid = 'CC1(CCC2CCCC2(C)=O)OCCO1';
      const corrected = 'CC1(CCC2CCCC2=O)OCCO1';
      const name = '2-(3,3-乙二氧基丁基)环戊酮';
      SynthesisRoute parseRoute({
        String productName = name,
        String smiles = invalid,
        bool intermediate = true,
      }) => SynthesisRoute.parse({
        'start': {'name': '起始物', 'smiles': 'CCO'},
        'steps': [
          {
            'reaction': '分子内烷基化',
            'product': {'name': productName, 'smiles': smiles},
          },
          if (intermediate)
            {
              'reaction': '缩酮水解',
              'product': {'name': '二酮', 'smiles': 'CC(=O)CCC1CCCC1=O'},
            },
        ],
      })!;

      final route = parseRoute();
      expect(route.steps.first.product.smiles, corrected);
      expect(
        SynthesisRoute.parse(route.toJson())!.steps.first.product.smiles,
        corrected,
      );
      expect(
        parseRoute(productName: '未确认的产物').steps.first.product.smiles,
        invalid,
      );
      expect(
        parseRoute(intermediate: false).steps.single.product.smiles,
        invalid,
      );
      expect(
        parseRoute(smiles: 'O=C1CCCCC1').steps.first.product.smiles,
        'O=C1CCCCC1',
      );
    },
  );

  test('Completes the Tollens workup for a neutral acid without changing other branches', () {
    SynthesisRoute routeWith(
      String conditions,
      String product, {
      String name = '产物',
    }) => SynthesisRoute.parse({
      'start': {'name': '苯甲醛', 'smiles': 'O=Cc1ccccc1'},
      'steps': [
        {
          'reaction': '醛氧化',
          'conditions': conditions,
          'product': {'name': name, 'smiles': product},
        },
      ],
    })!;
    const original = 'KMnO4 或 CrO3/H2SO4；或 Tollens 试剂';
    final corrected = routeWith(original, 'OC(=O)c1ccccc1');
    expect(corrected.steps.single.conditions, startsWith(original));
    expect(corrected.steps.single.conditions, contains('羧酸盐需经酸化'));
    expect(
      SynthesisRoute.parse(corrected.toJson())!.steps.single.conditions,
      corrected.steps.single.conditions,
    );
    const withWorkup = 'Tollens 试剂；随后酸化';
    expect(
      routeWith(withWorkup, 'O=C(O)c1ccccc1').steps.single.conditions,
      withWorkup,
    );
    const separate = 'NaOH、KMnO4 后酸化，或用 Tollens 试剂';
    expect(
      routeWith(separate, 'c1ccccc1C(=O)O').steps.single.conditions,
      contains('羧酸盐需经酸化'),
    );
    expect(
      routeWith(original, 'c1ccccc1C(=O)[O-]').steps.single.conditions,
      original,
    );
    expect(
      routeWith(original, 'COC(=O)c1ccccc1').steps.single.conditions,
      original,
    );
    const mischarged = 'O=C([O-])c1ccccc1.N';
    expect(
      routeWith(original, mischarged, name: '苯甲酸铵').steps.single.product.smiles,
      'O=C([O-])c1ccccc1.[NH4+]',
    );
    expect(
      routeWith(original, mischarged).steps.single.product.smiles,
      mischarged,
    );
    const incompleteSalt = '[O-]C(=O)c1ccccc1';
    final completedSalt = routeWith(original, incompleteSalt, name: '苯甲酸铵');
    expect(completedSalt.steps.single.product.smiles, '$incompleteSalt.[NH4+]');
    expect(
      SynthesisRoute.parse(completedSalt.toJson())!.steps.single.product.smiles,
      '$incompleteSalt.[NH4+]',
    );
    expect(
      routeWith(
        original,
        '$incompleteSalt.[Na+]',
        name: '苯甲酸铵',
      ).steps.single.product.smiles,
      '$incompleteSalt.[Na+]',
    );
  });

  test('Rereads worksheet columns and confirms stereochemistry on the independent retry', () async {
    const start = 'C[C@H](O)C(=O)OCC';
    const target = 'C[C@H](O)C(=O)O';
    const mirror = 'C[C@@H](O)C(=O)OCC';
    final diagnostics = <String>[];
    final requests = <String>[];
    final answer = _routeAnswer('1', start, target, id: '1');
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      onDiagnostic: diagnostics.add,
      createClient: () => MockClient((request) async {
        requests.add(request.body);
        return _reply(
          jsonEncode(switch (requests.length) {
            1 => {
              'questions': [
                _question('1', mirror, [target]),
                _question('2', 'C=C', ['CCO']),
              ],
            },
            2 => {
              'answers': [answer, _routeAnswer('2', 'C=C', 'CCO', id: '2')],
            },
            3 => {
              'structures': [
                {
                  'question_id': '1',
                  'start_smiles': start,
                  'target_smiles': target,
                },
              ],
            },
            _ => {
              'answers': [answer, _routeAnswer('2', 'C=C', 'CC=O', id: '2')],
            },
          }),
        );
      }),
    );
    final reply = await client.answer(
      apiKey: 'test-key',
      messages: _worksheet(),
      imageViews: const [
        (label: '题图左侧小题分栏', dataUrl: 'data:image/png;base64,QkJC'),
      ],
    );
    expect(requests, hasLength(4));
    expect(requests.first, isNot(contains('QkJC')));
    expect(requests[2], contains('QkJC'));
    expect(requests[3], contains('QkJC'));
    expect(requests[3], isNot(contains(start)));
    expect(diagnostics, contains('worksheet_reread requested=1 items=1'));
    expect(reply.answers.first.route?.start.smiles, start);
    expect(reply.answers.first.route?.steps.single.product.smiles, target);
    expect(reply.answers.last.route?.steps.single.product.smiles, 'CCO');
  });

  test('Decodes streamed Markdown before the final JSON event', () async {
    final wire = StreamController<List<int>>();
    final visible = Completer<String>();
    final previews = <String>[];
    final client = DeepSeekClient(
      createClient: () => MockClient.streaming((request, body) async {
        final requestBody =
            jsonDecode(await utf8.decoder.bind(body).join()) as Map;
        expect(requestBody['stream'], isTrue);
        return http.StreamedResponse(
          wire.stream,
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }),
    );
    final result = client.answer(
      apiKey: 'test-key',
      messages: const [ChatMessage(ChatRole.user, '解释结构')],
      onProgress: (text) {
        previews.add(text);
        if (text == '先看结构' && !visible.isCompleted) visible.complete(text);
      },
    );
    wire.add(_event(r'{"markdown":"先看\u7ed'));
    wire.add(_event(r'3构'));
    expect(await visible.future, '先看结构');
    expect(previews, ['先看', '先看结构']);
    wire.add(_event('。","molecules":[],"route":null}', reason: 'stop'));
    wire.add(utf8.encode('data: [DONE]\n\n'));
    await wire.close();
    expect((await result).text, '先看结构。');
  });

  test(
    'Keeps Markdown from interrupted or malformed structured replies',
    () async {
      const markdown = '**结论**：分步核对各中间体。\n\nSMILES: `CCO`';
      final start = '{"markdown":${jsonEncode(markdown)},';
      for (final (content, reason) in [
        ('$start"route":{"steps":[', 'length'),
        ('$start"molecules":[{"smiles":"F/C=C\\F"}]}', 'stop'),
      ]) {
        var calls = 0;
        final result = await _answer((_) {
          calls++;
          return _reply(content, reason: reason);
        });
        expect(result.text, contains(markdown));
        expect(result.text, contains('结构数据不完整'));
        expect(result.route, isNull);
        expect(result.molecules.single.smiles, 'CCO');
        expect(calls, 1);
      }
    },
  );

  test('Reads fenced JSON with a complete route', () async {
    final result = await _answer(
      (_) => _reply('''模型解答
```JSON
{"markdown":"正文","molecules":[],"route":{"start":{"name":"乙烯","smiles":"C=C"},"steps":[{"reaction":"水合","product":{"name":"乙醇","smiles":"CCO"}}]}}
```
'''),
    );
    expect(result.text, '正文');
    expect(result.route?.steps.single.product.smiles, 'CCO');
  });

  test('Retries unreadable responses once in Markdown mode', () async {
    for (final unreadable in [_reply('  '), http.Response('<html>', 200)]) {
      final formats = <Object?>[];
      final result = await _answer((request) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        formats.add(body['response_format']);
        return formats.length == 1
            ? unreadable
            : _reply('**结论**：正文可读取。\n\nSMILES: `CCO`');
      });
      expect(formats, [
        {'type': 'json_object'},
        {'type': 'text'},
      ]);
      expect(result.text, contains('正文可读取'));
      expect(result.molecules.single.smiles, 'CCO');
    }
  });

  test(
    'Format fallback preserves the requested model, reasoning and question',
    () async {
      final payloads = <Map<String, dynamic>>[];
      final events = <String>[];
      final client = DeepSeekClient(
        onDiagnostic: events.add,
        createClient: () => MockClient((request) async {
          payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (payloads.length == 1) return _reply(' ');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'stop',
                    'message': {
                      'content': '按已知条件讨论。',
                      'reasoning_content': 'private-reasoning',
                    },
                  },
                ],
                'usage': {
                  'prompt_tokens': 10,
                  'completion_tokens': 20,
                  'total_tokens': 30,
                  'completion_tokens_details': {'reasoning_tokens': 12},
                },
              }),
            ),
            200,
          );
        }),
      );
      final result = await client.answer(
        apiKey: 'private-key',
        messages: const [ChatMessage(ChatRole.user, '题面：未注明当量')],
        mode: DeepSeekAnswerMode.proThinking,
        stream: true,
      );
      expect(result.text, '按已知条件讨论。');
      expect(
        payloads.map((body) => body['model']),
        everyElement('deepseek-v4-pro'),
      );
      expect(
        payloads.map((body) => body['thinking']['type']),
        everyElement('enabled'),
      );
      expect(
        payloads.map((body) => body['reasoning_effort']),
        everyElement('high'),
      );
      expect(payloads.map((body) => body['max_tokens']), everyElement(16000));
      expect(payloads.map((body) => body['stream']), [true, false]);
      expect(payloads.first['messages'].last, payloads.last['messages'].last);
      expect(
        events,
        containsAll([
          'answer_retry retry_reason=unusable_reply',
          'answer_retry finish=stop content_chars=8',
          'answer_retry reasoning_tokens=12 final_tokens=8',
          'answer_retry total_tokens=30',
        ]),
      );
      expect(events.join(), isNot(contains('private-')));
      expect(events.join(), isNot(contains('未注明当量')));
    },
  );

  test('An interrupted SSE response keeps readable text but withholds its structure', () async {
    for (final malformed in [false, true]) {
      final events = <String>[];
      final client = DeepSeekClient(
        onDiagnostic: events.add,
        createClient: () => MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.fromIterable([
              if (malformed) utf8.encode('data: {invalid}\n\n'),
              _event(
                '{"markdown":"保留原文。","molecules":[{"name":"乙醇","smiles":"CCO"}]}',
                reason: malformed ? 'stop' : null,
              ),
              if (malformed) utf8.encode('data: [DONE]\n\n'),
            ]),
            200,
            headers: {'content-type': 'text/event-stream'},
          ),
        ),
      );
      final answer = await client.answer(
        apiKey: 'test-key',
        messages: const [ChatMessage(ChatRole.user, '解释结构')],
        stream: true,
      );
      expect(answer.text, contains('保留原文。'));
      expect(answer.text, contains('结构数据不完整'));
      expect(answer.molecules, isEmpty);
      expect(
        events,
        contains(
          malformed
              ? 'answer stream_incomplete done=true malformed_events=1'
              : 'answer stream_incomplete done=false malformed_events=0',
        ),
      );
    }
  });

  test(
    'Withholds a standalone drawing that conflicts with its known name',
    () async {
      final result =
          await DeepSeekClient(
            createClient: () => MockClient(
              (_) async => _reply(
                jsonEncode({
                  'markdown': '依次为丙醇和乙醇。',
                  'molecules': [
                    {'name': '1-丙醇', 'smiles': 'CCO'},
                    {'name': '乙醇', 'smiles': 'OCC'},
                  ],
                }),
              ),
            ),
            identifyMolecules: (input) async => [
              for (final smiles in input) smiles == 'OCC' ? 'CCO' : smiles,
            ],
          ).answer(
            apiKey: 'test-key',
            messages: const [ChatMessage(ChatRole.user, '请比较两者并绘图')],
          );
      expect(result.text, contains('结构数据不一致'));
      expect(result.molecules.single.smiles, 'OCC');
    },
  );

  test('Scans leaf questions and repairs a missing route without falling back to prose', () async {
    final requests = <Map<String, dynamic>>[];
    final route = {
      'start': {'name': '乙烯', 'smiles': 'C=C'},
      'steps': [
        {
          'reaction': '水合',
          'product': {'name': '乙醇', 'smiles': 'CCO'},
        },
      ],
    };
    final first = {
      'label': '六、1',
      'markdown': '第一小题',
      'synthesis': true,
      'source_target': 'CCO',
      'route': route,
    };
    final second = {'label': '六、2', 'markdown': '第二小题', 'synthesis': true};
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _reply(
          jsonEncode(switch (requests.length) {
            1 => {
              'questions': [
                {
                  'label': '六、1',
                  'synthesis': true,
                  'observation': '限制甲',
                  'targets': [
                    {'smiles': 'CCO'},
                  ],
                },
                {
                  'label': '六、2',
                  'synthesis': true,
                  'observation': '限制乙',
                  'targets': [
                    {'smiles': 'CCO'},
                  ],
                },
              ],
            },
            2 => {
              'question_count': 3,
              'answers': [
                {'label': '六、合成', 'markdown': '错误归组'},
                first,
                second,
              ],
            },
            _ => {
              'question_count': 1,
              'answers': [
                {...second, 'route': route, 'source_target': 'CCO'},
              ],
            },
          }),
        );
      }),
    );
    final result = await client.answer(
      apiKey: 'test-key',
      messages: [
        ChatMessage(
          ChatRole.user,
          '答附件里的题目',
          attachments: [
            ChatAttachment(
              name: '题目.png',
              fileId: 'file-api-test',
              isImage: true,
              expiresAt: DateTime.now().add(const Duration(days: 1)),
            ),
          ],
        ),
      ],
      imageViews: const [
        (label: '题目.png的右上局部', dataUrl: 'data:image/png;base64,AAAA'),
      ],
    );
    expect(requests.map((request) => request['max_tokens']), [
      6000,
      12000,
      12000,
    ]);
    expect(requests.map((request) => request['response_format']['type']), [
      'json_object',
      'text',
      'text',
    ]);
    final vision = (requests.first['messages'] as List)[1] as Map;
    final parts = vision['content'] as List;
    expect(parts[parts.length - 2], {
      'type': 'image_url',
      'image_url': {'url': 'data:image/png;base64,AAAA', 'detail': 'original'},
    });
    expect(parts.last['text'], contains('只清点'));
    expect((requests.last['messages'] as List)[1], {
      'role': 'user',
      'content': parts.take(parts.length - 1).toList(),
    });
    expect(
      (requests.last['messages'] as List).last['content'],
      contains('补齐这些小题或其合成路线：六、2'),
    );
    expect(result.answers.map((answer) => answer.label), ['六、1', '六、2']);
    expect(result.answers.every((answer) => answer.hasDrawableRoute), isTrue);
  });

  for (final retryMatches in [false, true]) {
    test(
      'Cross-checks drawn endpoints across independent replies (match: $retryMatches)',
      () async {
        final requests = <Map<String, dynamic>>[];
        final client = DeepSeekClient(
          identifyMolecules: (smiles) async => [
            for (final value in smiles)
              switch (value) {
                'OCCO' || 'C(CO)O' => 'same-start',
                'CC(O)CC' || 'CCC(O)C' => 'same-target',
                _ => value,
              },
          ],
          createClient: () => MockClient((request) async {
            requests.add(jsonDecode(request.body) as Map<String, dynamic>);
            if (requests.length == 1) {
              return _reply(
                jsonEncode({
                  'questions': [
                    {
                      'label': '第1题',
                      'synthesis': true,
                      'observation': '只用于第一次读图',
                      'drawn_start': 'OCCO',
                      'drawn_target': 'CC(O)CC',
                    },
                  ],
                }),
              );
            }
            return _reply(
              jsonEncode({
                'question_count': 1,
                'answers': [
                  {
                    'label': '第1题',
                    'markdown': '路线解答',
                    'synthesis': true,
                    'source_start': 'C(CO)O',
                    'source_target': 'CCC(O)C',
                    'route': {
                      'start': {'name': '起始物', 'smiles': 'C(CO)O'},
                      'steps': [
                        {
                          'reaction': '示意转化',
                          'product': {
                            'name': '产物',
                            'smiles': requests.length == 3 && retryMatches
                                ? 'CCC(O)C'
                                : 'CC(C)CO',
                          },
                        },
                      ],
                    },
                  },
                ],
              }),
            );
          }),
        );
        final result = await client.answer(
          apiKey: 'test-key',
          messages: [
            ChatMessage(
              ChatRole.user,
              '答附件里的题目',
              attachments: [
                ChatAttachment(
                  name: 'worksheet.png',
                  fileId: 'fixture',
                  isImage: true,
                  expiresAt: DateTime.now().add(const Duration(days: 1)),
                ),
              ],
            ),
          ],
        );
        expect(requests, hasLength(3));
        expect(requests.first['thinking'], {'type': 'disabled'});
        final solverContext =
            (requests[1]['messages'] as List).last['content'] as String;
        expect(solverContext, isNot(contains('CC(O)CC')));
        expect(solverContext, isNot(contains('只用于第一次读图')));
        expect(
          (requests.last['messages'] as List).last['content'],
          contains('重新沿原图核对'),
        );
        final answer = result.answers.single;
        if (retryMatches) {
          expect(answer.route?.steps.last.product.smiles, 'CCC(O)C');
        } else {
          expect(answer.route, isNull);
          expect(answer.text, isEmpty);
          expect(answer.routeNote, contains('目标产物'));
        }
      },
    );
  }

  test('Keeps an explicit uncertainty note for a synthesis question', () async {
    var calls = 0;
    final client = DeepSeekClient(
      createClient: () => MockClient((_) async {
        calls++;
        return _reply(
          calls == 1
              ? '{"questions":[{"label":"第1题","synthesis":true,"observation":"有模糊键线"}]}'
              : '{"question_count":1,"answers":[{"label":"第1题","synthesis":true,"route":null,"route_note":"右侧环的闭环处看不清。"}]}',
        );
      }),
    );
    final message = await client.answer(
      apiKey: 'test-key',
      messages: [
        ChatMessage(
          ChatRole.user,
          '请看附件',
          attachments: [
            ChatAttachment(
              name: '题目.pdf',
              fileId: 'file-api-test',
              isImage: false,
              expiresAt: DateTime.now().add(const Duration(days: 1)),
            ),
          ],
        ),
      ],
    );
    expect(calls, 2);
    expect(message.answers.single.route, isNull);
    expect(message.answers.single.routeNote, '右侧环的闭环处看不清。');
  });

  test('Changes transport on a blank attachment response and still reads structured routes', () async {
    final requests = <Map<String, dynamic>>[];
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (requests.length == 1) return _reply(_oneQuestionScan);
        if (requests.length == 2) return _reply('   ');
        return _reply(
          '```json\n${jsonEncode({
            'answers': [_fixtureQuestion],
          })}\n```',
        );
      }),
    );
    final reply = await client.answer(
      apiKey: 'test-key',
      messages: _worksheet(),
      stream: true,
    );
    expect(requests, hasLength(3));
    expect(requests[1]['response_format'], {'type': 'text'});
    expect(requests[1]['thinking'], {'type': 'disabled'});
    expect(requests[1]['stream'], isFalse);
    expect(requests.last['response_format'], {'type': 'json_object'});
    expect(requests.last['thinking'], {'type': 'disabled'});
    expect(requests.last['stream'], isFalse);
    expect(reply.answers.single.hasDrawableRoute, isTrue);
  });

  test('Keeps finished routes before a truncated section, even if retry fails', () async {
    var calls = 0;
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((_) async {
        calls++;
        if (calls == 1) {
          return _reply(
            '{"questions":[$_oneQuestionScanEntry, {"label":"第2题","synthesis":true,"targets":[{"smiles":"CC"}]}]}',
          );
        }
        if (calls == 3) return _reply('');
        return _reply(
          '''{"question_count":2,"answers":[${jsonEncode(_fixtureQuestion)}, {"label":"第2题"''',
          reason: 'length',
        );
      }),
    );
    final reply = await client.answer(
      apiKey: 'test-key',
      messages: _worksheet(),
    );
    expect(calls, 3);
    expect(reply.answers.first.hasDrawableRoute, isTrue);
    expect(reply.answers.last.needsRouteReview, isTrue);
    expect(reply.text, contains('未完整生成'));
  });

  test('Separates worksheet targets and withholds the incorrect routes from the live regression', () async {
    const start = 'c1ccccc1CC(Br)(C)C';
    const ester = 'CCOC(=O)C(C)(C)Cc1ccccc1';
    const alcohol = 'CC(C)(O)C(C)(C)Cc1ccccc1';
    const ketone = 'CC(=O)C(CC)Cc1ccccc1';
    const aldehyde = 'O=C1C(CCC=O)CCC1';
    final grouped = _routeAnswer(
      '第2题',
      'CC(Br)Cc1ccccc1',
      'CC(CC(=O)O)Cc1ccccc1',
    );
    final first = _routeAnswer('第1题', 'CCCO', 'CC(O)CC(=O)O');
    final third = _routeAnswer(
      '第3题',
      'CCOC(=O)CC(C)=O',
      'CCC(CC)C(=O)Cc1ccccc1',
      sourceTarget: ketone,
    );
    final fourth = {
      ..._routeAnswer(
        '第4题',
        'C1=CCCCC1',
        'CCCC1CCCC1=O',
        sourceTarget: aldehyde,
      ),
      'route_note': '末端醛基需要核对。',
    };
    final requests = <Map<String, dynamic>>[];
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _reply(
          jsonEncode(switch (requests.length) {
            1 => {
              'questions': [
                _question('第1题', 'CCCO', ['CC(O)CC(=O)O']),
                _question('第2题', start, [ester, alcohol]),
                _question('第3题', null, [ketone]),
                _question('第4题', 'C1=CCCCC1', [aldehyde]),
              ],
            },
            2 => {
              'answers': [first, grouped, third, fourth],
            },
            _ => {
              'answers': [
                {...grouped, 'question_id': '2', 'source_target': ester},
                _routeAnswer('第2题第二个结构', start, alcohol, id: '3'),
                third,
              ],
            },
          }),
        );
      }),
    );
    final reply = await client.answer(
      apiKey: 'test-key',
      messages: _worksheet(),
    );
    expect(requests, hasLength(3));
    final inventory =
        (requests[1]['messages'] as List).last['content'] as String;
    expect(inventory, contains('第2题（目标 1）'));
    expect(inventory, contains('第2题（目标 2）'));
    expect(inventory, isNot(contains(ester)));
    expect(reply.answers.map((answer) => answer.label), [
      '第1题',
      '第2题（目标 1）',
      '第2题（目标 2）',
      '第3题',
      '第4题',
    ]);
    expect(reply.answers.map((answer) => answer.hasDrawableRoute), [
      true,
      false,
      true,
      false,
      false,
    ]);
    expect(reply.answers[1].routeNote, contains('起始物'));
    expect(reply.answers[3].routeNote, contains('目标产物'));
    expect(reply.answers[4].routeNote, '末端醛基需要核对。');
    expect(reply.answers[4].route, isNull);
    expect(reply.answers[4].molecules, isEmpty);
  });

  test(
    'Retains an unreadable counted target as a separate pending item',
    () async {
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        createClient: () => MockClient((_) async {
          calls++;
          return _reply(
            jsonEncode(
              calls == 1
                  ? {
                      'questions': [
                        {
                          ..._question('第1题', 'C=C', ['CCO']),
                          'target_count': 2,
                        },
                      ],
                    }
                  : {
                      'answers': [
                        {..._fixtureQuestion, 'question_id': '1'},
                      ],
                    },
            ),
          );
        }),
      );
      final reply = await client.answer(
        apiKey: 'test-key',
        messages: _worksheet(),
      );
      expect(calls, 3);
      expect(reply.answers.first.hasDrawableRoute, isTrue);
      expect(reply.answers.last.label, '第1题（目标 2）');
      expect(reply.answers.last.needsRouteReview, isTrue);
    },
  );

  for (final recoveredScan in [false, true]) {
    test(
      'Requires independent inventory after a blank scan (recovered: $recoveredScan)',
      () async {
        final formats = <Object?>[];
        final client = DeepSeekClient(
          identifyMolecules: (smiles) async => smiles,
          createClient: () => MockClient((request) async {
            final data = jsonDecode(request.body) as Map;
            formats.add(data['response_format']);
            return _reply(switch (formats.length) {
              1 => '',
              2 => recoveredScan ? _oneQuestionScan : '',
              _ => jsonEncode({
                'answers': [_fixtureQuestion],
              }),
            });
          }),
        );
        final reply = await client.answer(
          apiKey: 'test-key',
          messages: _worksheet(),
        );
        expect(formats, [
          {'type': 'json_object'},
          {'type': 'text'},
          {'type': 'text'},
        ]);
        expect(reply.answers.single.hasDrawableRoute, recoveredScan);
        expect(reply.answers.single.needsRouteReview, !recoveredScan);
      },
    );
  }

  test(
    'An inventory retry does not consume the separate answer retry',
    () async {
      final diagnostics = <String>[];
      final stages = <Object?>[];
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        onDiagnostic: diagnostics.add,
        createClient: () => MockClient((request) async {
          final data = jsonDecode(request.body) as Map;
          stages.add(data['response_format']);
          return _reply(switch (stages.length) {
            1 => '   ',
            2 => '清点结果\n$_oneQuestionScan\n结束',
            3 => '   ',
            _ =>
              '分题结果\n${jsonEncode({
                'answers': [_fixtureQuestion],
              })}\n结束',
          });
        }),
      );
      final reply = await client.answer(
        apiKey: 'test-key',
        messages: _worksheet(),
      );
      expect(stages, [
        {'type': 'json_object'},
        {'type': 'text'},
        {'type': 'text'},
        {'type': 'json_object'},
      ]);
      expect(reply.answers.single.hasDrawableRoute, isTrue);
      expect(
        diagnostics,
        containsAll([
          'inventory finish=stop content_chars=0',
          'inventory outcome=empty_reply',
          'inventory_retry items=1',
          'answer parsed=false items=0',
          'answer_retry parsed=true items=1',
        ]),
      );
      expect(diagnostics.join('\n'), isNot(contains('test-key')));
      expect(diagnostics.join('\n'), isNot(contains('第1题')));
    },
  );

  test('An inventory reply with only explanations uses the separate format fallback', () async {
    final diagnostics = <String>[];
    final requests = <Map>[];
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      onDiagnostic: diagnostics.add,
      createClient: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map);
        return _reply(switch (requests.length) {
          1 => '**一、1（A、B）**\n\n结论：分别通过不同路线得到目标产物。',
          2 => _oneQuestionScan,
          _ => jsonEncode({
            'answers': [_fixtureQuestion],
          }),
        });
      }),
    );
    final result = await client.answer(
      apiKey: 'test-key',
      messages: _worksheet(),
    );
    expect(requests[0]['response_format'], {'type': 'json_object'});
    expect(requests[1]['response_format'], {'type': 'text'});
    expect(diagnostics, contains('inventory outcome=invalid_json'));
    expect(result.answers.single.hasDrawableRoute, isTrue);
  });

  test(
    'Withdraws an accepted image route when a later independent read disagrees',
    () async {
      const wrongStart = 'CCC#C';
      const wrongEnd = 'CC/C=C/CC';
      final firstB = _routeAnswer('1B', wrongStart, wrongEnd, id: '1');
      final firstSecond = _routeAnswer(
        '2',
        'OC1CCCCC1',
        'O=C1OCCCCCC1',
        id: '2',
      );
      final correctedSecond = _routeAnswer(
        '2',
        'OC1CCCCC1',
        'O=C1OCCCCC1',
        id: '2',
      );
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        createClient: () => MockClient((_) async {
          calls++;
          return _reply(
            jsonEncode(switch (calls) {
              1 => {
                'questions': [
                  _question('1B', wrongStart, [wrongEnd]),
                  _question('2', 'OC1CCCCC1', ['O=C1OCCCCC1']),
                ],
              },
              2 => {
                'answers': [firstB, firstSecond],
              },
              _ => {
                'answers': [
                  {
                    'label': '1B',
                    'question_id': '1',
                    'synthesis': true,
                    'source_start': 'CC#CC',
                    'source_target': 'CC/C=C/C',
                    'route': null,
                    'route_note': '需要再核对。',
                  },
                  correctedSecond,
                ],
              },
            }),
          );
        }),
      );
      final result = await client.answer(
        apiKey: 'test-key',
        messages: _worksheet(),
      );
      expect(calls, 3);
      expect(result.answers.first.route, isNull);
      expect(result.answers.first.routeNote, contains('两次作答读取的起始物结构不同'));
      expect(
        result.answers.last.route?.steps.single.product.smiles,
        'O=C1OCCCCC1',
      );
    },
  );

  test(
    'A blind count can withhold matching but incorrect image structures',
    () async {
      const alkyne = 'CCC#C';
      const alkene = 'CC/C=C/CC';
      const lactone = 'O=C1CCCCO1';
      const acetylbenzoate = 'COC(=O)c1ccc(C(C)=O)cc1';
      const reduced = 'COC(=O)c1ccc(C(C)O)cc1';
      final payloads = [
        {
          'questions': [
            _question('1B', alkyne, [alkene]),
            _question('2', 'OC1CCCCC1', [lactone]),
            _question('3', acetylbenzoate, [reduced]),
          ],
        },
        {
          'answers': [
            _routeAnswer('1B', alkyne, alkene, id: '1'),
            _routeAnswer('2', 'OC1CCCCC1', lactone, id: '2'),
            _routeAnswer('3', acetylbenzoate, reduced, id: '3'),
          ],
        },
        {
          'checks': [
            {
              'question_id': '1',
              'start': {'carbons': 5},
            },
            {
              'question_id': '2',
              'target': {'single_ring_size': 7},
            },
            {
              'question_id': '3',
              'start': {'carbons': 8, 'single_ring_size': 6},
            },
          ],
        },
      ];
      var calls = 0;
      final client = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        inspectStructure: (smiles) async => (
          aromaticRings: 0,
          bromine: 0,
          chlorine: 0,
          carbonCount: switch (smiles) {
            alkyne => 4,
            lactone => 5,
            _ => 10,
          },
          ketoneBranchDistance: null,
          singleRingSize: [lactone, acetylbenzoate, reduced].contains(smiles)
              ? 6
              : null,
          acyclicHydrocarbon: smiles == alkyne || smiles == alkene,
          complexRings: false,
          stereoCenters: 0,
          stereo: const <String>[],
        ),
        createClient: () => MockClient((request) async {
          final data = jsonDecode(request.body) as Map;
          if (calls == 2) {
            final sent = jsonEncode(data['messages']);
            expect(sent, contains('无需解答或转写 SMILES'));
            expect(sent, contains('file-api-fixture'));
            expect(sent, isNot(contains(alkyne)));
            expect(sent, isNot(contains(lactone)));
          }
          return _reply(jsonEncode(payloads[calls++]));
        }),
      );
      final result = await client.answer(
        apiKey: 'test-key',
        messages: _worksheet(),
      );
      expect(calls, 3);
      expect(result.answers.map((item) => item.hasDrawableRoute), [
        false,
        false,
        true,
      ]);
      expect(result.answers[0].routeNote, contains('5 个碳，路线结构有 4 个碳'));
      expect(result.answers[1].routeNote, contains('7 元环，路线结构为 6 元环'));
    },
  );

  test('Explicit follow-up about a retained image still checks the route endpoints', () async {
    const followUp = '请再解释第 1 题的路线';
    expect(
      const ChatMessage(ChatRole.user, '请再核对原图第1题').referencesWorksheet,
      isTrue,
    );
    final requests = <Map<String, dynamic>>[];
    final client = DeepSeekClient(
      identifyMolecules: (smiles) async => smiles,
      createClient: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _reply(
          requests.length == 1
              ? _oneQuestionScan
              : jsonEncode({
                  'answers': [
                    _routeAnswer('第1题', 'C=C', 'CC=O', sourceTarget: 'CCO'),
                  ],
                }),
        );
      }),
    );
    final reply = await client.answer(
      apiKey: 'test-key',
      messages: [
        ..._worksheet(),
        const ChatMessage(ChatRole.assistant, '旧回答'),
        const ChatMessage(ChatRole.user, followUp),
      ],
    );
    expect(requests, hasLength(3));
    final scanSource = requests.first['messages'][1]['content'] as List;
    expect(scanSource.first, {'type': 'file', 'file_id': 'file-api-fixture'});
    expect(
      scanSource.any(
        (part) =>
            part['text'] is String &&
            (part['text'] as String).contains(followUp),
      ),
      isTrue,
    );
    expect(reply.answers.single.route, isNull);
    expect(reply.answers.single.routeNote, contains('目标产物'));
  });

  test(
    'Stops after two unusable replies and never retries a filtered reply',
    () async {
      for (final (reason, expectedCalls) in [
        ('stop', 2),
        ('content_filter', 1),
      ]) {
        var calls = 0;
        await expectLater(
          _answer((_) {
            calls++;
            return _reply('', reason: reason);
          }),
          throwsA(isA<ChatFailure>()),
        );
        expect(calls, expectedCalls);
      }
    },
  );

  test(
    'P0: withholds hydride alkene hydration, dialdehyde carbonyl swap, lost hydroxymethyl alkylation, and misplaced ring ketone substituent while keeping valid controls',
    () async {
      // 1) Hydride reagent claiming alkene hydration is blocked immediately.
      final hydrationClient = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        checkRouteMolecules: (smiles) async => List.filled(smiles.length, null),
        checkRouteStructures: (steps) async => List.filled(steps.length, true),
        createClient: () => MockClient((_) async => _reply(jsonEncode({
          'markdown': '解析',
          'route': {
            'start': {'name': '环己酮', 'smiles': 'O=C1CCCCC1'},
            'steps': [
              {
                'reaction': '羰基烯烃化',
                'reagents': '(EtO)2P(=O)CH2COOEt, NaH',
                'product': {'name': '不饱和酯', 'smiles': 'CCOC(=O)C=C1CCCCC1'},
              },
              {
                'reaction': '双键水合与酯还原',
                'reagents': 'LiAlH4',
                'product': {'name': '二醇', 'smiles': 'OCC1CCCCC1O'},
              },
            ],
          },
        }))),
      );
      final hydrationReply = await hydrationClient.answer(
        apiKey: 'test-key',
        messages: const [ChatMessage(ChatRole.user, '以环己酮为原料合成 2-(羟甲基)环己醇')],
      );
      expect(hydrationReply.route, isNull);
      expect(hydrationReply.routeReviewPending, isTrue);
      expect(hydrationReply.text, contains('氢化物还原试剂不能实现双键水合'));

      // 2) Dialdehyde aldol swapping aldehyde for ketone+CH2OH, and alkylation losing CH2OH, are withheld; valid control displays.
      for (final (badAldol, badAlkylation, expectRoute) in [
        (true, false, false),
        (false, true, false),
        (false, false, true),
      ]) {
        var calls = 0;
        final routeClient = DeepSeekClient(
          identifyMolecules: (smiles) async => smiles,
          checkRouteMolecules: (smiles) async => List.filled(smiles.length, null),
          checkRouteStructures: (steps) async => [
            for (final (kind, _, _) in steps)
              if (kind == 'intramolecular_aldol')
                !badAldol
              else if (kind == 'alkylation')
                !badAlkylation
              else
                true,
          ],
          createClient: () => MockClient((_) async {
            calls++;
            return _reply(jsonEncode(
              calls == 1
                  ? {
                      'questions': [
                        _question('五、3', 'C1=CCCCC1', ['O=C1CCCC1Cc1ccccc1']),
                      ],
                    }
                  : {
                      'answers': [
                        {
                          'label': '五、3',
                          'synthesis': true,
                          'source_start': 'C1=CCCCC1',
                          'source_target': 'O=C1CCCC1Cc1ccccc1',
                          'route': {
                            'start': {'name': '环己烯', 'smiles': 'C1=CCCCC1'},
                            'steps': [
                              {
                                'reaction': '臭氧化裂解',
                                'reagents': 'O3, Zn/H2O',
                                'product': {'name': '己二醛', 'smiles': 'O=CCCCCC=O'},
                              },
                              {
                                'reaction': '分子内羟醛缩合',
                                'reagents': '稀 NaOH',
                                'product': {
                                  'name': badAldol ? '2-羟基环戊基甲醛' : '2-羟基环戊基甲醛',
                                  'smiles': badAldol ? 'O=C1CCCC1CO' : 'O=CC1CCCC1O',
                                },
                              },
                              {
                                'reaction': '与苄溴烷基化',
                                'reagents': '苄溴, K2CO3',
                                'product': {'name': '产物', 'smiles': 'O=C1CCCC1Cc1ccccc1'},
                              },
                            ],
                          },
                        },
                      ],
                    },
            ));
          }),
        );
        final reply = await routeClient.answer(
          apiKey: 'test-key',
          messages: _worksheet(),
        );
        expect(reply.answers.single.hasDrawableRoute, expectRoute);
      }

      // 3) Misplaced ring ketone substituent (4- vs 3-position) caught via blind endpoint_evidence and source_target_name.
      const threeSub = 'CC1(CC(=O)O)CC(=O)CCC1';
      const fourSub = 'CC1(CC(=O)O)CCC(=O)CC1';
      const diester = 'CCOC(=O)CC(=O)OCC';
      for (final (candidate, expectShown) in [(fourSub, false), (threeSub, true)]) {
        var calls = 0;
        final ringClient = DeepSeekClient(
          identifyMolecules: (smiles) async => smiles,
          inspectStructure: (smiles) async => (
            aromaticRings: 0,
            bromine: 0,
            chlorine: 0,
            carbonCount: 9,
            ketoneBranchDistance: null,
            singleRingSize: 6,
            acyclicHydrocarbon: false,
            complexRings: false,
            stereoCenters: 0,
            stereo: const <String>[],
          ),
          checkRouteMolecules: (smiles) async => List.filled(smiles.length, null),
          checkRouteStructures: (steps) async => [
            for (final (kind, source, _) in steps)
              if (kind.startsWith('ring_ketone_substituent_bonds:'))
                int.parse(kind.split(':')[1]) == (source == threeSub ? 2 : 3)
              else
                true,
          ],
          createClient: () => MockClient((_) async {
            calls++;
            return _reply(jsonEncode(switch (calls) {
              1 => {
                'questions': [
                  _question('五、2', diester, [candidate]),
                ],
              },
              2 => {
                'answers': [
                  {
                    'label': '五、2',
                    'synthesis': true,
                    'source_start': diester,
                    'source_target': candidate,
                    'source_target_name': '3-甲基-3-羧甲基环己酮',
                    'route': {
                      'start': {'name': '丙二酸二乙酯', 'smiles': diester},
                      'steps': [
                        {
                          'reaction': '环化与脱羧',
                          'product': {'name': '3-甲基-3-羧甲基环己酮', 'smiles': candidate},
                        },
                      ],
                    },
                  },
                ],
              },
              _ => {
                'checks': [
                  {
                    'question_id': '1',
                    'target': {'ring_ketone_substituent_bonds': 2, 'single_ring_size': 6},
                  },
                ],
              },
            }));
          }),
        );
        final reply = await ringClient.answer(
          apiKey: 'test-key',
          messages: _worksheet(),
        );
        expect(reply.answers.single.hasDrawableRoute, expectShown);
      }

      // 4) Repair binds user-confirmed endpoints, label and target number to original attachment and blocks failing intermediate step.
      const repairLabel = '五、2（目标 2）';
      var repairCalls = 0;
      final repairClient = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        checkRouteMolecules: (smiles) async => List.filled(smiles.length, null),
        checkRouteStructures: (steps) async => [
          for (final (kind, _, _) in steps)
            if (kind == 'ester_decarboxylation') false else true,
        ],
        createClient: () => MockClient((request) async {
          repairCalls++;
          final body = jsonDecode(request.body) as Map;
          expect(jsonEncode(body['messages']), contains('file-api-fixture'));
          expect(jsonEncode(body['messages']), contains(repairLabel));
          return _reply(jsonEncode({
            'answers': [
              {
                'label': repairLabel,
                'synthesis': true,
                'route': {
                  'start': {'name': '已确认原料', 'smiles': diester},
                  'steps': [
                    {
                      'reaction': '皂化、酸化、脱羧',
                      'reagents': 'NaOH, H3O+',
                      'product': {'name': '已确认的目标产物', 'smiles': threeSub},
                    },
                  ],
                },
              },
            ],
          }));
        }),
      );
      final repaired = await repairClient.repairWorksheet(
        apiKey: 'test-key',
        original: _worksheet().single,
        correction: const WorksheetCorrection(
          repairLabel,
          start: diester,
          target: threeSub,
        ),
      );
      expect(repairCalls, 2);
      expect(repaired.answers.single.label, repairLabel);
      expect(repaired.answers.single.route, isNull);
      expect(repaired.answers.single.routeNote, contains('水解并脱羧'));
    },
  );

  test(
    'P1: completion validation catches conflicting lactam names, unexpanded groups, and text/SMILES methylene mismatch while retaining verified slots and valid chemistry',
    () async {
      const lactam5 = 'NCC1CCC(=O)NC1';
      const lactam4 = 'NCC1CC(=O)NCC1';
      const lactam6 = 'NCC1CCCC(=O)N1';
      const lactamStart = 'N#CC1CCC(=O)NC1';
      const lactone = 'O=C1CCCO1';
      const phMgBr = 'c1ccccc1[Mg]Br';
      const diol = 'OCCCC(O)(c1ccccc1)c1ccccc1';
      const diolAlt = 'OC(CCC(O))(c1ccccc1)c1ccccc1';
      const aceto = 'CCOC(=O)CC(C)=O';
      const bnBr = 'BrCc1ccccc1';
      const benzylated = 'CCOC(=O)C(Cc1ccccc1)C(C)=O';
      const benzylAcetone = 'CC(=O)CCc1ccccc1';
      const phenylAcetone = 'CC(=O)Cc1ccccc1';

      List<String?> mockIdentify(List<String> inputs) => [
        for (final s in inputs)
          if (s == diolAlt)
            diol
          else if (s == 'OC(CCC(O)Ph)Ph')
            null
          else
            s,
      ];

      // Case A: Q17 conflicting/wrong lactam name on right SMILES -> blocked; right name -> passes;
      //         Q18 unexpanded Ph -> blocked with unexpanded_group; valid equivalent SMILES -> passes;
      //         Q22 blank (a) valid + blank (b) missing methylene -> retains blank 1 & blocks blank 2 in order.
      for (final validPass in [false, true]) {
        var calls = 0;
        final diagnostics = <String>[];
        final client = DeepSeekClient(
          identifyMolecules: (s) async => mockIdentify(s),
          checkRouteStructures: (steps) async => [
            for (final (kind, source, target) in steps)
              if (kind == 'blank_lactone_phenylgrignard')
                mockIdentify([target]).single == diol
              else if (kind == 'blank_acetoacetate_benzylation')
                target == benzylated
              else if (kind == 'blank_acetoacetate_hydrolysis')
                source == benzylated && target == benzylAcetone
              else if (kind.startsWith('ring_lactam_locant:'))
                int.parse(kind.split(':')[1]) == 5
              else
                true,
          ],
          onDiagnostic: diagnostics.add,
          createClient: () => MockClient((_) async {
            calls++;
            return _reply(jsonEncode(switch (calls) {
              1 => {
                'questions': [
                  {
                    'label': '17',
                    'kind': 'completion',
                    'blanks': 1,
                    'synthesis': false,
                    'starting_materials': [
                      {'name': '起始物', 'smiles': lactamStart},
                    ],
                    'targets': [],
                  },
                  {
                    'label': '18',
                    'kind': 'completion',
                    'blanks': 1,
                    'synthesis': false,
                    'starting_materials': [
                      {'name': 'γ-丁内酯', 'smiles': lactone},
                    ],
                    'targets': [],
                  },
                  {
                    'label': '22',
                    'kind': 'completion',
                    'blanks': 2,
                    'synthesis': false,
                    'starting_materials': [
                      {'name': '乙酰乙酸乙酯', 'smiles': aceto},
                    ],
                    'targets': [],
                  },
                ],
              },
              2 => {
                'checks': [
                  {
                    'question_id': '1',
                    'blanks': [lactam5],
                    'blank_checks': [
                      {'reactants': [lactamStart], 'rule': null},
                    ],
                  },
                  {
                    'question_id': '2',
                    'blanks': [diol],
                    'blank_checks': [
                      {'reactants': [lactone, phMgBr], 'rule': 'lactone_phenylgrignard'},
                    ],
                  },
                  {
                    'question_id': '3',
                    'blanks': [benzylated, benzylAcetone],
                    'blank_checks': [
                      {'reactants': [aceto, bnBr], 'rule': 'acetoacetate_benzylation'},
                      {'reactants': [], 'rule': 'acetoacetate_hydrolysis'},
                    ],
                  },
                ],
              },
              _ => {
                'answers': [
                  {
                    'question_id': '1',
                    'label': '17',
                    'kind': 'completion',
                    'synthesis': false,
                    'markdown': '催化加氢还原腈基。',
                    'molecules': [
                      {
                        'name': validPass
                            ? '( ) 5-(氨甲基)哌啶-2-酮'
                            : '( ) 6-氨基甲基-2-哌啶酮（4-(氨基甲基)哌啶-2-酮）',
                        'smiles': lactam5,
                      },
                    ],
                    'blank_inputs': [[lactamStart]],
                  },
                  {
                    'question_id': '2',
                    'label': '18',
                    'kind': 'completion',
                    'synthesis': false,
                    'markdown': '酸化后得 1,1-二苯基丁烷-1,4-二醇。',
                    'molecules': [
                      {
                        'name': '( ) 1,1-二苯基丁烷-1,4-二醇',
                        'smiles': validPass ? diolAlt : 'OC(CCC(O)Ph)Ph',
                      },
                    ],
                    'blank_inputs': [[lactone, phMgBr]],
                  },
                  {
                    'question_id': '3',
                    'label': '22',
                    'kind': 'completion',
                    'synthesis': false,
                    'markdown': validPass
                        ? '(a) 得 2-苄基乙酰乙酸乙酯。(b) 脱羧得 4-苯基-2-丁酮。'
                        : '(a) 得 2-苄基乙酰乙酸乙酯。(b) 脱羧得苄基丙酮。',
                    'molecules': [
                      {'name': '( a ) 2-苄基乙酰乙酸乙酯', 'smiles': benzylated},
                      {
                        'name': validPass ? '( b ) 4-苯基-2-丁酮' : '( b ) 1-苯基-2-丙酮',
                        'smiles': validPass ? benzylAcetone : phenylAcetone,
                      },
                    ],
                    'blank_inputs': [[aceto, bnBr], []],
                  },
                ],
              },
            }));
          }),
        );
        final reply = await client.answer(
          apiKey: 'test-key',
          messages: _worksheet(),
        );
        expect(reply.answers, hasLength(3));
        if (!validPass) {
          expect(reply.answers[0].molecules.single.smiles, lactam5);
          expect(reply.answers[0].blankNotes.single, contains('矛盾'));
          expect(reply.answers[1].molecules.single.name, contains('待核对'));
          expect(reply.answers[1].blankNotes.single, contains('Ph'));
          expect(diagnostics, contains('completion unexpanded_group'));
          expect(reply.answers[2].molecules.first.name, '第 1 空 · ( a ) 2-苄基乙酰乙酸乙酯');
          expect(reply.answers[2].molecules.last.name, contains('待核对'));
          expect(reply.answers[2].blankNotes[0], isNull);
          expect(reply.answers[2].blankNotes[1], contains('不一致'));
        } else {
          expect(reply.answers[0].molecules.single.smiles, lactam5);
          expect(reply.answers[0].blankNotes, isEmpty);
          expect(reply.answers[1].molecules.single.smiles, diolAlt);
          expect(reply.answers[1].blankNotes, isEmpty);
          expect(reply.answers[2].molecules, hasLength(2));
          expect(reply.answers[2].blankNotes, isEmpty);
        }
        // Avoid unused warnings for helper references.
        expect(lactam4, isNot(lactam6));
      }

      // Case B: Stereo, formal charges, and isotopes continue passing completion validation.
      var specialCalls = 0;
      final specialClient = DeepSeekClient(
        identifyMolecules: (s) async => s,
        createClient: () => MockClient((_) async {
          specialCalls++;
          return _reply(jsonEncode(switch (specialCalls) {
            1 => {
              'questions': [
                {'label': '1', 'kind': 'completion', 'blanks': 3, 'synthesis': false, 'targets': []},
              ],
            },
            2 => {
              'checks': [
                {
                  'question_id': '1',
                  'blanks': ['C[C@H](O)C(=O)O', '[NH4+]', '[13CH3]CO'],
                  'blank_checks': [
                    {'reactants': [], 'rule': null},
                    {'reactants': [], 'rule': null},
                    {'reactants': [], 'rule': null},
                  ],
                },
              ],
            },
            _ => {
              'answers': [
                {
                  'question_id': '1',
                  'label': '1',
                  'kind': 'completion',
                  'synthesis': false,
                  'markdown': '保留构型、电荷与同位素。',
                  'molecules': [
                    {'name': '(a) (S)-乳酸', 'smiles': 'C[C@H](O)C(=O)O'},
                    {'name': '(b) 铵离子', 'smiles': '[NH4+]'},
                    {'name': '(c) 标记乙醇', 'smiles': '[13CH3]CO'},
                  ],
                },
              ],
            },
          }));
        }),
      );
      final specialReply = await specialClient.answer(
        apiKey: 'test-key',
        messages: _worksheet(),
      );
      expect(specialReply.answers.single.molecules, hasLength(3));
      expect(specialReply.answers.single.blankNotes, isEmpty);
    },
  );
}

const _fixtureQuestion = {
  'label': '第1题',
  'markdown': '含有引号 " 与大括号 } 的解析。',
  'synthesis': true,
  'source_start': 'C=C',
  'source_target': 'CCO',
  'route': {
    'start': {'name': '示例起始物', 'smiles': 'C=C'},
    'steps': [
      {
        'reaction': '示意转化',
        'product': {'name': '示例产物', 'smiles': 'CCO'},
      },
    ],
  },
};

const _oneQuestionScanEntry =
    '{"label":"第1题","synthesis":true,"start_required":true,"start_smiles":"C=C","targets":[{"smiles":"CCO"}]}';
const _oneQuestionScan = '{"questions":[$_oneQuestionScanEntry]}';

Map<String, Object?> _question(
  String label,
  String? start,
  List<String?> targets,
) => {
  'label': label,
  'synthesis': true,
  'start_required': start != null,
  'start_smiles': start,
  'targets': [
    for (final target in targets) {'smiles': target},
  ],
};

Map<String, Object?> _routeAnswer(
  String label,
  String start,
  String end, {
  String? id,
  String? sourceStart,
  String? sourceTarget,
}) => {
  'label': label,
  'synthesis': true,
  'question_id': ?id,
  'source_start': sourceStart ?? start,
  'source_target': sourceTarget ?? end,
  'route': {
    'start': {'name': '起始物', 'smiles': start},
    'steps': [
      {
        'reaction': '示意转化',
        'product': {'name': '产物', 'smiles': end},
      },
    ],
  },
};

List<ChatMessage> _worksheet() => [
  ChatMessage(
    ChatRole.user,
    '答这张题图',
    attachments: [
      ChatAttachment(
        name: '题图.jpg',
        fileId: 'file-api-fixture',
        isImage: true,
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      ),
    ],
  ),
];

List<int> _event(String delta, {String? reason}) => utf8.encode(
  'data: ${jsonEncode({
    'choices': [
      {
        'delta': {'content': delta},
        'finish_reason': reason,
      },
    ],
  })}\n\n',
);

Future<ChatMessage> _answer(http.Response Function(http.Request) respond) =>
    DeepSeekClient(
      createClient: () => MockClient((request) async => respond(request)),
    ).answer(
      apiKey: 'test-key',
      messages: const [ChatMessage(ChatRole.user, '有机化学题')],
    );

http.Response _reply(String content, {String reason = 'stop'}) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': content},
        'finish_reason': reason,
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
