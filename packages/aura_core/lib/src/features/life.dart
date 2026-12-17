/// Everyday helpers kept by Aura herself, on every device: shared lists
/// (shopping), expenses and subscriptions with renewal reminders, habits
/// and goals (never pushy), reminders tied to a place, parcels, driving
/// mode and meeting preparation.
///
/// Everything lives in the encrypted memory under `shared:` keys, each one
/// a JSON document stamped with the time of its last change: the phone and
/// the PC at home exchange them over the home link and the newer one wins.
library;

import 'dart:convert';

import '../ports.dart';
import '../reminders.dart';

/// A JSON document in the memory, stamped with its last change.
class SharedDoc {
  SharedDoc(this.memory, this.key, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final MemoryStore memory;
  final String key;
  final DateTime Function() _now;

  static const prefix = 'shared:';

  Future<Map<String, Object?>> read() async {
    final raw = await memory.recall(key);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  Future<void> write(Map<String, Object?> data) => memory.remember(
    key,
    jsonEncode({...data, 'at': _now().millisecondsSinceEpoch}),
  );

  /// Newer-wins merge of two copies of the same document (raw JSON).
  static String? newer(String? a, String? b) {
    int at(String? s) {
      if (s == null) return -1;
      try {
        return ((jsonDecode(s) as Map)['at'] as num?)?.toInt() ?? 0;
      } catch (_) {
        return -1;
      }
    }

    return at(a) >= at(b) ? a : b;
  }
}

/// Exchanges the shared documents between two devices: the newer copy
/// of each wins on both sides.
class SharedSync {
  /// This device's shared documents.
  static Future<Map<String, String>> mine(MemoryStore memory) async => {
    for (final e in (await memory.all()).entries)
      if (e.key.startsWith(SharedDoc.prefix)) e.key: e.value,
  };

  /// Keeps the newer copy of each of [other]'s documents here and returns
  /// the newest of all, for the other side.
  static Future<Map<String, String>> merge(
    MemoryStore memory,
    Map<String, String> other,
  ) async {
    final here = await mine(memory);
    final out = <String, String>{};
    for (final k in {...here.keys, ...other.keys}) {
      if (!k.startsWith(SharedDoc.prefix)) continue;
      final win = SharedDoc.newer(here[k], other[k]);
      if (win == null) continue;
      if (win != here[k]) await memory.remember(k, win);
      out[k] = win;
    }
    return out;
  }
}

class LifeKit {
  LifeKit(this.memory, this.reminders, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final MemoryStore memory;
  final Reminders reminders;
  final DateTime Function() _now;

  /// Set by the app: true while the user drives (voice only, very short).
  void Function(bool on)? onDriving;

  /// Set by the app on the phone: where the user is now (lat, lon), for
  /// reminders tied to a place. Null where unknown (the PC).
  Future<(double, double)?> Function()? whereAmI;

  /// Set by the app: coordinates of a place name ("casa", an address).
  Future<(double, double)?> Function(String place)? findPlace;

  SharedDoc _doc(String name) =>
      SharedDoc(memory, '${SharedDoc.prefix}$name', now: _now);

  static String _norm(String s) => s.trim().toLowerCase();

  static String _money(num v) =>
      '${v.toStringAsFixed(2).replaceAll('.', ',')} euro';

  static String _day(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

  // ---- Lists ---------------------------------------------------------

  Future<List<String>> listItems(String list) async {
    final d = await _doc('list:${_norm(list)}').read();
    return [for (final e in d['items'] as List? ?? const []) '$e'];
  }

  Future<String> addToList(String list, List<String> items) async {
    final name = _norm(list.isEmpty ? 'spesa' : list);
    final now = await listItems(name);
    final have = now.map(_norm).toSet();
    for (final i in items.map((e) => e.trim()).where((e) => e.isNotEmpty)) {
      if (have.add(_norm(i))) now.add(i);
    }
    await _doc('list:$name').write({'items': now});
    return 'fatto: lista $name con ${now.length} cose';
  }

  /// Rewrites [list] exactly as given (the list panel, edited by hand).
  Future<void> setList(String list, List<String> items) async {
    final name = _norm(list.isEmpty ? 'spesa' : list);
    final seen = <String>{};
    await _doc('list:$name').write({
      'items': [
        for (final i in items.map((e) => e.trim()))
          if (i.isNotEmpty && seen.add(_norm(i))) i,
      ],
    });
  }

  Future<String> removeFromList(String list, List<String> items) async {
    final name = _norm(list.isEmpty ? 'spesa' : list);
    final all = items.any(
      (i) => RegExp(r'^(tutto|tutta|tutte)$').hasMatch(_norm(i)),
    );
    final now = all
        ? <String>[]
        : [
            for (final e in await listItems(name))
              if (!items.any((i) => _norm(e).contains(_norm(i)))) e,
          ];
    await _doc('list:$name').write({'items': now});
    return now.isEmpty ? 'lista $name vuota' : 'restano: ${now.join(', ')}';
  }

  // ---- Expenses and subscriptions -------------------------------------

  Future<String> addExpense(double amount, String what, String category) async {
    final d = await _doc('expenses').read();
    final items = [...(d['items'] as List? ?? const [])];
    items.add({
      'v': amount,
      'w': what,
      'c': category.isEmpty ? 'varie' : _norm(category),
      'd': _now().toIso8601String(),
    });
    // A year is plenty on a phone.
    final from = _now().subtract(const Duration(days: 400));
    items.removeWhere(
      (e) => DateTime.tryParse('${(e as Map)['d']}')?.isBefore(from) ?? true,
    );
    await _doc('expenses').write({'items': items});
    return 'fatto: ${_money(amount)} per $what';
  }

  Future<String> expenseSummary({int? month, int? year}) async {
    final now = _now();
    final m = month ?? now.month, y = year ?? now.year;
    final d = await _doc('expenses').read();
    final byCat = <String, double>{};
    var total = 0.0;
    for (final e
        in (d['items'] as List? ?? const []).cast<Map<String, Object?>>()) {
      final at = DateTime.tryParse('${e['d']}');
      if (at == null || at.month != m || at.year != y) continue;
      final v = (e['v'] as num).toDouble();
      total += v;
      byCat.update('${e['c']}', (x) => x + v, ifAbsent: () => v);
    }
    final subs = await subscriptions();
    final monthlySubs = subs.fold<double>(
      0,
      (a, s) => a + (s.yearly ? s.cost / 12 : s.cost),
    );
    if (total == 0 && subs.isEmpty) return 'nessuna spesa segnata in $m/$y';
    final top = byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      'spese di $m/$y: ${_money(total)}',
      if (top.isNotEmpty)
        'soprattutto ${top.take(3).map((e) => '${e.key} ${_money(e.value)}').join(', ')}',
      if (subs.isNotEmpty) 'abbonamenti: circa ${_money(monthlySubs)} al mese',
    ].join('; ');
  }

  Future<List<({String name, double cost, bool yearly, DateTime next})>>
  subscriptions() async {
    final d = await _doc('subs').read();
    final now = _now();
    final today = DateTime(now.year, now.month, now.day);
    return [
      for (final s
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (DateTime.tryParse('${s['next']}') case final next?)
          (
            name: '${s['name']}',
            cost: (s['cost'] as num?)?.toDouble() ?? 0,
            yearly: s['yearly'] == true,
            next: _roll(next, s['yearly'] == true, today),
          ),
    ]..sort((a, b) => a.next.compareTo(b.next));
  }

  static DateTime _roll(DateTime d, bool yearly, DateTime today) {
    var n = d;
    while (n.isBefore(today)) {
      n = yearly
          ? DateTime(n.year + 1, n.month, n.day)
          : DateTime(n.year, n.month + 1, n.day);
    }
    return n;
  }

  Future<String> addSubscription(
    String name,
    double cost,
    DateTime next,
    bool yearly,
  ) async {
    final d = await _doc('subs').read();
    final items = [
      for (final s
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (_norm('${s['name']}') != _norm(name)) s,
      {
        'name': name.trim(),
        'cost': cost,
        'yearly': yearly,
        'next': next.toIso8601String(),
      },
    ];
    await _doc('subs').write({'items': items});
    await scheduleRenewals();
    return 'fatto: $name, ${_money(cost)} ${yearly ? 'all\'anno' : 'al mese'}, '
        'prossimo rinnovo il ${_day(_roll(next, yearly, _now()))}; '
        'te lo ricordo 2 giorni prima';
  }

  Future<String> removeSubscription(String name) async {
    final d = await _doc('subs').read();
    final items = [
      for (final s
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (!_norm('${s['name']}').contains(_norm(name))) s,
    ];
    await _doc('subs').write({'items': items});
    return 'fatto: $name tolto dagli abbonamenti';
  }

  /// A reminder 2 days before each renewal, at 9 (once per renewal).
  Future<void> scheduleRenewals() async {
    final now = _now();
    for (final s in await subscriptions()) {
      final at = DateTime(s.next.year, s.next.month, s.next.day - 2, 9);
      if (at.isBefore(now)) continue;
      final mark = 'sub:told:${_norm(s.name)}:${s.next.toIso8601String()}';
      if (await memory.recall(mark) != null) continue;
      await memory.remember(mark, '1');
      await reminders.add(
        at,
        'Tra due giorni si rinnova ${s.name} (${_money(s.cost)}): '
        'se non ti serve più, è il momento di disdirlo.',
      );
    }
  }

  /// The expenses of a month (this one by default), newest first.
  Future<List<({double amount, String what, String category, DateTime at})>>
  expenses({int? month, int? year}) async {
    final now = _now();
    final m = month ?? now.month, y = year ?? now.year;
    final d = await _doc('expenses').read();
    return [
      for (final e
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (DateTime.tryParse('${e['d']}') case final at?
            when at.month == m && at.year == y)
          (
            amount: (e['v'] as num).toDouble(),
            what: '${e['w']}',
            category: '${e['c']}',
            at: at,
          ),
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  /// Forgets the expense written at [at] (a mistake).
  Future<void> removeExpense(DateTime at) async {
    final d = await _doc('expenses').read();
    await _doc('expenses').write({
      'items': [
        for (final e in (d['items'] as List? ?? const []))
          if (DateTime.tryParse('${(e as Map)['d']}') != at) e,
      ],
    });
  }

  // ---- Bills ----------------------------------------------------------

  /// Bills to pay: name, amount, due day, paid or not; the oldest first.
  Future<List<({String name, double amount, DateTime due, bool paid})>>
  bills() async {
    final d = await _doc('bills').read();
    return [
      for (final b
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (DateTime.tryParse('${b['due']}') case final due?)
          (
            name: '${b['name']}',
            amount: (b['amount'] as num?)?.toDouble() ?? 0,
            due: due,
            paid: b['paid'] == true,
          ),
    ]..sort((a, b) => a.due.compareTo(b.due));
  }

  Future<String> addBill(String name, double amount, DateTime due) async {
    final d = await _doc('bills').read();
    final day = DateTime(due.year, due.month, due.day);
    final items = [
      for (final b
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (!(_norm('${b['name']}') == _norm(name) &&
            DateTime.tryParse('${b['due']}') == day))
          b,
      {
        'name': name.trim(),
        'amount': amount,
        'due': day.toIso8601String(),
        'paid': false,
      },
    ];
    // Paid ones older than three months are of no more use.
    final old = _now().subtract(const Duration(days: 90));
    items.removeWhere(
      (b) =>
          b['paid'] == true &&
          (DateTime.tryParse('${b['due']}')?.isBefore(old) ?? true),
    );
    await _doc('bills').write({'items': items});
    final before = DateTime(day.year, day.month, day.day - 3, 9);
    if (before.isAfter(_now())) {
      await reminders.add(
        before,
        'Tra tre giorni scade la bolletta $name (${_money(amount)}).',
      );
    }
    final onDay = DateTime(day.year, day.month, day.day, 9);
    if (onDay.isAfter(_now())) {
      await reminders.add(
        onDay,
        'Oggi scade la bolletta $name (${_money(amount)}): pagata?',
      );
    }
    return 'fatto: $name, ${_money(amount)}, scade il ${_day(day)}; '
        'te lo ricordo tre giorni prima e il giorno stesso';
  }

  /// Marks the first unpaid bill named like [name] as paid (or not).
  Future<String> payBill(String name, {bool paid = true, DateTime? due}) async {
    final d = await _doc('bills').read();
    var done = '';
    final items = [
      for (final b
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if (done.isEmpty &&
            _norm('${b['name']}').contains(_norm(name)) &&
            (due == null || DateTime.tryParse('${b['due']}') == due) &&
            (b['paid'] == true) != paid)
          () {
            done = '${b['name']}';
            return {...b, 'paid': paid};
          }()
        else
          b,
    ];
    if (done.isEmpty) return 'non trovo una bolletta "$name" da segnare';
    await _doc('bills').write({'items': items});
    return paid ? 'fatto: $done pagata' : 'fatto: $done da pagare';
  }

  Future<void> removeBill(String name, DateTime due) async {
    final d = await _doc('bills').read();
    await _doc('bills').write({
      'items': [
        for (final b
            in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
          if (!('${b['name']}' == name &&
              DateTime.tryParse('${b['due']}') == due))
            b,
      ],
    });
  }

  // ---- Habits and goals -----------------------------------------------

  String _today() {
    final n = _now();
    return '${n.year}-${n.month}-${n.day}';
  }

  Future<String> logHabit(String name, double amount) async {
    final h = _norm(name);
    final d = await _doc('habits').read();
    final days = (d['days'] as Map? ?? {}).cast<String, Object?>();
    final today = ((days[_today()] as Map?) ?? {}).cast<String, Object?>();
    today[h] = ((today[h] as num?) ?? 0) + amount;
    days[_today()] = today;
    // Two weeks of history are enough for "come va questa settimana".
    final keep = days.keys.toList()..sort();
    while (keep.length > 14) {
      days.remove(keep.removeAt(0));
    }
    await _doc('habits').write({...d, 'days': days});
    final goal = ((d['goals'] as Map?)?[h] as num?)?.toDouble();
    final done = (today[h] as num).toDouble();
    return goal == null
        ? 'fatto: $h ${_n(done)} oggi'
        : 'fatto: $h ${_n(done)} su ${_n(goal)} oggi';
  }

  static String _n(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  Future<String> setGoal(String name, double perDay) async {
    final d = await _doc('habits').read();
    final goals = (d['goals'] as Map? ?? {}).cast<String, Object?>();
    if (perDay <= 0) {
      goals.remove(_norm(name));
    } else {
      goals[_norm(name)] = perDay;
    }
    await _doc('habits').write({...d, 'goals': goals});
    return perDay <= 0
        ? 'fatto: obiettivo $name tolto'
        : 'fatto: obiettivo $name ${_n(perDay)} al giorno. Te lo ricordo al '
              'massimo una volta la sera, e solo se sei indietro';
  }

  Future<String> habitsToday() async {
    final d = await _doc('habits').read();
    final today = ((d['days'] as Map?)?[_today()] as Map?) ?? {};
    final goals = (d['goals'] as Map?) ?? {};
    final names = {...today.keys, ...goals.keys};
    if (names.isEmpty) return 'nessuna abitudine segnata oggi';
    return [
      for (final n in names)
        goals[n] == null
            ? '$n ${_n(((today[n] as num?) ?? 0).toDouble())}'
            : '$n ${_n(((today[n] as num?) ?? 0).toDouble())} su '
                  '${_n((goals[n] as num).toDouble())}',
    ].join(', ');
  }

  /// One gentle line for the evening, only for goals well behind.
  Future<String?> habitsBehind() async {
    final d = await _doc('habits').read();
    final today = ((d['days'] as Map?)?[_today()] as Map?) ?? {};
    final goals = (d['goals'] as Map?) ?? {};
    final behind = [
      for (final e in goals.entries)
        if (((today[e.key] as num?) ?? 0) < (e.value as num) * 0.5) '${e.key}',
    ];
    return behind.isEmpty
        ? null
        : 'obiettivi indietro oggi: ${behind.join(', ')}';
  }

  // ---- Reminders tied to a place --------------------------------------

  /// Set by the app on the PC: the Wi-Fi network in use (its name), so
  /// "quando arrivo a casa" works where there is no GPS.
  Future<String?> Function()? currentWifi;

  /// Places known by their Wi-Fi network: place → network name.
  Future<Map<String, String>> wifiPlaces() async {
    final d = await _doc('wifi').read();
    return {
      for (final e in (d['places'] as Map? ?? const {}).entries)
        '${e.key}': '${e.value}',
    };
  }

  /// "Questa rete è casa": ties [place] to [network] (the one in use when
  /// null). Returns what to say.
  Future<String> setWifiPlace(String place, [String? network]) async {
    final name = _norm(place);
    if (name.isEmpty) return 'dimmi il nome del posto';
    final net = network ?? await currentWifi?.call();
    if (net == null || net.isEmpty) return 'non sei collegato a una rete Wi-Fi';
    final all = await wifiPlaces()
      ..[name] = net;
    await _doc('wifi').write({'places': all});
    return 'ok: la rete "$net" per me è $name';
  }

  Future<void> removeWifiPlace(String place) async {
    final all = await wifiPlaces()
      ..remove(_norm(place));
    await _doc('wifi').write({'places': all});
  }

  Future<String> addPlaceReminder(
    String place,
    String text,
    bool leaving,
  ) async {
    final wifi = (await wifiPlaces())[_norm(place)];
    final at = await findPlace?.call(place);
    if (at == null && wifi == null) {
      return currentWifi == null
          ? 'non trovo "$place": dimmi un indirizzo'
          : 'non so ancora quale sia la rete Wi-Fi di $place: quando ci sei '
                'dimmi "questa rete è $place", oppure scegli la rete nel '
                'pannello Luoghi';
    }
    final d = await _doc('places').read();
    final items = [
      ...(d['items'] as List? ?? const []),
      {
        'place': place,
        if (at != null) 'lat': at.$1,
        if (at != null) 'lon': at.$2,
        'text': text,
        'leave': leaving,
      },
    ];
    await _doc('places').write({'items': items});
    final how = whereAmI != null
        ? ''
        : wifi != null
        ? ' (lo capisco dalla rete Wi-Fi "$wifi")'
        : currentWifi != null
        ? ' (dimmi "questa rete è $place" quando ci sei)'
        : ' (serve il telefono con la posizione)';
    return 'fatto: te lo ricordo quando ${leaving ? 'esci da' : 'arrivi a'} '
        '$place$how';
  }

  /// The reminders waiting for a place: (place, text, leaving).
  Future<List<({String place, String text, bool leave})>>
  placeReminders() async {
    final d = await _doc('places').read();
    return [
      for (final p in (d['items'] as List? ?? const []))
        if (p is Map)
          (
            place: '${p['place']}',
            text: '${p['text']}',
            leave: p['leave'] == true,
          ),
    ];
  }

  Future<void> removePlaceReminder(int index) async {
    final d = await _doc('places').read();
    final items = [...(d['items'] as List? ?? const [])];
    if (index < 0 || index >= items.length) return;
    items.removeAt(index);
    _inside.clear();
    await _doc('places').write({'items': items});
  }

  final _inside = <int, bool>{};

  /// Checks where the user is (position, or Wi-Fi network on the PC);
  /// returns the reminders that fire now.
  Future<List<String>> checkPlaces() async {
    final here = await whereAmI?.call();
    final net = here == null ? await currentWifi?.call() : null;
    if (here == null && currentWifi == null) return const [];
    final d = await _doc('places').read();
    final items = [...(d['items'] as List? ?? const [])];
    if (items.isEmpty) return const [];
    final nets = net == null && here != null
        ? const <String, String>{}
        : await wifiPlaces();
    final fired = <String>[];
    final keep = <Object?>[];
    for (var i = 0; i < items.length; i++) {
      final p = items[i] as Map;
      bool? inside;
      if (here != null && p['lat'] is num && p['lon'] is num) {
        inside =
            _meters(here, (
              (p['lat'] as num).toDouble(),
              (p['lon'] as num).toDouble(),
            )) <
            200;
      } else if (here == null) {
        final want = nets[_norm('${p['place']}')];
        if (want != null) inside = net == want;
      }
      if (inside == null) {
        keep.add(p);
        continue;
      }
      final before = _inside[i];
      _inside[i] = inside;
      final leave = p['leave'] == true;
      final hit =
          before != null && (leave ? before && !inside : !before && inside);
      if (hit) {
        fired.add('${p['text']}');
      } else {
        keep.add(p);
      }
    }
    if (fired.isNotEmpty) {
      _inside.clear();
      await _doc('places').write({'items': keep});
    }
    return fired;
  }

  static double _meters((double, double) a, (double, double) b) {
    const r = 6371000.0;
    double rad(double d) => d * 3.141592653589793 / 180;
    final dLat = rad(b.$1 - a.$1), dLon = rad(b.$2 - a.$2);
    final x = dLon * _cos(rad((a.$1 + b.$1) / 2));
    return r * _sqrt(x * x + dLat * dLat);
  }

  static double _cos(double x) {
    // Short Taylor series: enough for a 200 m circle.
    final x2 = x * x;
    return 1 - x2 / 2 + x2 * x2 / 24 - x2 * x2 * x2 / 720;
  }

  static double _sqrt(double v) {
    if (v <= 0) return 0;
    var g = v;
    for (var i = 0; i < 30; i++) {
      g = (g + v / g) / 2;
    }
    return g;
  }

  // ---- Parcels --------------------------------------------------------

  Future<String> trackParcel(String code, String what) async {
    final d = await _doc('parcels').read();
    final items = [
      for (final p
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        if ('${p['code']}' != code.trim()) p,
      {'code': code.trim(), 'what': what, 'since': _now().toIso8601String()},
    ];
    await _doc('parcels').write({'items': items});
    return 'fatto: seguo la spedizione $code${what.isEmpty ? '' : ' ($what)'}; '
        'ti avviso quando arriva un\'email del corriere';
  }

  Future<List<({String code, String what})>> parcels() async {
    final d = await _doc('parcels').read();
    return [
      for (final p
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        (code: '${p['code']}', what: '${p['what'] ?? ''}'),
    ];
  }

  Future<void> parcelDelivered(String code) async {
    final d = await _doc('parcels').read();
    await _doc('parcels').write({
      'items': [
        for (final p
            in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
          if ('${p['code']}' != code) p,
      ],
    });
  }

  /// Every parcel followed, with its state ("in attesa", "spedito",
  /// "in consegna", "consegnato"), the last news and when it came.
  Future<List<Map<String, Object?>>> parcelList() async {
    final d = await _doc('parcels').read();
    return [
      for (final p
          in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
        {
          ...p,
          'status': p['status'] ?? 'in attesa',
          'courier': p['courier'] ?? guessCourier('${p['code']}'),
        },
    ];
  }

  /// Sets the state of the parcel [code] (from the panel or an email).
  Future<void> setParcelStatus(
    String code,
    String status, {
    String? note,
  }) async {
    final d = await _doc('parcels').read();
    await _doc('parcels').write({
      'items': [
        for (final p
            in (d['items'] as List? ?? const []).cast<Map<String, Object?>>())
          if ('${p['code']}' == code)
            {
              ...p,
              'status': status,
              'updated': _now().toIso8601String(),
              'note': ?note,
            }
          else
            p,
      ],
    });
  }

  /// A courier email: the parcels whose code it names get its news.
  /// Returns the codes updated.
  Future<List<String>> parcelFromMail(String subject, String body) async {
    final text = '$subject\n$body';
    final low = text.toLowerCase();
    final status = RegExp(r'consegnat|delivered|ritirat').hasMatch(low)
        ? 'consegnato'
        : RegExp(
            r'in consegna|out for delivery|arriva oggi|consegna oggi',
          ).hasMatch(low)
        ? 'in consegna'
        : RegExp(r'spedit|shipped|in transito|partito').hasMatch(low)
        ? 'spedito'
        : null;
    if (status == null) return const [];
    final out = <String>[];
    for (final p in await parcelList()) {
      final code = '${p['code']}';
      if (code.length >= 6 && text.contains(code)) {
        await setParcelStatus(code, status, note: subject);
        out.add(code);
      }
    }
    return out;
  }

  /// The courier a tracking code most likely belongs to, or ''.
  static String guessCourier(String code) {
    final c = code.trim().toUpperCase();
    if (RegExp(r'^1Z[0-9A-Z]{16}$').hasMatch(c)) return 'UPS';
    if (RegExp(r'^TBA\d+').hasMatch(c)) return 'Amazon';
    if (RegExp(r'^[A-Z]{2}\d{9}IT$').hasMatch(c)) return 'Poste Italiane';
    if (RegExp(r'^(JJD|JVGL|GM)\w+').hasMatch(c) ||
        RegExp(r'^\d{10}$').hasMatch(c)) {
      return 'DHL';
    }
    if (RegExp(r'^\d{12}$|^\d{15}$').hasMatch(c)) return 'FedEx';
    if (RegExp(r'^[A-Z]{2}\d{9}[A-Z]{2}$').hasMatch(c)) return 'Posta';
    return '';
  }

  /// A page that tracks [code] with any courier.
  static String trackingUrl(String code) =>
      'https://t.17track.net/it#nums=${Uri.encodeComponent(code.trim())}';

  /// Courier emails, by sender or subject: delivery news worth a word.
  static String? parcelNews(String from, String subject) {
    final s = '$from $subject'.toLowerCase();
    final courier = RegExp(
      r'amazon|brt|bartolini|gls|dhl|ups|fedex|tnt|sda|poste|inpost|'
      r'spedizion|pacco|corriere|shipment|parcel|delivery',
    ).hasMatch(s);
    if (!courier) return null;
    if (RegExp(
      r'consegnat|delivered|ritira|locker|punto di ritiro',
    ).hasMatch(s)) {
      return 'Il pacco è arrivato: $subject';
    }
    if (RegExp(
      r'in consegna|out for delivery|arriva oggi|consegna oggi',
    ).hasMatch(s)) {
      return 'Pacco in consegna oggi: $subject';
    }
    if (RegExp(r'spedit|shipped|in transito|partito').hasMatch(s)) {
      return 'Pacco spedito: $subject';
    }
    return null;
  }

  // ---- Memory search --------------------------------------------------

  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[àáâ]'), 'a')
      .replaceAll(RegExp('[èéê]'), 'e')
      .replaceAll(RegExp('[ìí]'), 'i')
      .replaceAll(RegExp('[òó]'), 'o')
      .replaceAll(RegExp('[ùú]'), 'u');

  static const _stop = {
    'che',
    'cosa',
    'mi',
    'ha',
    'detto',
    'del',
    'della',
    'di',
    'il',
    'la',
    'lo',
    'le',
    'gli',
    'un',
    'una',
    'per',
    'con',
    'quando',
    'come',
    'sono',
    'era',
    'abbiamo',
    'parlato',
    'ricordi',
    'ti',
    'non',
    'sai',
  };

  /// What Aura knows that matches [query]: facts, diary, notes, past chat,
  /// meeting notes. Best matches first, each with its date when known.
  Future<String> searchMemory(String query) async {
    final words = [
      for (final w in _fold(query).split(RegExp(r'[^a-z0-9]+')))
        if (w.length >= 3 && !_stop.contains(w)) w,
    ];
    if (words.isEmpty) return 'dimmi cosa cercare';
    final hits = <(int, String)>[];
    void consider(String text, String when) {
      final t = _fold(text);
      final score = words.where(t.contains).length;
      if (score == 0) return;
      final clip = text.length > 220 ? '${text.substring(0, 220)}…' : text;
      hits.add((score, when.isEmpty ? clip : '$when: $clip'));
    }

    for (final e in (await memory.all()).entries) {
      final k = e.key;
      if (k.startsWith('fact:')) {
        final us = int.tryParse(k.substring(5).split('-').first);
        final d = us == null
            ? ''
            : _day(DateTime.fromMicrosecondsSinceEpoch(us));
        consider(e.value, d);
      } else if (k.startsWith('diary:')) {
        for (final line in e.value.split('\n')) {
          consider(line, 'diario ${k.substring(6)}');
        }
      } else if (k == 'notes:list' || k == 'chat:log') {
        try {
          for (final x in jsonDecode(e.value) as List) {
            consider('$x', k == 'chat:log' ? 'chat' : 'note');
          }
        } catch (_) {}
      } else if (k.startsWith('meeting:')) {
        consider(e.value, 'verbale');
      }
    }
    if (hits.isEmpty) return 'non trovo niente su "$query" nei ricordi';
    hits.sort((a, b) => b.$1.compareTo(a.$1));
    return hits.take(5).map((h) => h.$2).join(' | ');
  }

  // ---- Tools ----------------------------------------------------------

  static List<String> _items(Object? v) => [
    for (final s in '${v ?? ''}'.split(RegExp(r',|\se\s|;')))
      if (s.trim().isNotEmpty) s.trim(),
  ];

  static double? _num(Object? v) => v is num
      ? v.toDouble()
      : double.tryParse(
          '${v ?? ''}'.replaceAll(',', '.').replaceAll(RegExp(r'[^0-9.]'), ''),
        );

  late final List<AuraTool> tools = [
    FunctionTool(
      name: 'lista_aggiungi',
      description:
          'Aggiunge cose a una lista (di default la lista della '
          'spesa), visibile anche sul telefono.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cose': {'type': 'string', 'description': 'Separate da virgole.'},
          'lista': {'type': 'string', 'description': 'Es. "spesa".'},
        },
        'required': ['cose'],
      },
      run: (i) => addToList('${i['lista'] ?? ''}', _items(i['cose'])),
    ),
    FunctionTool(
      name: 'lista_leggi',
      description: 'Legge una lista (di default la lista della spesa).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'lista': {'type': 'string'},
        },
      },
      run: (i) async {
        final name = '${i['lista'] ?? ''}'.trim();
        final l = await listItems(name.isEmpty ? 'spesa' : name);
        return l.isEmpty ? 'la lista è vuota' : l.join(', ');
      },
    ),
    FunctionTool(
      name: 'lista_togli',
      description: 'Toglie cose da una lista ("tutto" per svuotarla).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cose': {'type': 'string'},
          'lista': {'type': 'string'},
        },
        'required': ['cose'],
      },
      run: (i) => removeFromList('${i['lista'] ?? ''}', _items(i['cose'])),
    ),
    FunctionTool(
      name: 'registra_spesa',
      description: 'Segna una spesa fatta dall\'utente (soldi spesi).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'euro': {'type': 'number'},
          'cosa': {'type': 'string'},
          'categoria': {
            'type': 'string',
            'description': 'Es. cibo, casa, trasporti, svago.',
          },
        },
        'required': ['euro', 'cosa'],
      },
      run: (i) async {
        final v = _num(i['euro']);
        if (v == null || v <= 0) return 'importo non valido';
        return addExpense(v, '${i['cosa'] ?? ''}', '${i['categoria'] ?? ''}');
      },
    ),
    FunctionTool(
      name: 'riepilogo_spese',
      description:
          'Quanto ha speso l\'utente nel mese (di default questo) '
          'e quanto vanno gli abbonamenti.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'mese': {'type': 'integer', 'description': '1-12.'},
        },
      },
      run: (i) => expenseSummary(month: (i['mese'] as num?)?.toInt()),
    ),
    FunctionTool(
      name: 'bolletta',
      description:
          'Segna una bolletta o un pagamento da fare (luce, gas, affitto, '
          'tasse) con importo e scadenza: Aura lo ricorda tre giorni prima. '
          'Con "pagata" la segna come pagata.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
          'euro': {'type': 'number'},
          'scadenza': {'type': 'string', 'description': 'AAAA-MM-GG.'},
          'pagata': {'type': 'boolean'},
        },
        'required': ['nome'],
      },
      run: (i) async {
        final name = '${i['nome'] ?? ''}'.trim();
        if (name.isEmpty) return 'manca il nome';
        if (i['pagata'] == true) return payBill(name);
        final amount = _num(i['euro']);
        final due = DateTime.tryParse('${i['scadenza'] ?? ''}');
        if (amount == null || due == null) {
          return 'mi servono importo e scadenza';
        }
        return addBill(name, amount, due);
      },
    ),
    FunctionTool(
      name: 'abbonamento',
      description:
          'Salva un abbonamento (Netflix, palestra...) con costo e '
          'data del prossimo rinnovo: Aura lo ricorda 2 giorni prima.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
          'euro': {'type': 'number'},
          'rinnovo': {
            'type': 'string',
            'description': 'Data del prossimo rinnovo, AAAA-MM-GG.',
          },
          'annuale': {'type': 'boolean'},
          'togli': {'type': 'boolean', 'description': 'Per toglierlo.'},
        },
        'required': ['nome'],
      },
      run: (i) async {
        final name = '${i['nome'] ?? ''}'.trim();
        if (name.isEmpty) return 'manca il nome';
        if (i['togli'] == true) return removeSubscription(name);
        final cost = _num(i['euro']);
        final next = DateTime.tryParse('${i['rinnovo'] ?? ''}');
        if (cost == null || next == null) {
          return 'mi servono costo e data del prossimo rinnovo';
        }
        return addSubscription(name, cost, next, i['annuale'] == true);
      },
    ),
    FunctionTool(
      name: 'abbonamenti',
      description: 'Elenca gli abbonamenti dell\'utente e i prossimi rinnovi.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        final s = await subscriptions();
        if (s.isEmpty) return 'nessun abbonamento salvato';
        return s
            .map(
              (e) =>
                  '${e.name} ${_money(e.cost)} '
                  '${e.yearly ? 'all\'anno' : 'al mese'}, rinnovo il ${_day(e.next)}',
            )
            .join('; ');
      },
    ),
    FunctionTool(
      name: 'abitudine',
      description:
          'Segna un\'abitudine fatta oggi (acqua in bicchieri, sport '
          'in minuti, passi...) o ne fissa l\'obiettivo giornaliero.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string', 'description': 'Es. acqua, sport.'},
          'quanto': {'type': 'number'},
          'obiettivo': {
            'type': 'number',
            'description': 'Solo per fissare l\'obiettivo al giorno.',
          },
        },
        'required': ['nome'],
      },
      run: (i) async {
        final name = '${i['nome'] ?? ''}'.trim();
        if (name.isEmpty) return 'manca il nome';
        final goal = _num(i['obiettivo']);
        if (goal != null) return setGoal(name, goal);
        return logHabit(name, _num(i['quanto']) ?? 1);
      },
    ),
    FunctionTool(
      name: 'abitudini_oggi',
      description: 'Come vanno oggi le abitudini e gli obiettivi.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => habitsToday(),
    ),
    FunctionTool(
      name: 'promemoria_luogo',
      description:
          'Ricorda qualcosa quando l\'utente arriva in un posto (o '
          'ne esce): "quando sono a casa ricordami...".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'luogo': {
            'type': 'string',
            'description': 'casa, lavoro o indirizzo.',
          },
          'testo': {'type': 'string'},
          'uscita': {
            'type': 'boolean',
            'description': 'true per "quando esco da".',
          },
        },
        'required': ['luogo', 'testo'],
      },
      run: (i) => addPlaceReminder(
        '${i['luogo'] ?? ''}'.trim(),
        '${i['testo'] ?? ''}'.trim(),
        i['uscita'] == true,
      ),
    ),
    FunctionTool(
      name: 'rete_luogo',
      description:
          'Sul PC i luoghi si riconoscono dalla rete Wi-Fi: "questa rete '
          'è casa" (o lavoro, palestra...) lega la rete in uso a quel posto, '
          'per i promemoria "quando arrivo a...".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'luogo': {'type': 'string'},
        },
        'required': ['luogo'],
      },
      run: (i) => setWifiPlace('${i['luogo'] ?? ''}'),
    ),
    FunctionTool(
      name: 'traccia_pacco',
      description:
          'Segue una spedizione: Aura avvisa quando il corriere '
          'scrive (spedito, in consegna, consegnato).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'codice': {'type': 'string'},
          'cosa': {'type': 'string'},
        },
        'required': ['codice'],
      },
      run: (i) => trackParcel('${i['codice'] ?? ''}', '${i['cosa'] ?? ''}'),
    ),
    FunctionTool(
      name: 'cerca_ricordi',
      description:
          'Cerca in quello che Aura sa dell\'utente: ricordi, '
          'diario, note, chat passate, verbali ("cosa mi ha detto Marco '
          'martedì?").',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cosa': {'type': 'string', 'description': 'Parole chiave.'},
        },
        'required': ['cosa'],
      },
      run: (i) => searchMemory('${i['cosa'] ?? ''}'),
    ),
    FunctionTool(
      name: 'modalita_guida',
      description:
          'Attiva o spegne la modalità guida: risposte cortissime, '
          'solo a voce, niente iniziative non urgenti.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'attiva': {'type': 'boolean'},
        },
        'required': ['attiva'],
      },
      run: (i) async {
        final on = i['attiva'] != false;
        onDriving?.call(on);
        return on
            ? 'fatto: modalità guida attiva'
            : 'fatto: modalità guida spenta';
      },
    ),
  ];

  /// Facts for Sunday's weekly summary: spending, habits kept, renewals.
  Future<List<String>> weekFacts() async {
    final out = <String>[];
    final now = _now();
    final from = now.subtract(const Duration(days: 7));
    final e = await _doc('expenses').read();
    var total = 0.0;
    final byCat = <String, double>{};
    for (final x
        in (e['items'] as List? ?? const []).cast<Map<String, Object?>>()) {
      final at = DateTime.tryParse('${x['d']}');
      if (at == null || at.isBefore(from)) continue;
      final v = (x['v'] as num).toDouble();
      total += v;
      byCat.update('${x['c']}', (y) => y + v, ifAbsent: () => v);
    }
    if (total > 0) {
      final top = byCat.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      out.add(
        'spese della settimana: ${_money(total)}, soprattutto '
        '${top.first.key}',
      );
    }
    final h = await _doc('habits').read();
    final days = (h['days'] as Map? ?? {}).cast<String, Object?>();
    final goals = (h['goals'] as Map? ?? {}).cast<String, Object?>();
    for (final g in goals.entries) {
      final goal = (g.value as num).toDouble();
      var kept = 0;
      for (var i = 0; i < 7; i++) {
        final d = now.subtract(Duration(days: i));
        final key = '${d.year}-${d.month}-${d.day}';
        final v = ((days[key] as Map?)?[g.key] as num?)?.toDouble() ?? 0;
        if (v >= goal) kept++;
      }
      out.add('${g.key}: obiettivo raggiunto $kept giorni su 7');
    }
    for (final s in await subscriptions()) {
      if (s.next.difference(now).inDays <= 7) {
        out.add('${s.name} si rinnova il ${_day(s.next)}');
      }
    }
    return out;
  }

  /// Facts for the evening summary.
  Future<List<String>> eveningFacts() async {
    final out = <String>[];
    final h = await habitsBehind();
    if (h != null) out.add(h);
    final l = await listItems('spesa');
    if (l.isNotEmpty) out.add('lista della spesa: ${l.length} cose');
    final now = _now();
    for (final s in await subscriptions()) {
      if (s.next.difference(now).inDays <= 3) {
        out.add('${s.name} si rinnova il ${_day(s.next)}');
      }
    }
    return out;
  }
}
