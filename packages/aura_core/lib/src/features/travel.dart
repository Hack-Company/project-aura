/// Travel mode: abroad, Aura notices the new time zone and switches by
/// herself to local time, the local currency and the local language (for
/// "how do you say..."), and goes back to normal at home.
library;

import '../ports.dart';

class Country {
  const Country(this.name, this.currency, this.language);
  final String name;
  final String currency; // ISO 4217
  final String language; // in Italian, e.g. "francese"
}

class TravelKit {
  TravelKit(this.memory, {DateTime Function()? now, this.rate})
    : _now = now ?? DateTime.now;

  final MemoryStore memory;
  final DateTime Function() _now;

  /// Exchange rate from one currency to another (the app asks a free ECB
  /// rates service); null where there is no network.
  Future<double?> Function(String from, String to)? rate;

  static const homeKey = 'travel:home';
  static const homeOffsetKey = 'travel:homeOffset';
  static const hereKey = 'travel:here';

  String? _home, _here;
  int _homeOffset = 0, _hereOffset = 0;
  bool _loaded = false;

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    _home = await memory.recall(homeKey);
    _homeOffset = int.tryParse(await memory.recall(homeOffsetKey) ?? '') ?? 0;
    _here = await memory.recall(hereKey);
  }

  /// Country of an IANA time zone (e.g. "Europe/Paris"), when known.
  static Country? countryOf(String zone) => _countries[_zones[zone]];

  bool get abroad =>
      _here != null && _home != null && _country(_here!) != _country(_home!);

  static String _country(String zone) => _zones[zone] ?? zone;

  /// Called by the app every few minutes with the device's time zone.
  /// Returns what Aura should say once (arrival abroad, back home).
  Future<String?> update(String zone, Duration offset) async {
    await _load();
    _hereOffset = offset.inMinutes;
    if (_home == null) {
      await _setHome(zone, offset);
      return null;
    }
    if (_country(zone) == _country(_home!)) {
      // Home (the offset follows daylight saving time).
      _homeOffset = offset.inMinutes;
      await memory.remember(homeOffsetKey, '$_homeOffset');
      if (_here == null) return null;
      _here = null;
      await memory.forget(hereKey);
      return 'Di nuovo a casa: torno all\'ora e alla valuta di sempre.';
    }
    if (_here != null && _country(_here!) == _country(zone)) {
      _here = zone;
      return null;
    }
    _here = zone;
    await memory.remember(hereKey, zone);
    final c = countryOf(zone);
    final diff = _hereOffset - _homeOffset;
    final shift = diff == 0
        ? 'stessa ora di casa'
        : '${_hours(diff.abs())} ${diff > 0 ? 'avanti' : 'indietro'} rispetto a casa';
    final home = countryOf(_home!);
    final money = c == null || c.currency == home?.currency
        ? ''
        : ' Qui si paga in ${c.currency}: chiedimi pure le conversioni.';
    return 'Sei ${c == null ? 'all\'estero' : 'in ${c.name}'}: ora locale '
        '${_hm(_now())}, $shift.$money';
  }

  Future<void> _setHome(String zone, Duration offset) async {
    _home = zone;
    _homeOffset = offset.inMinutes;
    await memory.remember(homeKey, zone);
    await memory.remember(homeOffsetKey, '$_homeOffset');
  }

  /// For the model: where the user is and what to use there.
  String notes() {
    if (!abroad) return '';
    final c = countryOf(_here!);
    final homeTime = _now().add(Duration(minutes: _homeOffset - _hereOffset));
    return [
      'l\'utente è in viaggio${c == null ? ' all\'estero' : ' in ${c.name}'} '
          '(fuso ${_here!}): ora locale ${_hm(_now())}, a casa sono le '
          '${_hm(homeTime)}; usa l\'ora locale',
      if (c != null)
        'valuta locale ${c.currency}, lingua ${c.language}: se chiede come '
            'si dice qualcosa o di tradurre per strada, usa il ${c.language}',
    ].join('; ');
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _hours(int minutes) {
    final h = minutes ~/ 60, m = minutes % 60;
    final hs = h == 1 ? 'un\'ora' : '$h ore';
    if (m == 0) return hs;
    return h == 0 ? '$m minuti' : '$hs e $m minuti';
  }

  late final List<AuraTool> tools = [
    FunctionTool(
      name: 'converti_valuta',
      description:
          'Converte un importo tra due valute con il cambio di oggi '
          '("quanto sono 50 dollari in euro?"). In viaggio, se l\'utente dice '
          'solo un prezzo, converte dalla valuta locale a quella di casa.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'importo': {'type': 'number'},
          'da': {'type': 'string', 'description': 'codice ISO, es. USD'},
          'a': {'type': 'string', 'description': 'codice ISO, es. EUR'},
        },
        'required': ['importo'],
      },
      run: (i) async {
        await _load();
        final local = abroad ? countryOf(_here!)?.currency : null;
        final home = _home == null
            ? 'EUR'
            : countryOf(_home!)?.currency ?? 'EUR';
        final from = '${i['da'] ?? local ?? 'USD'}'.toUpperCase();
        final to = '${i['a'] ?? (from == home ? local ?? 'USD' : home)}'
            .toUpperCase();
        final amount = (i['importo'] as num?)?.toDouble() ?? 1;
        if (from == to) {
          return '${_money(amount)} $to';
        }
        final r = await rate?.call(from, to);
        if (r == null) {
          return 'non riesco a leggere il cambio adesso (niente rete?)';
        }
        return '${_money(amount)} $from = ${_money(amount * r)} $to '
            '(cambio BCE di oggi)';
      },
    ),
    FunctionTool(
      name: 'imposta_casa',
      description:
          'Dice ad Aura che il fuso orario di adesso è quello di '
          'casa ("sono a casa", "ora vivo qui"), per la modalità viaggio.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        await _load();
        final zone = _here ?? _home;
        if (zone == null) return 'non so ancora in che fuso sei';
        await _setHome(zone, Duration(minutes: _hereOffset));
        _here = null;
        await memory.forget(hereKey);
        return 'fatto: questa ora è casa';
      },
    ),
  ];

  static String _money(double v) {
    final s = v.toStringAsFixed(2).replaceAll('.', ',');
    return s.endsWith(',00') ? s.substring(0, s.length - 3) : s;
  }

  static const _countries = {
    'IT': Country('Italia', 'EUR', 'italiano'),
    'FR': Country('Francia', 'EUR', 'francese'),
    'ES': Country('Spagna', 'EUR', 'spagnolo'),
    'PT': Country('Portogallo', 'EUR', 'portoghese'),
    'DE': Country('Germania', 'EUR', 'tedesco'),
    'AT': Country('Austria', 'EUR', 'tedesco'),
    'CH': Country('Svizzera', 'CHF', 'tedesco o francese'),
    'NL': Country('Paesi Bassi', 'EUR', 'olandese'),
    'BE': Country('Belgio', 'EUR', 'francese o olandese'),
    'IE': Country('Irlanda', 'EUR', 'inglese'),
    'GB': Country('Regno Unito', 'GBP', 'inglese'),
    'GR': Country('Grecia', 'EUR', 'greco'),
    'HR': Country('Croazia', 'EUR', 'croato'),
    'SI': Country('Slovenia', 'EUR', 'sloveno'),
    'MT': Country('Malta', 'EUR', 'inglese'),
    'CZ': Country('Repubblica Ceca', 'CZK', 'ceco'),
    'PL': Country('Polonia', 'PLN', 'polacco'),
    'HU': Country('Ungheria', 'HUF', 'ungherese'),
    'RO': Country('Romania', 'RON', 'rumeno'),
    'DK': Country('Danimarca', 'DKK', 'danese'),
    'SE': Country('Svezia', 'SEK', 'svedese'),
    'NO': Country('Norvegia', 'NOK', 'norvegese'),
    'FI': Country('Finlandia', 'EUR', 'finlandese'),
    'IS': Country('Islanda', 'ISK', 'islandese'),
    'TR': Country('Turchia', 'TRY', 'turco'),
    'MA': Country('Marocco', 'MAD', 'arabo o francese'),
    'EG': Country('Egitto', 'EGP', 'arabo'),
    'AE': Country('Emirati Arabi', 'AED', 'arabo'),
    'IL': Country('Israele', 'ILS', 'ebraico'),
    'US': Country('Stati Uniti', 'USD', 'inglese'),
    'CA': Country('Canada', 'CAD', 'inglese'),
    'MX': Country('Messico', 'MXN', 'spagnolo'),
    'BR': Country('Brasile', 'BRL', 'portoghese'),
    'AR': Country('Argentina', 'ARS', 'spagnolo'),
    'JP': Country('Giappone', 'JPY', 'giapponese'),
    'CN': Country('Cina', 'CNY', 'cinese'),
    'HK': Country('Hong Kong', 'HKD', 'cinese o inglese'),
    'KR': Country('Corea del Sud', 'KRW', 'coreano'),
    'TH': Country('Thailandia', 'THB', 'thailandese'),
    'SG': Country('Singapore', 'SGD', 'inglese'),
    'IN': Country('India', 'INR', 'inglese o hindi'),
    'ID': Country('Indonesia', 'IDR', 'indonesiano'),
    'AU': Country('Australia', 'AUD', 'inglese'),
    'NZ': Country('Nuova Zelanda', 'NZD', 'inglese'),
    'ZA': Country('Sudafrica', 'ZAR', 'inglese'),
  };

  static const _zones = {
    'Europe/Rome': 'IT',
    'Europe/Vatican': 'IT',
    'Europe/San_Marino': 'IT',
    'Europe/Paris': 'FR',
    'Europe/Monaco': 'FR',
    'Europe/Madrid': 'ES',
    'Atlantic/Canary': 'ES',
    'Africa/Ceuta': 'ES',
    'Europe/Lisbon': 'PT',
    'Atlantic/Madeira': 'PT',
    'Atlantic/Azores': 'PT',
    'Europe/Berlin': 'DE',
    'Europe/Busingen': 'DE',
    'Europe/Vienna': 'AT',
    'Europe/Zurich': 'CH',
    'Europe/Amsterdam': 'NL',
    'Europe/Brussels': 'BE',
    'Europe/Dublin': 'IE',
    'Europe/London': 'GB',
    'Europe/Athens': 'GR',
    'Europe/Zagreb': 'HR',
    'Europe/Ljubljana': 'SI',
    'Europe/Malta': 'MT',
    'Europe/Prague': 'CZ',
    'Europe/Warsaw': 'PL',
    'Europe/Budapest': 'HU',
    'Europe/Bucharest': 'RO',
    'Europe/Copenhagen': 'DK',
    'Europe/Stockholm': 'SE',
    'Europe/Oslo': 'NO',
    'Europe/Helsinki': 'FI',
    'Atlantic/Reykjavik': 'IS',
    'Europe/Istanbul': 'TR',
    'Africa/Casablanca': 'MA',
    'Africa/Cairo': 'EG',
    'Asia/Dubai': 'AE',
    'Asia/Jerusalem': 'IL',
    'America/New_York': 'US',
    'America/Chicago': 'US',
    'America/Denver': 'US',
    'America/Phoenix': 'US',
    'America/Los_Angeles': 'US',
    'America/Anchorage': 'US',
    'Pacific/Honolulu': 'US',
    'America/Detroit': 'US',
    'America/Toronto': 'CA',
    'America/Vancouver': 'CA',
    'America/Montreal': 'CA',
    'America/Mexico_City': 'MX',
    'America/Cancun': 'MX',
    'America/Sao_Paulo': 'BR',
    'America/Argentina/Buenos_Aires': 'AR',
    'Asia/Tokyo': 'JP',
    'Asia/Shanghai': 'CN',
    'Asia/Hong_Kong': 'HK',
    'Asia/Seoul': 'KR',
    'Asia/Bangkok': 'TH',
    'Asia/Singapore': 'SG',
    'Asia/Kolkata': 'IN',
    'Asia/Calcutta': 'IN',
    'Asia/Jakarta': 'ID',
    'Asia/Makassar': 'ID',
    'Australia/Sydney': 'AU',
    'Australia/Melbourne': 'AU',
    'Australia/Perth': 'AU',
    'Australia/Brisbane': 'AU',
    'Pacific/Auckland': 'NZ',
    'Africa/Johannesburg': 'ZA',
  };
}
