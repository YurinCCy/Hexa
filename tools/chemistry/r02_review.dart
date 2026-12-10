import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:hexa/deepseek.dart' show QuestionAnswer;

typedef R02Candidate = ({String stage, String content});

const _verdicts = {
  'correct': '严格正确',
  'false_acceptance': '错误放行',
  'false_rejection': '误拒绝',
  'pending': '待核对',
  'missing': '缺答',
  'not_run': '未运行',
  'unreviewed': '未判分',
};

final _labelPattern = RegExp(r'^(?:[一二三四五六七八九十]{1,3}、)?[0-9]{1,3}$');

String _labelKey(String label) => label
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAllMapped(
      RegExp('[０-９]'),
      (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceFirstMapped(RegExp(r'^第([0-9]+)(?:小?题|问)$'), (match) => match[1]!)
    .replaceAll(RegExp(r'[.．]'), '、');

List<String>? r02ReviewLabels(Object? input) {
  if (input is! List || input.isEmpty || input.length > 22) return null;
  final labels = input.whereType<String>().map(_labelKey).toList();
  if (labels.length != input.length ||
      labels.toSet().length != labels.length ||
      !labels.every(_labelPattern.hasMatch)) {
    return null;
  }
  return labels;
}

/// Serves the current batch in memory and returns fixed verdict codes.
Future<List<Map<String, String>>?> reviewR02Batch({
  required List<String> labels,
  required List<R02Candidate> candidates,
  required List<QuestionAnswer> answers,
  required void Function(Uri) onReady,
  Duration timeout = const Duration(minutes: 10),
}) async {
  final page = _reviewPage(labels, candidates, answers);
  final random = Random.secure();
  final token = base64UrlEncode(List.generate(18, (_) => random.nextInt(256)));
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final address = Uri.http('127.0.0.1:${server.port}', '/$token');
  final done = Completer<List<Map<String, String>>?>();
  var submitted = false;
  server.listen((request) async {
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; "
            "frame-ancestors 'none'; base-uri 'none'",
      );
    response.headers.contentType = ContentType.html;
    if (request.headers.value(HttpHeaders.hostHeader) != address.authority ||
        request.uri.path != address.path ||
        request.uri.hasQuery) {
      response.statusCode = HttpStatus.notFound;
    } else if (submitted) {
      response.statusCode = HttpStatus.gone;
    } else if (request.method == 'GET') {
      response.write(page);
    } else if (request.method != 'POST') {
      response.statusCode = HttpStatus.methodNotAllowed;
    } else {
      final grades = await _readGrades(request, labels);
      if (grades == null) {
        response.statusCode = HttpStatus.badRequest;
        response.write('判分无效，请返回阅卷页重试。');
      } else if (submitted || done.isCompleted) {
        response.statusCode = HttpStatus.gone;
      } else {
        submitted = true;
        response.write('已提交脱敏判分，可以关闭此页。');
        try {
          await response.close();
        } finally {
          if (!done.isCompleted) done.complete(grades);
        }
        return;
      }
    }
    await response.close();
  });
  try {
    onReady(address);
    return await done.future.timeout(timeout, onTimeout: () => null);
  } finally {
    await server.close(force: true);
  }
}

Future<List<Map<String, String>>?> _readGrades(
  HttpRequest request,
  List<String> labels,
) async {
  if (request.contentLength < 1 ||
      request.contentLength > 4096 ||
      request.headers.contentType?.mimeType !=
          'application/x-www-form-urlencoded') {
    return null;
  }
  try {
    final body = await utf8.decoder.bind(request).join();
    final fields = Uri(query: body).queryParametersAll;
    if (fields.length != labels.length) return null;
    final grades = <Map<String, String>>[];
    for (final (index, label) in labels.indexed) {
      final verdict = fields['q$index']?.singleOrNull;
      if (verdict == null || !_verdicts.containsKey(verdict)) return null;
      grades.add({'label': label, 'verdict': verdict});
    }
    return grades;
  } on FormatException {
    return null;
  }
}

String _reviewPage(
  List<String> labels,
  List<R02Candidate> candidates,
  List<QuestionAnswer> answers,
) {
  final sections = {for (final label in labels) label: <String>[]};
  final unassigned = <String>[];
  const pretty = JsonEncoder.withIndent('  ');
  for (final candidate in candidates) {
    final stage = candidate.stage == 'answer' ? '首轮' : '重试';
    final sectionsForReply = _candidateAnswers(candidate.content);
    if (sectionsForReply == null) {
      unassigned.add('$stage\n${candidate.content}');
      continue;
    }
    for (final section in sectionsForReply) {
      final label = section is Map ? section['label'] : null;
      final target = label is String ? sections[_labelKey(label)] : null;
      (target ?? unassigned).add('$stage\n${pretty.convert(section)}');
    }
  }
  final finalByLabel = {for (final label in labels) label: <String>[]};
  for (final answer in answers) {
    finalByLabel[_labelKey(answer.label)]?.add(
      pretty.convert(answer.toJson(includeReviewCandidates: false)),
    );
  }
  const escape = HtmlEscape();
  String panel(String value) => '<pre>${escape.convert(value)}</pre>';
  return '''
<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>R02 本地阅卷</title>
<style>
  body { max-width: 1100px; margin: 2rem auto; padding: 0 1rem; font: 1rem/1.5 system-ui; color-scheme: light dark; }
  fieldset { margin: 1rem 0; min-width: 0; }
  .comparison { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 22rem), 1fr)); gap: 1rem; }
  pre { white-space: pre-wrap; overflow-wrap: anywhere; font: inherit; }
  select, button { font: inherit; margin: .25rem; }
</style>
<h1>R02 本地阅卷</h1>
<p>逐题比较模型候选与客户端最终展示，再选择判分。判分记录仅含题号和结果。</p>
<form method="post" autocomplete="off">
${labels.indexed.map((entry) {
    final (index, label) = entry;
    final proposed = sections[label]!;
    final displayed = finalByLabel[label]!;
    return '''
<fieldset>
  <legend>第 ${escape.convert(label)} 题</legend>
  <div class="comparison">
    <section><h2>模型候选</h2>
      ${proposed.isEmpty ? '<p>未捕获该题候选。</p>' : proposed.map(panel).join()}
    </section>
    <section><h2>最终展示</h2>
      ${displayed.isEmpty ? panel('该题无最终展示条目。') : displayed.map(panel).join()}
    </section>
  </div>
  <label>判分 <select name="q$index" required>
    <option value="">请选择</option>
    ${_verdicts.entries.map((verdict) => '<option value="${verdict.key}">${verdict.value}</option>').join()}
  </select></label>
</fieldset>''';
  }).join()}
${unassigned.isEmpty ? '' : '<details><summary>未能对应到阅卷题号的候选</summary>${unassigned.map(panel).join()}</details>'}
<button type="submit">保存脱敏判分</button>
</form>
</html>
''';
}

List? _candidateAnswers(String content) {
  final start = content.indexOf('{');
  final end = content.lastIndexOf('}');
  if (start < 0 || end < start) return null;
  try {
    final batch = jsonDecode(content.substring(start, end + 1));
    return batch is Map && batch['answers'] is List
        ? batch['answers'] as List
        : null;
  } on FormatException {
    return null;
  }
}
