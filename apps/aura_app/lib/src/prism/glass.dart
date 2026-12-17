import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'look_palette.dart';

/// Real frosted glass is on while the scene keeps its frame budget; the
/// stage turns it off on hardware that cannot afford the extra blur (the
/// panels then keep the tinted look, without blur).
final glassBlur = ValueNotifier<bool>(true);

/// Aura's glass: the scene behind is blurred and a little more saturated,
/// a cool tint fades from the top, a thin light catches the upper edge and
/// a soft sheen crosses the corner. All panels share one backdrop pass
/// ([BackdropGroup] on the home page), so ten panels cost about one.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.palette,
    required this.child,
    this.radius = 20,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.width,
    this.height,
  });

  final LookPalette palette;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double? width, height;

  static final _filter = ui.ImageFilter.compose(
    outer: const ColorFilter.matrix(_saturate),
    inner: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
  );

  // Saturation 1.35: colours behind the glass stay alive instead of grey.
  static const _saturate = <double>[
    1.2445, -0.2145, -0.0300, 0, 0, //
    -0.0745, 1.1155, -0.0410, 0, 0,
    -0.0745, -0.2145, 1.2890, 0, 0,
    0, 0, 0, 1, 0,
  ];

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final contrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final body = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: contrast
              ? const [Color(0xF0000000), Color(0xF0000000)]
              // Clear glass: a light frost at the top, little tint, so the
              // scene shows through.
              : [
                  Color.alphaBlend(
                    const Color(0x26FFFFFF),
                    palette.panel.withValues(alpha: palette.panel.a * 0.6),
                  ),
                  palette.panel.withValues(alpha: palette.panel.a * 0.4),
                ],
        ),
      ),
      child: CustomPaint(
        foregroundPainter: _GlassEdge(radius, palette.edge, contrast),
        child: Padding(padding: padding, child: child),
      ),
    );
    return Container(
      width: width,
      height: height,
      margin: margin,
      child: ValueListenableBuilder<bool>(
        valueListenable: glassBlur,
        builder: (context, blur, _) => ClipRRect(
          borderRadius: r,
          child: blur && !contrast
              ? (BackdropGroup.of(context) != null
                    ? BackdropFilter.grouped(filter: _filter, child: body)
                    : BackdropFilter(filter: _filter, child: body))
              : body,
        ),
      ),
    );
  }
}

/// The lit rim: bright along the top-left, fading to the tint of the look
/// at the bottom-right, plus a faint diagonal sheen.
class _GlassEdge extends CustomPainter {
  _GlassEdge(this.radius, this.edge, this.contrast);
  final double radius;
  final Color edge;
  final bool contrast;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = contrast ? 1.5 : 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: contrast
              ? const [Colors.white, Colors.white70]
              : [const Color(0xB3FFFFFF), edge, const Color(0x29FFFFFF)],
          stops: contrast ? null : const [0, 0.45, 1],
        ).createShader(rect),
    );
    if (contrast) return;
    canvas.save();
    canvas.clipRRect(rr);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-1, -1),
          end: Alignment(0.2, 0.4),
          colors: [Color(0x24FFFFFF), Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassEdge old) =>
      old.radius != radius || old.edge != edge || old.contrast != contrast;
}
