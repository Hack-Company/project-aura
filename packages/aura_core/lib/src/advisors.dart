/// Turn raw device data into meaningful, rate-limited signals.
/// Pure Dart: the platform adapters only fetch data and call these.
library;

import 'models.dart';

class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    this.location,
    this.allDay = false,
  });
  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
  final String? location;
  final bool allDay;
}

/// Announces upcoming events once, and tracks whether the user is in one.
class CalendarAdvisor {
  CalendarAdvisor({this.leadTime = const Duration(minutes: 10)});
  final Duration leadTime;
  final _announced = <String>{};
  bool? _wasOngoing;

  List<ContextSignal> evaluate(List<CalendarEvent> events, DateTime now) {
    final out = <ContextSignal>[];
    final timed = events.where((e) => !e.allDay).toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    final ongoing = timed.any((e) => !now.isBefore(e.start) && now.isBefore(e.end));
    if (ongoing != _wasOngoing) {
      _wasOngoing = ongoing;
      out.add(ContextSignal(
        kind: SignalKind.calendar,
        at: now,
        summary: ongoing ? 'Impegno in corso' : 'Nessun impegno in corso',
        sensitivity: Sensitivity.low,
        data: {'ongoing': ongoing},
      ));
    }

    for (final e in timed) {
      final until = e.start.difference(now);
      if (until.isNegative || until > leadTime || _announced.contains(e.id)) {
        continue;
      }
      _announced.add(e.id);
      final minutes = until.inMinutes;
      final when = minutes <= 1 ? 'tra un minuto' : 'tra $minutes minuti';
      final where = (e.location?.isNotEmpty ?? false) ? ' a ${e.location}' : '';
      out.add(ContextSignal(
        kind: SignalKind.calendar,
        at: now,
        summary: '${e.title} $when$where.',
        sensitivity: Sensitivity.medium,
        urgency: minutes <= 5 ? 0.9 : 0.75,
        data: {'eventId': e.id},
      ));
    }
    return out;
  }
}

/// Speaks up about the battery only when it matters.
class BatteryAdvisor {
  int? _lastBand;

  ContextSignal? evaluate(int level, {required bool charging, required DateTime now}) {
    final band = charging ? 0 : (level <= 5 ? 2 : (level <= 15 ? 1 : 0));
    if (band == _lastBand) return null;
    _lastBand = band;
    if (band == 0) return null;
    return ContextSignal(
      kind: SignalKind.battery,
      at: now,
      summary: band == 2
          ? 'Batteria al $level%. Tra poco resto muta, caricami.'
          : 'Batteria al $level%. Ti conviene un caricatore.',
      value: level,
      sensitivity: Sensitivity.low,
      urgency: band == 2 ? 0.8 : 0.5,
    );
  }
}

/// Infers movement from GPS speed. Coarse but private: raw positions are
/// never stored or sent anywhere.
class MotionAdvisor {
  String? _last;

  ContextSignal? evaluate(double speedMps, DateTime now) {
    final activity = speedMps > 7
        ? 'driving'
        : speedMps > 2.2
            ? 'running'
            : speedMps > 0.7
                ? 'walking'
                : 'still';
    if (activity == _last) return null;
    _last = activity;
    return ContextSignal(
      kind: SignalKind.motion,
      at: now,
      summary: const {
        'driving': 'In viaggio',
        'running': 'Di corsa',
        'walking': 'A piedi',
        'still': 'Fermo',
      }[activity]!,
      sensitivity: Sensitivity.low,
      data: {'activity': activity},
    );
  }
}

/// Notifications from other apps (Android only). Bodies never leave the
/// device; Aura only says who wrote and on which app.
class NotificationAdvisor {
  NotificationAdvisor({this.minGap = const Duration(seconds: 30)});
  final Duration minGap;
  final _lastByApp = <String, DateTime>{};

  /// Chat apps by package (Android), with their names.
  static Map<String, String> get messagingApps => _messaging;

  static const _messaging = {
    'com.whatsapp': 'WhatsApp',
    'org.telegram.messenger': 'Telegram',
    'com.google.android.apps.messaging': 'Messaggi',
    'com.samsung.android.messaging': 'Messaggi',
    'com.facebook.orca': 'Messenger',
    'com.instagram.android': 'Instagram',
    'org.thoughtcrime.securesms': 'Signal',
  };
  static const _calls = {
    'com.google.android.dialer',
    'com.samsung.android.incallui',
    'com.android.server.telecom',
  };

  ContextSignal? evaluate({
    required String package,
    required String? title,
    required DateTime now,
  }) {
    final isCall = _calls.contains(package);
    final app = _messaging[package];
    if (!isCall && app == null) return null; // other apps: ignored for now
    final last = _lastByApp[package];
    if (!isCall && last != null && now.difference(last) < minGap) return null;
    _lastByApp[package] = now;
    final who = (title?.trim().isNotEmpty ?? false) ? title!.trim() : null;
    return ContextSignal(
      kind: SignalKind.notification,
      at: now,
      summary: isCall
          ? 'Ti sta chiamando ${who ?? 'qualcuno'}.'
          : 'Messaggio su $app${who == null ? '' : ' da $who'}.',
      sensitivity: Sensitivity.high,
      urgency: isCall ? 0.95 : 0.45,
      source: 'phone',
      data: {'app': package},
    );
  }
}
