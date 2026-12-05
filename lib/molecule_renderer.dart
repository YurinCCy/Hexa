import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

typedef DrawMolecules = Future<List<MoleculeDrawing?>> Function(
  List<String?> smiles, {
  required bool annotate,
});

typedef StructureFacts = ({
  int aromaticRings,
  int bromine,
  int chlorine,
  int carbonCount,
  int? ketoneBranchDistance,
  int? singleRingSize,
  bool acyclicHydrocarbon,
  bool complexRings,
  int stereoCenters,
  List<String> stereo,
});
typedef InspectStructure = Future<StructureFacts?> Function(String smiles);
typedef CheckRouteStructures = Future<List<bool?>> Function(
  List<(String, String, String)> steps,
);
typedef CheckRouteMolecules = Future<List<RouteMoleculeIssue?>> Function(
  List<String?> smiles,
);
typedef AlignAbsoluteStereo = Future<String?> Function(
  String smiles,
  String configuration,
);

enum RouteMoleculeIssue {
  missing('缺少 SMILES'),
  syntax('SMILES 格式有误'),
  valence('结构的价态或电荷未通过校验'),
  unsupported('本机无法校验这个结构'),
  rendering('结构已读取，绘图失败');

  const RouteMoleculeIssue(this.label);

  final String label;

  static RouteMoleculeIssue? fromJson(Object? value) =>
      value is String ? values.asNameMap()[value] : null;
}

class MoleculeDrawing {
  const MoleculeDrawing(
    this.svg, [
    this.groups = const [],
    this.stereochemistryUnspecified = false,
    this.doubleBondStereoUnspecified = false,
    this.grignardSchematic = false,
  ]) : issue = null;

  const MoleculeDrawing._failed(this.issue)
    : svg = '',
      groups = const [],
      stereochemistryUnspecified = false,
      doubleBondStereoUnspecified = false,
      grignardSchematic = false;

  static const unspecifiedStereoLabel = '立体构型未指定';

  final String svg;
  final List<FunctionalGroup> groups;
  final bool stereochemistryUnspecified;
  final bool doubleBondStereoUnspecified;
  final bool grignardSchematic;
  final RouteMoleculeIssue? issue;

  List<String> get stereoNotes => [
    if (stereochemistryUnspecified) unspecifiedStereoLabel,
    if (doubleBondStereoUnspecified) '双键的 E/Z 构型未指定',
  ];

  static MoleculeDrawing? parse(Object? value) {
    if (value is! Map) return null;
    if (RouteMoleculeIssue.fromJson(value['issue']) case final issue?) {
      return MoleculeDrawing._failed(issue);
    }
    if (value['svg'] is! String) return null;
    final groups = <FunctionalGroup>[];
    if (value['groups'] case final List rawGroups) {
      for (final group in rawGroups) {
        if (group case {
          'label': final String name,
          'color': final String color,
        }) {
          final rgb = int.tryParse(color.replaceFirst('#', ''), radix: 16);
          if (rgb != null && rgb >= 0 && rgb <= 0xffffff) {
            groups.add(FunctionalGroup(name, rgb | 0xff000000));
          }
        }
      }
    }
    return MoleculeDrawing(
      value['svg'] as String,
      groups,
      value['stereochemistryUnspecified'] == true,
      value['doubleBondStereoUnspecified'] == true,
      value['grignardSchematic'] == true,
    );
  }
}

class FunctionalGroup {
  const FunctionalGroup(this.name, this.color);

  final String name;
  final int color;
}

class MoleculeRenderer {
  static const _asset = 'assets/chemistry/index.html';
  Future<WebViewController>? _loading;

  Future<List<MoleculeDrawing?>> draw(
    List<String?> smiles, {
    required bool annotate,
  }) => _draw(smiles, annotate: annotate, routeSchematic: false);

  Future<List<MoleculeDrawing?>> drawRoute(
    List<String?> smiles, {
    required bool annotate,
  }) => _draw(smiles, annotate: annotate, routeSchematic: true);

  Future<List<MoleculeDrawing?>> _draw(
    List<String?> smiles, {
    required bool annotate,
    required bool routeSchematic,
  }) async {
    final results = await _invoke(
      'hexaDrawMolecules(${jsonEncode(smiles)}, $annotate, $routeSchematic, $routeSchematic)',
      smiles.length,
    );
    return results.map(MoleculeDrawing.parse).toList();
  }

  Future<List<String?>> identify(List<String> smiles) async {
    final results = await _invoke(
      'hexaMoleculeIds(${jsonEncode(smiles)})',
      smiles.length,
    );
    return [for (final result in results) result is String ? result : null];
  }

  Future<List<RouteMoleculeIssue?>> checkRouteMolecules(
    List<String?> smiles,
  ) async {
    final results = await _invoke(
      'hexaRouteMoleculeIssues(${jsonEncode(smiles)})',
      smiles.length,
    );
    return [
      for (final result in results)
        if (result == null)
          null
        else
          RouteMoleculeIssue.fromJson(result) ?? RouteMoleculeIssue.unsupported,
    ];
  }

  Future<List<bool?>> checkRouteStructures(
    List<(String, String, String)> steps,
  ) async {
    final input = [
      for (final (kind, source, target) in steps) [kind, source, target],
    ];
    final results = await _invoke(
      'hexaRouteStepChecks(${jsonEncode(input)})',
      steps.length,
    );
    return [for (final result in results) result is bool ? result : null];
  }

  Future<StructureFacts?> inspect(String smiles) async {
    final results = await _invoke(
      'hexaMoleculeFacts(${jsonEncode(smiles)})',
      1,
    );
    return readStructureFacts(results.single);
  }

  static StructureFacts? readStructureFacts(Object? value) => switch (value) {
    {
      'aromaticRings': final int aromaticRings,
      'bromine': final int bromine,
      'chlorine': final int chlorine,
      'carbonCount': final int carbonCount,
      'ketoneBranchDistance': final int? ketoneBranchDistance,
      'singleRingSize': final int? singleRingSize,
      'acyclicHydrocarbon': final bool acyclicHydrocarbon,
      'complexRings': final bool complexRings,
      'stereoCenters': final int stereoCenters,
      'stereo': final List stereo,
    } =>
      (
        aromaticRings: aromaticRings,
        bromine: bromine,
        chlorine: chlorine,
        carbonCount: carbonCount,
        ketoneBranchDistance: ketoneBranchDistance,
        singleRingSize: singleRingSize,
        acyclicHydrocarbon: acyclicHydrocarbon,
        complexRings: complexRings,
        stereoCenters: stereoCenters,
        stereo: stereo.whereType<String>().toList(),
      ),
    _ => null,
  };

  Future<String?> alignAbsoluteStereo(
    String smiles,
    String configuration,
  ) async {
    final results = await _invoke(
      'hexaAlignAbsoluteStereo(${jsonEncode(smiles)}, ${jsonEncode(configuration)})',
      1,
    );
    return results.single is String ? results.single as String : null;
  }

  Future<List<dynamic>> _invoke(String expression, int count) async {
    final loading = _loading ??= _load();
    try {
      final controller = await loading;
      final result = await controller
          .runJavaScriptReturningResult(expression)
          .timeout(const Duration(seconds: 10));
      Object? decoded = jsonDecode(result as String);
      // Android and WKWebView can return different levels of string encoding.
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is! List || decoded.length != count) {
        throw const FormatException('Invalid molecule render result');
      }
      return decoded;
    } catch (_) {
      if (identical(_loading, loading)) _loading = null;
      rethrow;
    }
  }

  Future<WebViewController> _load() async {
    final controller = WebViewController();
    final ready = Completer<void>();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          final url = Uri.tryParse(request.url);
          return url?.scheme == 'file' && url!.path.endsWith('/$_asset')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
        onPageFinished: (_) {
          if (!ready.isCompleted) ready.complete();
        },
      ),
    );
    await controller.loadFlutterAsset(_asset);
    await ready.future.timeout(const Duration(seconds: 10));
    return controller;
  }
}
