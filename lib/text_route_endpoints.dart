import 'compound_names.dart';
import 'worksheet_correction.dart';

typedef TextRouteEndpoints = ({
  List<String> starts,
  String? target,
  bool targetUnresolved,
  String? targetLabel,
});

// Only read structures supplied in an explicit synthesis request. In
// particular, a compound mentioned in a condition is not a route endpoint.
final _request = RegExp(
  r'^(?:\s*(?:请|帮我|如何|怎么|怎样|设计|给出|需要))*(?:\s*一条)?\s*'
  r'(?:(?:从|由|以|用|将|把)\s*(?<start>.+?)\s*'
  r'(?:出发|(?:为|作为)(?:主要|起始)?原料)?\s*)?'
  r'(?:分别\s*)?(?:合成|制备|制取|得到|转化为|到|→|->)\s*(?<target>.+)$',
);
final _bareRequest = RegExp(
  r'^(?<start>.+?)\s*(?:分别\s*)?(?:合成|制备|制取|转化为|到|→|->)\s*(?<target>.+)$',
);
final _clauseBreak = RegExp(r'[。！？!?；;\n]|[，,](?![0-9])');
final _endpointLabel = RegExp(
  r'^(?<confirmed>已确认\s*)?(?<role>起始物|起始原料|原料|目标产物|目标结构|目标)'
  r'(?:\s*[0-9０-９一二三四五六七八九十]+)?'
  r'(?<smiles>\s*SMILES)?\s*(?:[:：]|是|为)\s*(?<value>.+)$',
  caseSensitive: false,
);
final _routeSuffix = RegExp(r'\s*(?:的?(?:合成|反应)?(?:路线|步骤|方法|方案)|怎么做)$');
final _smilesToken = RegExp(
  r'^(?:\[[^\[\]\s]+\]|Cl|Br|[BCNOPSFIbcnops]|[%0-9()=#+@./\\-])+$',
);
final _labeledSmiles = RegExp(
  r'(?:^|\s)SMILES\s*[:：]?\s*(\S+)$',
  caseSensitive: false,
);
final _namedSmiles = RegExp(r'[\s（(]([A-Za-z0-9\[\]\x60].*)$');
final _betweenEndpoints = RegExp(
  r'(出发|(?:为|作为)(?:主要|起始)?原料)\s*[，,]\s*(?=(?:分别\s*)?(?:合成|制备|制取|得到|转化为))',
);
final _synthesis = RegExp(r'合成|制备|制取|路线|转化');
final _compoundName = RegExp(
  r'^(?!(?:任意|任何|几种|多种|[一二两三](?:种|个)|某|相应|不同|目标|未知|各类))'
  r'[\u4e00-\u9fffa-z0-9,()（）\-′\x27]{1,60}'
  r'(?:醇|醛|酮|酸|酯|醚|烷|烯|炔|苯|酚|胺|肼|酰胺|酰卤|腈|脲|盐|化物|吡啶|呋喃|吡咯)$',
);
final _compoundSeparator = RegExp(r'以及|[、与和及＋]');

List<TextRouteEndpoints> readTextRouteEndpoints(String text) {
  final labeledStarts = <String>[];
  final labeledTargets = <(String?, String)>[];
  final requests = <TextRouteEndpoints>[];
  var explicitEndpoint = false;
  final normalized = text.replaceAllMapped(
    _betweenEndpoints,
    (match) => '${match[1]} ',
  );
  for (final raw in normalized.split(_clauseBreak)) {
    final clause = raw.trim();
    final label = _endpointLabel.firstMatch(clause);
    if (label != null) {
      final name = label.namedGroup('value')!;
      final isTarget = label.namedGroup('role')!.startsWith('目标');
      explicitEndpoint |=
          label.namedGroup('confirmed') != null &&
          label.namedGroup('smiles') != null;
      if (isTarget) {
        labeledTargets.addAll(
          _readTargets(
            name,
          ).where((item) => item.$1 != null || _looksLikeCompoundName(item.$2)),
        );
      } else {
        labeledStarts.addAll(_readStarts(name));
      }
      continue;
    }
    final request = _request.firstMatch(clause);
    final match = request ?? _bareRequest.firstMatch(clause);
    if (match == null) continue;
    final source = match.namedGroup('start');
    final starts = source == null ? const <String>[] : _readStarts(source);
    if (request == null && starts.isEmpty) continue;
    final rawTarget = match
        .namedGroup('target')!
        .replaceFirst(RegExp(r'^\s*分别\s*'), '');
    for (final (resolved, name) in _readTargets(rawTarget)) {
      final unresolved = resolved == null && _looksLikeCompoundName(name);
      if (resolved != null ||
          unresolved ||
          (starts.isNotEmpty && request != null)) {
        requests.add((
          starts: starts,
          target: resolved,
          targetUnresolved: unresolved,
          targetLabel: resolved != null || unresolved ? name : null,
        ));
      }
    }
  }
  if (explicitEndpoint ||
      (labeledStarts.isNotEmpty && labeledTargets.isNotEmpty) ||
      _synthesis.hasMatch(text)) {
    if (labeledTargets.isEmpty && labeledStarts.isNotEmpty) {
      requests.add((
        starts: labeledStarts,
        target: null,
        targetUnresolved: false,
        targetLabel: null,
      ));
    }
    for (final (target, label) in labeledTargets) {
      requests.add((
        starts: labeledStarts,
        target: target,
        targetUnresolved: target == null,
        targetLabel: label,
      ));
    }
  }
  final endpoints = [
    for (final endpoint in requests)
      if (endpoint.starts.isEmpty && labeledStarts.isNotEmpty)
        (
          starts: labeledStarts,
          target: endpoint.target,
          targetUnresolved: endpoint.targetUnresolved,
          targetLabel: endpoint.targetLabel,
        )
      else
        endpoint,
  ];
  String? unresolvedName(TextRouteEndpoints endpoint) =>
      endpoint.targetUnresolved
      ? normalizeCompoundName(endpoint.targetLabel!)
      : null;
  final withStarts = {
    for (final endpoint in endpoints)
      if (endpoint.starts.isNotEmpty && endpoint.targetLabel != null)
        (endpoint.target, unresolvedName(endpoint)),
  };
  final seen = <(String, String?, String?)>{};
  return [
    for (final endpoint in endpoints)
      if ((endpoint.starts.isNotEmpty ||
              !withStarts.contains((
                endpoint.target,
                unresolvedName(endpoint),
              ))) &&
          seen.add((
            (endpoint.starts.toList()..sort()).join(' '),
            endpoint.target,
            unresolvedName(endpoint),
          )))
        endpoint,
  ];
}

Iterable<(String?, String)> _readTargets(String text) sync* {
  if (_readCompound(text) case final target?) {
    yield (target, _compoundText(text));
  } else {
    for (final name in text.split(_compoundSeparator)) {
      yield (_readCompound(name), _compoundText(name));
    }
  }
}

List<String> _readStarts(String source) {
  final whole = _readCompound(source);
  if (whole != null) return [whole];
  final parts = source.split(_compoundSeparator);
  final identified = parts.map(_readCompound).nonNulls.toList();
  return identified.length == parts.length ? identified : const [];
}

String? _readCompound(String input) {
  final value = _compoundText(input);
  final named = knownCompounds[normalizeCompoundName(value)];
  if (named != null) return named;
  final marked = _labeledSmiles.firstMatch(value);
  if (marked != null) return _readSmiles(marked[1]!);
  final direct = _readSmiles(value);
  if (direct != null) return direct;
  final inline = _namedSmiles.firstMatch(value);
  if (inline == null) return null;
  final separator = value[inline.start];
  var candidate = inline[1]!;
  if (separator == '(' || separator == '（') {
    final close = separator == '(' ? ')' : '）';
    if (!candidate.endsWith(close)) return null;
    candidate = candidate.substring(0, candidate.length - 1);
  }
  return _readSmiles(candidate);
}

String _compoundText(String input) =>
    input.trim().replaceFirst(_routeSuffix, '').trim();

bool _looksLikeCompoundName(String input) =>
    _compoundName.hasMatch(normalizeCompoundName(_compoundText(input)));

String? _readSmiles(String input) {
  final value = input.trim().replaceAll(RegExp(r'^`|`$'), '');
  final smiles = WorksheetCorrection.readSmiles(value);
  return smiles != null && _smilesToken.hasMatch(smiles) ? smiles : null;
}
