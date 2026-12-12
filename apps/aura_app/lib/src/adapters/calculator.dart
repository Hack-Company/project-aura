/// Exact arithmetic for Aura: small models get sums wrong, a parser never
/// does. Numbers, + - * / ^ %, parentheses and sqrt(); nothing else runs.
library;

import 'dart:math' as math;

import 'package:aura_core/aura_core.dart';

class Calculator {
  static num evaluate(String expression) {
    final p = _Parser(
      expression
          .toLowerCase()
          .replaceAll('×', '*')
          .replaceAll('x', '*')
          .replaceAll('÷', '/')
          .replaceAll(':', '/')
          .replaceAll(',', '.')
          .replaceAll(' ', ''),
    );
    final v = p.sum();
    if (!p.done) throw FormatException('non capisco "$expression"');
    return v;
  }

  /// "391", "3,5", or the error.
  static String spoken(String expression) {
    try {
      final v = evaluate(expression);
      if (v.isNaN || v.isInfinite) return 'non si può calcolare';
      final r = (v * 1e6).round() / 1e6;
      final text = r == r.roundToDouble() ? '${r.round()}' : '$r';
      return text.replaceAll('.', ',');
    } catch (e) {
      return 'non riesco a calcolare "$expression"';
    }
  }

  static AuraTool get tool => FunctionTool(
    name: 'calcola',
    description:
        'Calcola un\'espressione aritmetica esatta (es. "17*23", '
        '"(120-15)/4", "2^10", "sqrt(2)", "15% di 80" come "80*15/100"). '
        'Usalo sempre per i conti, poi di\' il risultato.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'espressione': {'type': 'string'},
      },
      'required': ['espressione'],
    },
    run: (i) async => spoken('${i['espressione'] ?? ''}'),
  );
}

class _Parser {
  _Parser(this.s);
  final String s;
  int i = 0;

  bool get done => i >= s.length;
  String? get _c => done ? null : s[i];

  num sum() {
    var v = product();
    while (_c == '+' || _c == '-') {
      final op = s[i++];
      final r = product();
      v = op == '+' ? v + r : v - r;
    }
    return v;
  }

  num product() {
    var v = power();
    while (_c == '*' || _c == '/' || _c == '%') {
      final op = s[i++];
      final r = power();
      v = op == '*'
          ? v * r
          : op == '/'
          ? v / r
          : v % r;
    }
    return v;
  }

  num power() {
    final b = unary();
    if (_c == '^') {
      i++;
      return math.pow(b, power());
    }
    return b;
  }

  num unary() {
    if (_c == '-') {
      i++;
      return -unary();
    }
    if (_c == '+') {
      i++;
      return unary();
    }
    return atom();
  }

  num atom() {
    if (s.startsWith('sqrt(', i)) {
      i += 4;
      return math.sqrt(atom());
    }
    if (_c == '(') {
      i++;
      final v = sum();
      if (_c != ')') throw const FormatException('parentesi');
      i++;
      return v;
    }
    final m = RegExp(r'\d+(\.\d+)?').matchAsPrefix(s, i);
    if (m == null) throw FormatException('numero atteso in "$s"');
    i = m.end;
    return num.parse(m[0]!);
  }
}
