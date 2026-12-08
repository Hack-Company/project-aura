/// Removes personal identifiers before any text reaches the cloud.
/// Runs on device. Conservative by design: better to lose detail than data.
library;

class Redactor {
  const Redactor();

  static final _patterns = <(RegExp, String)>[
    (RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+'), '[email]'),
    (RegExp(r'\b[A-Z]{2}\d{2}[A-Z0-9]{11,30}\b'), '[iban]'),
    (RegExp(r'\b(?:\d[ -]?){13,19}\b'), '[carta]'),
    (RegExp(r'(?:\+\d{1,3}[ .]?)?\b\d{3}[ .]?\d{3,4}[ .]?\d{3,4}\b'),
        '[telefono]'),
    (RegExp(r'\b[A-Z]{6}\d{2}[A-Z]\d{2}[A-Z]\d{3}[A-Z]\b'), '[codice fiscale]'),
  ];

  String redact(String input) {
    var out = input;
    for (final (pattern, label) in _patterns) {
      out = out.replaceAll(pattern, label);
    }
    return out;
  }
}
