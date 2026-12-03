import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';
import 'motion_zoom.dart';

class MoleculeCanvas extends StatelessWidget {
  const MoleculeCanvas({
    super.key,
    required this.svg,
    required this.label,
    required this.height,
    this.zoomable = true,
  });

  final String svg;
  final String label;
  final double height;
  final bool zoomable;

  static Widget _drawing(String svg, String label) => SvgPicture.string(
    svg,
    semanticsLabel: label,
    errorBuilder: (_, _, _) =>
        const Text('无法显示结构式', style: TextStyle(color: Colors.black)),
  );

  static void openPreview(
    BuildContext context, {
    required String svg,
    required String label,
  }) {
    if (!HexaMotion.canOpenRoute(context)) return;
    Navigator.of(context).push<void>(
      MotionPageRoute<void>(
        reduced: HexaMotion.reduced(context),
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(label)),
          body: SafeArea(
            child: ColoredBox(
              color: Colors.white,
              child: MotionZoom(
                maxScale: 6,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: RepaintBoundary(
                      child: SizedBox.expand(child: _drawing(svg, label)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: _drawing(svg, label),
          ),
          if (zoomable)
            Align(
              alignment: Alignment.bottomRight,
              child: IconButton(
                tooltip: '放大查看 $label',
                onPressed: () => openPreview(context, svg: svg, label: label),
                color: const Color(0xff3157b7),
                icon: const Icon(Icons.zoom_in_outlined),
              ),
            ),
        ],
      ),
    ),
  );
}
