import 'package:aura_core/aura_core.dart';

void main(List<String> a) {
  for (final s in a) {
    print(const ItalianG2p().toIpa(s));
  }
}
