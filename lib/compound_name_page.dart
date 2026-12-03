import 'package:material_ui/material_ui.dart';

import 'compound_names.dart';
import 'hexa_motion.dart';
import 'molecule_canvas.dart';
import 'molecule_renderer.dart';

typedef NamedCompound = ({String? smiles, String? description});

const _choices = <String, List<String>>{
  '丙醇': ['1-丙醇', '2-丙醇'],
  '二甲苯': ['邻二甲苯', '间二甲苯', '对二甲苯'],
  '2-丁烯': ['顺式-2-丁烯', '反式-2-丁烯'],
  '3-羟基丁酸': ['(R)-3-羟基丁酸', '(S)-3-羟基丁酸'],
};

class CompoundNamePage extends StatefulWidget {
  const CompoundNamePage({
    super.key,
    required this.scope,
    required this.confirmLabel,
    required this.draw,
    this.initial,
  });

  final String scope;
  final String confirmLabel;
  final DrawMolecules draw;
  final String? initial;

  @override
  State<CompoundNamePage> createState() => _CompoundNamePageState();
}

class _CompoundNamePageState extends State<CompoundNamePage> {
  late final _input = TextEditingController(text: widget.initial);
  int _revision = 0;
  bool _loading = false;
  String? _message;
  List<String> _options = const [];
  String? _smiles;
  MoleculeDrawing? _drawing;

  void _reset() {
    _revision++;
    _loading = false;
    _message = null;
    _options = const [];
    _smiles = null;
    _drawing = null;
  }

  Future<void> _lookup() async {
    final text = _input.text.trim();
    if (text.isEmpty || _loading) return;
    FocusScope.of(context).unfocus();
    final key = normalizeCompoundName(text);
    final smiles = knownCompounds[key];
    setState(() {
      _reset();
      if (smiles != null) {
        _loading = true;
      } else if (_choices[key] case final options?) {
        _options = options;
        _message = '这个名称对应多个结构，请按原题补全位次或构型。';
      } else {
        _message = '本机词表未能确定结构，可尝试补全名称。';
      }
    });
    if (smiles == null) return;
    final revision = _revision;
    MoleculeDrawing? drawing;
    try {
      drawing = (await widget.draw([smiles], annotate: false)).single;
    } catch (_) {
      // Confirmation remains disabled if the candidate cannot be redrawn.
    }
    if (!mounted || revision != _revision) return;
    setState(() {
      _loading = false;
      _drawing = drawing;
      if (drawing == null) {
        _message = '暂时无法校验和绘制这个结构。';
      } else if (drawing.stereoNotes.isNotEmpty) {
        _message = '请按原题补充立体构型。';
      } else {
        _smiles = smiles;
      }
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = _input.text.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('输入物质名称')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.all(20),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Text(widget.scope, style: theme.textTheme.titleSmall),
                const SizedBox(height: 12),
                TextField(
                  controller: _input,
                  maxLength: 240,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '物质名称或描述',
                    hintText: '例如 乙醇、1-丙醇',
                  ),
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(_reset),
                  onSubmitted: (_) => _lookup(),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: _loading || description.isEmpty ? null : _lookup,
                    child: Text(_loading ? '正在校验…' : '查找结构'),
                  ),
                ),
                MotionSize(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_message case final message?)
                        Semantics(liveRegion: true, child: Text(message)),
                      if (_options.isNotEmpty)
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final option in _options)
                              OutlinedButton(
                                onPressed: () {
                                  _input.text = option;
                                  _lookup();
                                },
                                child: Text(option),
                              ),
                          ],
                        ),
                      if (_drawing case final drawing?) ...[
                        const SizedBox(height: 12),
                        Text(
                          '候选结构 · $description',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        MoleculeCanvas(
                          svg: drawing.svg,
                          height: 160,
                          label: '名称对应的候选结构',
                        ),
                        ...drawing.stereoNotes.map(Text.new),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _smiles == null
                      ? null
                      : () => Navigator.pop<NamedCompound>(context, (
                          smiles: _smiles,
                          description: description,
                        )),
                  child: Text(widget.confirmLabel),
                ),
                if (_smiles == null && description.isNotEmpty && !_loading) ...[
                  const SizedBox(height: 20),
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  Text(
                    '可以先为本题保存这段文字，确认结构后才能重算。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => Navigator.pop<NamedCompound>(context, (
                        smiles: null,
                        description: description,
                      )),
                      child: const Text('仅保存文字备注'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
