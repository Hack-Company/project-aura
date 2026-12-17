/// The user's email on the PC: reads unread messages over IMAP (read only,
/// with an app password), and prepares new ones in the user's own mail
/// program, where the user presses Send.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

import 'connections.dart';

/// One unread message, headers only.
class MailHeader {
  const MailHeader(this.from, this.subject, this.date);
  final String from;
  final String subject;
  final DateTime? date;

  @override
  String toString() => '$from: $subject';
}

class ImapMail {
  ImapMail({
    Future<bool> Function(Uri uri)? openUri,
    Future<Socket> Function(String host)? connect,
  }) : _openUri = openUri ?? _openWithShell,
       _connect = connect ?? _tls;

  final Future<bool> Function(Uri uri) _openUri;
  final Future<Socket> Function(String host) _connect;

  static Future<Socket> _tls(String host) =>
      SecureSocket.connect(host, 993, timeout: const Duration(seconds: 15));

  static const name = 'email';

  static Future<bool> _openWithShell(Uri uri) async {
    try {
      await Process.start(Platform.isWindows ? 'rundll32.exe' : 'xdg-open', [
        if (Platform.isWindows) 'url.dll,FileProtocolHandler',
        '$uri',
      ], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Well-known IMAP servers, so the user types only address and password.
  static String serverFor(String email) {
    final domain = email.split('@').last.toLowerCase();
    return switch (domain) {
      'gmail.com' || 'googlemail.com' => 'imap.gmail.com',
      'outlook.com' ||
      'hotmail.com' ||
      'hotmail.it' ||
      'live.com' ||
      'live.it' ||
      'msn.com' => 'outlook.office365.com',
      'yahoo.com' || 'yahoo.it' => 'imap.mail.yahoo.com',
      'libero.it' ||
      'inwind.it' ||
      'iol.it' ||
      'blu.it' => 'imapmail.libero.it',
      'virgilio.it' || 'tin.it' || 'alice.it' => 'in.virgilio.it',
      'icloud.com' || 'me.com' => 'imap.mail.me.com',
      'aruba.it' => 'imaps.aruba.it',
      _ => 'imap.$domain',
    };
  }

  /// Unread messages of the last [days] days, newest first.
  /// The [n]-th most recent unread email (1 = newest), whole: sender with
  /// address (to reply), subject and text. Still unread after this.
  Future<String> readOne(int n) async {
    final c = await Connections.read(name);
    final user = c?['email']?.trim() ?? '';
    final pass = c?['password'] ?? '';
    if (user.isEmpty || pass.isEmpty) {
      throw StateError('email non collegata (Impostazioni › Collegamenti)');
    }
    final host = (c?['server']?.trim().isNotEmpty ?? false)
        ? c!['server']!.trim()
        : serverFor(user);
    final s = _ImapSession(await _connect(host));
    try {
      await s.greeting();
      await s.command('LOGIN ${_quote(user)} ${_quote(pass)}');
      await s.command('EXAMINE INBOX');
      final found = await s.command('SEARCH UNSEEN');
      final ids = RegExp(r'^\* SEARCH([\d ]*)', multiLine: true)
          .firstMatch(found)?[1]
          ?.trim()
          .split(' ')
          .where((x) => x.isNotEmpty)
          .toList();
      if (ids == null || ids.isEmpty) return 'nessuna email non letta';
      if (n < 1 || n > ids.length) {
        return 'ci sono solo ${ids.length} non lette';
      }
      final id = ids[ids.length - n];
      final head = await s.command(
        'FETCH $id (BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])',
      );
      final body = await s.command('FETCH $id (BODY.PEEK[TEXT]<0.12000>)');
      final unfolded = head.replaceAll(RegExp(r'\r?\n[ \t]+'), ' ');
      String field(String f) => decodeWords(
        RegExp(
              '^$f:\\s*(.*)\$',
              multiLine: true,
              caseSensitive: false,
            ).firstMatch(unfolded)?[1]?.trim() ??
            '',
      );
      final text = plainText(body);
      return 'da: ${field('From')}\noggetto: ${field('Subject')}\n'
          'testo: ${text.length > 3000 ? '${text.substring(0, 3000)}…' : text}';
    } finally {
      unawaited(s.command('LOGOUT').catchError((Object _) => ''));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.close();
    }
  }

  /// The readable text of a message body: the text/plain part when there
  /// is one, decoded (quoted-printable, base64), else the HTML stripped.
  static String plainText(String raw) {
    var part = raw;
    final plain = RegExp(
      r'Content-Type:\s*text/plain[^\n]*\n(?:[^\n]+\n)*?\r?\n([\s\S]*?)(?:\r?\n--|$)',
      caseSensitive: false,
    ).firstMatch(raw);
    final header = plain?[0] ?? '';
    if (plain != null) part = plain[1]!;
    if (RegExp('base64', caseSensitive: false).hasMatch(header)) {
      try {
        part = utf8.decode(
          base64.decode(part.replaceAll(RegExp(r'\s'), '')),
          allowMalformed: true,
        );
      } catch (_) {}
    } else if (RegExp(
      'quoted-printable',
      caseSensitive: false,
    ).hasMatch(header.isEmpty ? raw : header)) {
      final bytes = <int>[];
      final q = part.replaceAll(RegExp(r'=\r?\n'), '');
      for (var i = 0; i < q.length; i++) {
        if (q[i] == '=' &&
            i + 2 < q.length &&
            RegExp(r'^[0-9A-Fa-f]{2}$').hasMatch(q.substring(i + 1, i + 3))) {
          bytes.add(int.parse(q.substring(i + 1, i + 3), radix: 16));
          i += 2;
        } else {
          bytes.addAll(utf8.encode(q[i]));
        }
      }
      part = utf8.decode(bytes, allowMalformed: true);
    }
    return part
        .replaceAll(RegExp(r'^\* \d+ FETCH.*$', multiLine: true), '')
        .replaceAll(RegExp(r'^\w+ OK .*$', multiLine: true), '')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n\s*\n+'), '\n')
        .trim();
  }

  Future<List<MailHeader>> unread({int days = 3, int limit = 10}) async {
    final c = await Connections.read(name);
    final user = c?['email']?.trim() ?? '';
    final pass = c?['password'] ?? '';
    if (user.isEmpty || pass.isEmpty) {
      throw StateError('email non collegata (Impostazioni › Collegamenti)');
    }
    final host = (c?['server']?.trim().isNotEmpty ?? false)
        ? c!['server']!.trim()
        : serverFor(user);
    final s = _ImapSession(await _connect(host));
    try {
      await s.greeting();
      await s.command('LOGIN ${_quote(user)} ${_quote(pass)}');
      await s.command('EXAMINE INBOX');
      final since = DateTime.now().subtract(Duration(days: days));
      const months = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];
      final found = await s.command(
        'SEARCH UNSEEN SINCE ${since.day}-${months[since.month - 1]}-${since.year}',
      );
      final ids = RegExp(r'^\* SEARCH([\d ]*)', multiLine: true)
          .firstMatch(found)?[1]
          ?.trim()
          .split(' ')
          .where((x) => x.isNotEmpty)
          .toList();
      if (ids == null || ids.isEmpty) return const [];
      final last = ids.reversed.take(limit).toList();
      final raw = await s.command(
        'FETCH ${last.join(',')} (BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])',
      );
      final out = parseHeaders(raw);
      out.sort(
        (a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)),
      );
      return out;
    } finally {
      unawaited(s.command('LOGOUT').catchError((Object _) => ''));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.close();
    }
  }

  static String _quote(String v) =>
      '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  /// The FROM / SUBJECT / DATE blocks of a FETCH response.
  static List<MailHeader> parseHeaders(String fetch) {
    final out = <MailHeader>[];
    for (final block in fetch.split(
      RegExp(r'^\* \d+ FETCH', multiLine: true),
    )) {
      final unfolded = block.replaceAll(RegExp(r'\r?\n[ \t]+'), ' ');
      String field(String f) =>
          RegExp(
            '^$f:\\s*(.*)\$',
            multiLine: true,
            caseSensitive: false,
          ).firstMatch(unfolded)?[1]?.trim() ??
          '';
      final from = decodeWords(field('From'));
      if (from.isEmpty) continue;
      final display =
          RegExp(r'^"?([^"<]+?)"?\s*<').firstMatch(from)?[1] ?? from;
      out.add(
        MailHeader(
          display.trim(),
          decodeWords(field('Subject')),
          _parseDate(field('Date')),
        ),
      );
    }
    return out;
  }

  /// RFC 2047 encoded words (=?UTF-8?B?...?=, =?iso-8859-1?Q?...?=).
  static String decodeWords(String s) => s
      .replaceAllMapped(
        RegExp(r'=\?([^?]+)\?([bBqQ])\?([^?]*)\?=\s*(?==\?)'),
        (m) => m[0]!.trimRight(),
      )
      .replaceAllMapped(RegExp(r'=\?([^?]+)\?([bBqQ])\?([^?]*)\?='), (m) {
        final charset = m[1]!.toLowerCase();
        final List<int> bytes;
        if (m[2]!.toLowerCase() == 'b') {
          bytes = base64.decode(base64.normalize(m[3]!));
        } else {
          bytes = [];
          final q = m[3]!.replaceAll('_', ' ');
          for (var i = 0; i < q.length; i++) {
            if (q[i] == '=' && i + 2 < q.length) {
              bytes.add(int.parse(q.substring(i + 1, i + 3), radix: 16));
              i += 2;
            } else {
              bytes.add(q.codeUnitAt(i));
            }
          }
        }
        return charset.contains('utf')
            ? utf8.decode(bytes, allowMalformed: true)
            : latin1.decode(bytes);
      });

  static DateTime? _parseDate(String s) {
    final m = RegExp(
      r'(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2})(?::(\d{2}))? ([+-]\d{4})?',
    ).firstMatch(s);
    if (m == null) return null;
    const months = [
      'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
      'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
    ];
    final mo = months.indexOf(m[2]!.toLowerCase()) + 1;
    if (mo == 0) return null;
    var t = DateTime.utc(
      int.parse(m[3]!),
      mo,
      int.parse(m[1]!),
      int.parse(m[4]!),
      int.parse(m[5]!),
      int.parse(m[6] ?? '0'),
    );
    final z = m[7];
    if (z != null) {
      final sign = z.startsWith('-') ? -1 : 1;
      t = t.subtract(
        Duration(
          hours: sign * int.parse(z.substring(1, 3)),
          minutes: sign * int.parse(z.substring(3, 5)),
        ),
      );
    }
    return t.toLocal();
  }

  /// Opens a new message, already written, in the user's mail program.
  Future<String> compose(String to, String subject, String body) async {
    final uri = Uri(
      scheme: 'mailto',
      path: to.trim(),
      query: _query({'subject': subject, 'body': body}),
    );
    return await _openUri(uri)
        ? 'email pronta nel programma di posta: controlla e premi Invia'
        : 'non trovo un programma di posta';
  }

  static String _query(Map<String, String> q) => q.entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');

  Future<String> test() async {
    try {
      final n = (await unread(days: 7, limit: 50)).length;
      return 'Collegata: $n email non lette negli ultimi 7 giorni.';
    } catch (e) {
      final t = '$e';
      if (t.contains('AUTHENTICATIONFAILED') ||
          t.contains('LOGIN failed') ||
          t.contains('Invalid credentials')) {
        return 'Accesso rifiutato: serve la password per le app.';
      }
      return 'Non funziona: ${t.split('\n').first}';
    }
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'email_non_lette',
      description:
          'Legge mittenti e oggetti delle email non lette recenti '
          'dell\'utente, per dirgli cosa è arrivato e cosa sembra importante.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        try {
          final m = await unread();
          return m.isEmpty
              ? 'nessuna email non letta'
              : '${m.length} non lette: ${m.join('; ')}';
        } catch (e) {
          return 'email non disponibile: ${'$e'.split('\n').first}';
        }
      },
    ),
    FunctionTool(
      name: 'leggi_email',
      description:
          'Legge per intero una email non letta (1 = la più recente): '
          'mittente con indirizzo, oggetto e testo. Per leggerla ad alta '
          'voce o riassumerla; per rispondere usa poi scrivi_email con '
          'l\'indirizzo del mittente e "Re: oggetto".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'numero': {'type': 'integer'},
        },
      },
      run: (i) async {
        try {
          return await readOne((i['numero'] as num?)?.toInt() ?? 1);
        } catch (e) {
          return 'email non disponibile: ${'$e'.split('\n').first}';
        }
      },
    ),
    FunctionTool(
      name: 'scrivi_email',
      description:
          'Prepara una email nel programma di posta dell\'utente, che la '
          'controlla e la invia lui.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'destinatario': {'type': 'string', 'description': 'indirizzo email'},
          'oggetto': {'type': 'string'},
          'testo': {'type': 'string'},
        },
        'required': ['destinatario', 'oggetto', 'testo'],
      },
      run: (i) => compose(
        '${i['destinatario'] ?? ''}',
        '${i['oggetto'] ?? ''}',
        '${i['testo'] ?? ''}',
      ),
    ),
  ];
}

/// A tiny IMAP conversation: tagged commands, replies read to the tag.
class _ImapSession {
  _ImapSession(this._socket) {
    _socket
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          (chunk) {
            _buffer.write(chunk);
            _check();
          },
          onError: _fail,
          onDone: () => _fail(const SocketException('connessione chiusa')),
        );
  }

  final Socket _socket;
  final _buffer = StringBuffer();
  Completer<String>? _waiting;
  RegExp? _end;
  var _tag = 0;

  void _fail(Object e) {
    final w = _waiting;
    if (w != null && !w.isCompleted) w.completeError(e);
  }

  void _check() {
    final w = _waiting, end = _end;
    if (w == null || end == null || w.isCompleted) return;
    final text = _buffer.toString();
    final m = end.firstMatch(text);
    if (m == null) return;
    _buffer.clear();
    if (m[1] == 'OK') {
      w.complete(text);
    } else {
      w.completeError(
        StateError(text.substring(m.start).split('\n').first.trim()),
      );
    }
  }

  Future<String> greeting() =>
      _expect(RegExp(r'^\* (OK|NO|BAD|BYE)', multiLine: true));

  Future<String> command(String cmd) {
    final tag = 'a${++_tag}';
    final f = _expect(RegExp('^$tag (OK|NO|BAD)', multiLine: true));
    _socket.write('$tag $cmd\r\n');
    return f;
  }

  Future<String> _expect(RegExp end) {
    final c = _waiting = Completer<String>();
    _end = end;
    _check();
    return c.future.timeout(const Duration(seconds: 20));
  }

  void close() => _socket.destroy();
}

/// Initiative from email: a new unread message becomes a signal (Aura
/// decides whether to say it now, later, or not at all).
class MailWatcher implements ContextSource {
  MailWatcher(
    this._mail, {
    this.every = const Duration(minutes: 5),
    this.onMail,
    this.onParcel,
  });

  final ImapMail _mail;
  final Duration every;

  /// Each new email, whole (deadlines become reminders).
  final Future<void> Function(String from, String subject, String text)? onMail;

  /// A courier email: its subject and text, to update followed parcels.
  final Future<void> Function(String subject, String text)? onParcel;

  @override
  SignalKind get kind => SignalKind.email;

  @override
  Future<bool> isAvailable() async {
    final c = await Connections.read(ImapMail.name);
    return (c?['email'] ?? '').isNotEmpty && (c?['password'] ?? '').isNotEmpty;
  }

  @override
  Stream<ContextSignal> get signals {
    late StreamController<ContextSignal> c;
    Timer? timer;
    Set<String>? seen;
    Future<void> check() async {
      try {
        final now = await _mail.unread(days: 1, limit: 20);
        final ids = {for (final m in now) '${m.from}|${m.subject}|${m.date}'};
        final before = seen;
        seen = ids;
        if (before == null) return; // first look: what was already there
        for (final (i, m) in now.indexed) {
          if (before.contains('${m.from}|${m.subject}|${m.date}')) continue;
          final read = onMail;
          if (read != null) {
            try {
              await read(m.from, m.subject, await _mail.readOne(i + 1));
            } catch (_) {}
          }
          // Courier news ("in consegna oggi") said as such.
          final parcel = LifeKit.parcelNews(m.from, m.subject);
          if (parcel != null) {
            if (onParcel case final f?) {
              try {
                await f(m.subject, await _mail.readOne(i + 1));
              } catch (_) {}
            }
            c.add(
              ContextSignal(
                kind: SignalKind.custom,
                at: DateTime.now(),
                summary: parcel,
                urgency: 0.7,
                sensitivity: Sensitivity.low,
                source: 'pc',
              ),
            );
            continue;
          }
          c.add(
            ContextSignal(
              kind: SignalKind.email,
              at: DateTime.now(),
              summary: 'Email da ${m.from}: ${m.subject}',
              urgency: 0.5,
              sensitivity: Sensitivity.medium,
              source: 'pc',
            ),
          );
        }
      } catch (_) {
        // Offline or wrong password: settings show it, try again later.
      }
    }

    c = StreamController<ContextSignal>(
      onListen: () {
        unawaited(check());
        timer = Timer.periodic(every, (_) => unawaited(check()));
      },
      onCancel: () => timer?.cancel(),
    );
    return c.stream;
  }
}
