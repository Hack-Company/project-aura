import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

/// The accessibility choices of the settings, applied to the whole app as
/// soon as they change: larger text, less motion, stronger contrast.
final accessibility = ValueNotifier<AuraSettings>(const AuraSettings());

/// Wraps the app's pages with the chosen accessibility.
Widget withAccessibility(BuildContext context, Widget? child) {
  final s = accessibility.value;
  final mq = MediaQuery.of(context);
  return MediaQuery(
    data: mq.copyWith(
      textScaler: s.largeText
          ? TextScaler.linear(mq.textScaler.scale(1) * 1.3)
          : mq.textScaler,
      disableAnimations: s.reduceMotion || mq.disableAnimations,
      highContrast: s.highContrast || mq.highContrast,
    ),
    child: child ?? const SizedBox.shrink(),
  );
}

/// The app's theme, with stronger colors when high contrast is on.
ThemeData auraTheme({bool highContrast = false}) {
  final base = ThemeData(
    brightness: Brightness.dark,
    colorSchemeSeed: const Color(0xFF4FD8FF),
    scaffoldBackgroundColor: highContrast
        ? Colors.black
        : const Color(0xFF070A14),
  );
  if (!highContrast) return base;
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      onSurface: Colors.white,
      onSurfaceVariant: Colors.white,
      outline: Colors.white70,
      primary: const Color(0xFF7FE8FF),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: Colors.white,
      displayColor: Colors.white,
    ),
    dividerColor: Colors.white70,
  );
}
