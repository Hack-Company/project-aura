import 'package:material_ui/material_ui.dart';

import 'look_palette.dart';

/// A glass panel of the home dashboard: no blur (it would be redone at
/// every frame of the scene behind), just a tinted fill and a lit edge.
/// Marks a fixed-size card (the phone strip): the panels inside fill it.
class PanelFit extends InheritedWidget {
  const PanelFit({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PanelFit>() != null;

  @override
  bool updateShouldNotify(PanelFit oldWidget) => false;
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.palette,
    required this.label,
    required this.child,
  });

  final LookPalette palette;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // In a fixed-size card (the phone strip) the panel fills the card and
    // its content scrolls inside the frame, which then never gets cut.
    if (PanelFit.of(context)) {
      return Container(
        width: double.infinity,
        height: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.edge),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                letterSpacing: 2.5,
                color: Colors.white54,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: SingleChildScrollView(
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontSize: 13),
                  child: child,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.edge),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 3,
              color: Colors.white54,
            ),
          ),
          const SizedBox(height: 10),
          DefaultTextStyle.merge(
            style: const TextStyle(fontSize: 14),
            child: child,
          ),
        ],
      ),
    );
  }
}

class PanelRow extends StatelessWidget {
  const PanelRow(this.left, this.right, {super.key});
  final String left, right;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      // The left label takes at most 60% of the row and the value always
      // ends at the right edge, so numbers line up (a Flexible next to an
      // Expanded left the unused space at the end, a different amount on
      // each row).
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
              child: Text(left, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                right,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PanelBar extends StatelessWidget {
  const PanelBar(this.label, this.value, {super.key, required this.palette});
  final String label;
  final double value;
  final LookPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 6,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0x14FFFFFF)),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value.clamp(0.0, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: palette.gradient),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
