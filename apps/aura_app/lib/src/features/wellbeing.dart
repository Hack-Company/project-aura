/// Wellbeing at the PC: rest for the eyes, water, posture, and how long
/// the screen has been on today. Nudges come only while the user is
/// actually at the PC, never during a game, a focus session or a call.
library;

import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';

class WellbeingSettings {
  const WellbeingSettings({
    this.eyes = true,
    this.eyesEvery = 40,
    this.water = true,
    this.waterEvery = 75,
    this.posture = true,
    this.postureEvery = 50,
    this.glassesGoal = 8,
  });

  final bool eyes, water, posture;

  /// Minutes of PC use between two nudges.
  final int eyesEvery, waterEvery, postureEvery;
  final int glassesGoal;

  WellbeingSettings copyWith({
    bool? eyes,
    int? eyesEvery,
    bool? water,
    int? waterEvery,
    bool? posture,
    int? postureEvery,
    int? glassesGoal,
  }) => WellbeingSettings(
    eyes: eyes ?? this.eyes,
    eyesEvery: eyesEvery ?? this.eyesEvery,
    water: water ?? this.water,
    waterEvery: waterEvery ?? this.waterEvery,
    posture: posture ?? this.posture,
    postureEvery: postureEvery ?? this.postureEvery,
    glassesGoal: glassesGoal ?? this.glassesGoal,
  );

  Map<String, Object?> toJson() => {
    'eyes': eyes,
    'eyesEvery': eyesEvery,
    'water': water,
    'waterEvery': waterEvery,
    'posture': posture,
    'postureEvery': postureEvery,
    'glassesGoal': glassesGoal,
  };

  static WellbeingSettings fromJson(Map<String, Object?> j) {
    const d = WellbeingSettings();
    int n(String k, int def) => (j[k] as num?)?.toInt() ?? def;
    return WellbeingSettings(
      eyes: j['eyes'] as bool? ?? d.eyes,
      eyesEvery: n('eyesEvery', d.eyesEvery),
      water: j['water'] as bool? ?? d.water,
      waterEvery: n('waterEvery', d.waterEvery),
      posture: j['posture'] as bool? ?? d.posture,
      postureEvery: n('postureEvery', d.postureEvery),
      glassesGoal: n('glassesGoal', d.glassesGoal),
    );
  }
}

class Wellbeing {
  Wellbeing(
    this._memory, {
    required this.tell,
    required this.busy,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final MemoryStore _memory;
  final void Function(String text) tell;
  final bool Function() busy;
  final DateTime Function() _now;

  static const _settingsKey = 'wellbeing:settings';

  WellbeingSettings settings = const WellbeingSettings();

  /// Seconds of PC use since each last nudge.
  int _eyes = 0, _water = 0, _posture = 0;
  int _line = 0;

  Future<void> load() async {
    try {
      final raw = await _memory.recall(_settingsKey);
      if (raw != null) {
        settings = WellbeingSettings.fromJson(
          (jsonDecode(raw) as Map).cast<String, Object?>(),
        );
      }
    } catch (_) {}
  }

  Future<void> save(WellbeingSettings s) async {
    settings = s;
    await _memory.remember(_settingsKey, jsonEncode(s.toJson()));
  }

  String _day([DateTime? t]) {
    final d = t ?? _now();
    return '${d.year}-${d.month}-${d.day}';
  }

  Future<int> glasses([DateTime? day]) async =>
      int.tryParse(
        await _memory.recall('wellbeing:water:${_day(day)}') ?? '',
      ) ??
      0;

  Future<int> drink([int n = 1]) async {
    final g = (await glasses() + n).clamp(0, 30);
    await _memory.remember('wellbeing:water:${_day()}', '$g');
    _water = 0;
    return g;
  }

  /// Minutes in front of the PC today.
  Future<int> screenMinutes([DateTime? day]) async =>
      int.tryParse(
        await _memory.recall('wellbeing:screen:${_day(day)}') ?? '',
      ) ??
      0;

  int _pendingSeconds = 0;

  /// Called every [seconds] with how long the user has not touched the PC.
  Future<void> tick({required int idleSeconds, int seconds = 30}) async {
    // Five minutes away is a real break: everything starts again.
    if (idleSeconds >= 300) {
      _eyes = 0;
      _posture = 0;
      return;
    }
    if (idleSeconds >= 60) return;
    _eyes += seconds;
    _water += seconds;
    _posture += seconds;
    _pendingSeconds += seconds;
    if (_pendingSeconds >= 60) {
      final m = await screenMinutes() + _pendingSeconds ~/ 60;
      _pendingSeconds %= 60;
      await _memory.remember('wellbeing:screen:${_day()}', '$m');
    }
    if (busy()) return;
    final s = settings;
    final h = _now().hour;
    if (s.eyes && _eyes >= s.eyesEvery * 60) {
      _eyes = 0;
      tell(_pick(_eyeLines));
    } else if (s.posture && _posture >= s.postureEvery * 60) {
      _posture = 0;
      tell(_pick(_postureLines));
    } else if (s.water &&
        h >= 9 &&
        h < 21 &&
        _water >= s.waterEvery * 60 &&
        await glasses() < s.glassesGoal) {
      _water = 0;
      final g = await glasses();
      tell(
        '${_pick(_waterLines)} Oggi siamo a $g bicchier${g == 1 ? 'e' : 'i'} su ${s.glassesGoal}.',
      );
    }
  }

  String _pick(List<String> l) => l[_line++ % l.length];

  static const _eyeLines = [
    'Occhi: guarda qualcosa di lontano per venti secondi. Lo schermo non scappa.',
    'Pausa per gli occhi. Fuori dalla finestra c\'è un mondo in alta risoluzione.',
    'Venti secondi lontano dallo schermo, e sbatti le palpebre: gli occhi ringraziano.',
  ];
  static const _postureLines = [
    'Schiena dritta, spalle giù. Sì, proprio tu.',
    'Controllo postura: piedi a terra, schermo all\'altezza degli occhi.',
    'Alzati un attimo e sgranchisciti: la sedia sopravvive senza di te.',
  ];
  static const _waterLines = [
    'Un bicchiere d\'acqua?',
    'Promemoria idrico: bevi qualcosa.',
    'L\'acqua non si beve da sola, purtroppo.',
  ];

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'benessere',
      description:
          'Benessere al PC: segna i bicchieri d\'acqua bevuti ("ho bevuto un '
          'bicchiere"), dice quanta acqua e quanto tempo allo schermo oggi, '
          'accende o spegne i promemoria per occhi, acqua e postura.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'bicchieri': {
            'type': 'integer',
            'description': 'bicchieri appena bevuti',
          },
          'promemoria': {
            'type': 'string',
            'enum': ['occhi', 'acqua', 'postura'],
          },
          'attivo': {'type': 'boolean'},
        },
      },
      run: (i) async {
        final out = <String>[];
        final n = (i['bicchieri'] as num?)?.toInt();
        if (n != null && n != 0) out.add('acqua: ${await drink(n)} bicchieri');
        if (i['promemoria'] case final String what) {
          final on = i['attivo'] != false;
          await save(switch (what) {
            'occhi' => settings.copyWith(eyes: on),
            'acqua' => settings.copyWith(water: on),
            _ => settings.copyWith(posture: on),
          });
          out.add('promemoria $what ${on ? 'attivi' : 'spenti'}');
        }
        if (out.isEmpty) {
          final m = await screenMinutes();
          out.add(
            'oggi: ${await glasses()} bicchieri su ${settings.glassesGoal}, '
            '${m ~/ 60} ore e ${m % 60} minuti davanti allo schermo',
          );
        }
        return out.join('; ');
      },
    ),
  ];
}
