/// Character-trigram vectors for short Italian phrases: robust to typos,
/// plurals and verb endings, and cheap enough for a phone.
Map<String, double> trigrams(String text) {
  final t =
      ' ${text.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim()} ';
  final v = <String, double>{};
  for (var i = 0; i + 3 <= t.length; i++) {
    final g = t.substring(i, i + 3);
    v[g] = (v[g] ?? 0) + 1;
  }
  return v;
}

/// Cosine similarity of two sparse vectors.
double cosine(Map<String, double> a, Map<String, double> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  var dot = 0.0, na = 0.0, nb = 0.0;
  a.forEach((k, x) {
    na += x * x;
    final y = b[k];
    if (y != null) dot += x * y;
  });
  for (final y in b.values) {
    nb += y * y;
  }
  return dot == 0 ? 0 : dot / (_sqrt(na) * _sqrt(nb));
}

double _sqrt(double x) {
  if (x <= 0) return 0;
  var r = x;
  for (var i = 0; i < 30; i++) {
    r = 0.5 * (r + x / r);
  }
  return r;
}

/// Similarity of two phrases, 0-1.
double similarity(String a, String b) => cosine(trigrams(a), trigrams(b));
