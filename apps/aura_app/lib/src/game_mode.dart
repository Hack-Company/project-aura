import 'package:flutter/foundation.dart';

/// Game mode: the graphics card is the game's. The local brain loads on
/// the processor, animations stand still, Aura speaks only if it matters.
final gameMode = ValueNotifier<bool>(false);
