import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';

class MotionZoom extends StatefulWidget {
  const MotionZoom({
    super.key,
    this.transformationController,
    required this.maxScale,
    required this.child,
  });

  final TransformationController? transformationController;
  final double maxScale;
  final Widget child;

  @override
  State<MotionZoom> createState() => _MotionZoomState();
}

class _MotionZoomState extends State<MotionZoom> {
  TransformationController? _internalController;

  @override
  Widget build(BuildContext context) {
    final reduced = HexaMotion.reduced(context);
    return TickerMode(
      enabled: !reduced,
      child: InteractiveViewer(
        // Stop any existing inertia while retaining the image's transform.
        key: ValueKey(reduced),
        transformationController:
            widget.transformationController ??
            (_internalController ??= TransformationController()),
        maxScale: widget.maxScale,
        interactionEndFrictionCoefficient: 0.000002,
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }
}
