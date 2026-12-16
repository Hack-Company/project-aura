/// Context sources backed by OS APIs. Each one only fetches data and hands
/// it to a pure-Dart advisor in aura_core, which decides what is worth a
/// signal. Unavailable sources report isAvailable() == false.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:aura_core/aura_core.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:eventide/eventide.dart';
import 'package:geolocator/geolocator.dart';
import 'package:health/health.dart';
import 'package:notification_listener_service/notification_listener_service.dart';

Stream<T> _poll<T>(Duration every, Future<Iterable<T>> Function() fetch) async* {
  while (true) {
    try {
      yield* Stream.fromIterable(await fetch());
    } catch (_) {
      // Permission revoked or transient OS error: try again next tick.
    }
    await Future<void>.delayed(every);
  }
}

class CalendarSource implements ContextSource {
  final _calendar = const Eventide();
  final _advisor = CalendarAdvisor();

  @override
  SignalKind get kind => SignalKind.calendar;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Stream<ContextSignal> get signals => _poll(const Duration(minutes: 1), () async {
        final now = DateTime.now();
        final calendars = await _calendar.retrieveCalendars(onlyWritableCalendars: false);
        final events = <CalendarEvent>[];
        for (final c in calendars) {
          final list = await _calendar.retrieveEvents(
              calendarId: c.id,
              startDate: now.subtract(const Duration(hours: 4)),
              endDate: now.add(const Duration(hours: 2)));
          for (final e in list) {
            events.add(CalendarEvent(
              id: e.id,
              title: e.title,
              start: e.startDate.toLocal(),
              end: e.endDate.toLocal(),
              location: e.location,
              allDay: e.isAllDay,
            ));
          }
        }
        return _advisor.evaluate(events, now);
      });
}

class BatterySource implements ContextSource {
  final _battery = Battery();
  final _advisor = BatteryAdvisor();

  @override
  SignalKind get kind => SignalKind.battery;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Stream<ContextSignal> get signals => _poll(const Duration(minutes: 2), () async {
        final level = await _battery.batteryLevel;
        final state = await _battery.batteryState;
        final s = _advisor.evaluate(level,
            charging: state == BatteryState.charging || state == BatteryState.full,
            now: DateTime.now());
        return [?s];
      });
}

class MotionSource implements ContextSource {
  final _advisor = MotionAdvisor();

  @override
  SignalKind get kind => SignalKind.motion;

  @override
  Future<bool> isAvailable() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.whileInUse || p == LocationPermission.always;
  }

  @override
  Stream<ContextSignal> get signals => Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium, distanceFilter: 50),
      )
          .map((pos) => _advisor.evaluate(pos.speed < 0 ? 0 : pos.speed, DateTime.now()))
          .where((s) => s != null)
          .cast<ContextSignal>();
}

/// Heart rate and sleep from HealthKit / Health Connect (where the watch
/// data lands). Raw values are high sensitivity: they stay on the phone.
class HealthSource implements ContextSource {
  final _health = Health();
  static const _types = [
    HealthDataType.HEART_RATE,
    HealthDataType.SLEEP_ASLEEP,
    HealthDataType.STEPS,
  ];

  @override
  SignalKind get kind => SignalKind.heartRate;

  @override
  Future<bool> isAvailable() async {
    try {
      await _health.configure();
      return await _health.requestAuthorization(_types);
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<ContextSignal> get signals => _poll(const Duration(minutes: 5), () async {
        final now = DateTime.now();
        final points = await _health.getHealthDataFromTypes(
            types: _types,
            startTime: now.subtract(const Duration(minutes: 30)),
            endTime: now);
        final out = <ContextSignal>[];
        final hr = points.where((p) => p.type == HealthDataType.HEART_RATE).toList()
          ..sort((a, b) => a.dateTo.compareTo(b.dateTo));
        if (hr.isNotEmpty && hr.last.value is NumericHealthValue) {
          final bpm = (hr.last.value as NumericHealthValue).numericValue;
          out.add(ContextSignal(
            kind: SignalKind.heartRate,
            at: hr.last.dateTo,
            summary: 'Battito $bpm',
            value: bpm,
            sensitivity: Sensitivity.high,
            source: 'watch',
          ));
        }
        final asleep = points.any((p) =>
            p.type == HealthDataType.SLEEP_ASLEEP &&
            now.difference(p.dateTo) < const Duration(minutes: 10));
        // Last night's sleep and today's steps: a tired, still user gets
        // fewer interruptions (see StateEstimator).
        double? sleptHours;
        int? steps;
        try {
          final night = await _health.getHealthDataFromTypes(
              types: const [HealthDataType.SLEEP_ASLEEP],
              startTime: DateTime(now.year, now.month, now.day - 1, 18),
              endTime: now);
          if (night.isNotEmpty) {
            final minutes = night.fold<int>(
                0, (a, p) => a + p.dateTo.difference(p.dateFrom).inMinutes);
            sleptHours = minutes / 60;
          }
          steps = await _health.getTotalStepsInInterval(
              DateTime(now.year, now.month, now.day), now);
        } catch (_) {}
        out.add(ContextSignal(
          kind: SignalKind.sleep,
          at: now,
          summary: asleep
              ? 'Dorme'
              : [
                  'Sveglio',
                  if (sleptHours != null)
                    'stanotte ${sleptHours.toStringAsFixed(1)} ore di sonno',
                  if (steps != null) '$steps passi oggi',
                ].join(', '),
          sensitivity: Sensitivity.high,
          data: {
            'asleep': asleep,
            'sleptHours': ?sleptHours,
            'steps': ?steps,
          },
        ));
        return out;
      });
}

/// Android only: iOS does not let apps read other apps' notifications.
class AndroidNotificationSource implements ContextSource {
  final _advisor = NotificationAdvisor();

  @override
  SignalKind get kind => SignalKind.notification;

  @override
  Future<bool> isAvailable() async {
    if (!Platform.isAndroid) return false;
    return NotificationListenerService.isPermissionGranted();
  }

  /// Opens the system settings page; call from an explicit user action.
  static Future<bool> requestPermission() => NotificationListenerService.requestPermission();

  @override
  Stream<ContextSignal> get signals => NotificationListenerService.notificationsStream
      .where((e) => !e.hasRemoved)
      .map((e) => _advisor.evaluate(
          package: e.packageName, title: e.title, now: DateTime.now()))
      .where((s) => s != null)
      .cast<ContextSignal>();
}
