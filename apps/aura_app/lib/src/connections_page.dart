import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/autostart.dart';
import 'adapters/connections.dart';
import 'adapters/home_assistant.dart';
import 'adapters/ics_calendar.dart';
import 'adapters/imap_mail.dart';
import 'adapters/traffic.dart';
import 'adapters/weather.dart';

/// Settings › Collegamenti (Windows): the user's own accounts, saved
/// encrypted on this PC, each with a test that says at once if it works.
class ConnectionsSection extends StatelessWidget {
  const ConnectionsSection({super.key, this.onChanged});

  /// Called after a change, so new sources start without a restart.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _AutostartTile(),
        ConnectionTile(
          key: const Key('conn-meteo'),
          name: Weather.name,
          title: 'Meteo',
          help: 'La tua città, per il meteo del buongiorno.',
          fields: const [('citta', 'Città', false)],
          save: (v) async => Weather().setTown(v['citta'] ?? ''),
          onChanged: onChanged,
        ),
        ConnectionTile(
          key: const Key('conn-calendario'),
          name: IcsCalendar.name,
          title: 'Calendario',
          help:
              'L\'indirizzo segreto in formato iCal del tuo calendario. '
              'Google Calendar: Impostazioni › il tuo calendario › '
              '"Indirizzo segreto in formato iCal". Outlook.com: '
              'Impostazioni › Calendari condivisi › Pubblica un calendario.',
          fields: const [('url', 'Indirizzo iCal (https://…)', false)],
          save: (_) => IcsCalendar().test(),
          onChanged: onChanged,
        ),
        ConnectionTile(
          key: const Key('conn-email'),
          name: ImapMail.name,
          title: 'Email',
          help:
              'Aura legge solo mittente e oggetto delle non lette, non '
              'invia nulla da sola. Serve una "password per le app": Gmail '
              'la crea in myaccount.google.com/apppasswords (con la verifica '
              'in due passaggi attiva).',
          fields: const [
            ('email', 'Indirizzo email', false),
            ('password', 'Password per le app', true),
            ('server', 'Server IMAP (facoltativo)', false),
          ],
          save: (_) => ImapMail().test(),
          onChanged: onChanged,
        ),
        ConnectionTile(
          key: const Key('conn-casa'),
          name: HomeAssistant.name,
          title: 'Casa (Home Assistant, Alexa, Google Home)',
          help:
              'Indirizzo del tuo Home Assistant e un token di accesso a '
              'lunga durata (Profilo › Sicurezza in Home Assistant). '
              'Alexa e Google Home non permettono ad altre app di comandare '
              'i loro dispositivi: aggiungili in Home Assistant '
              '(integrazioni "Alexa Media Player" e "Google Home" o quelle '
              'delle marche delle luci) e Aura li comanda da lì.',
          fields: const [
            ('url', 'Indirizzo (es. http://homeassistant.local:8123)', false),
            ('token', 'Token', true),
          ],
          save: (_) => HomeAssistant().test(),
          onChanged: onChanged,
        ),
        ConnectionTile(
          key: const Key('conn-traffico'),
          name: Traffic.name,
          title: 'Traffico in tempo reale',
          help:
              'Premi "Attiva traffico": si apre MyTomTom, accedi o '
              'registrati gratis (niente carta, circa 2.500 richieste al '
              'giorno) e copia la chiave API. Aura la prende dagli appunti, '
              'la cifra qui e la prova. Senza chiave Aura apre il percorso '
              'in Google Maps.',
          fields: const [('key', 'Chiave API TomTom', true)],
          save: (_) => Traffic().test(),
          auto: AutoKey(
            label: 'Attiva traffico (TomTom)',
            page: Traffic.keyPage,
            pattern: Traffic.keyPattern,
            field: 'key',
            check: (k) => Traffic().works(k),
          ),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _AutostartTile extends StatefulWidget {
  const _AutostartTile();

  @override
  State<_AutostartTile> createState() => _AutostartTileState();
}

class _AutostartTileState extends State<_AutostartTile> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    Autostart.isOn().then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    key: const Key('autostart'),
    title: const Text('Avvia Aura con Windows'),
    subtitle: const Text('Così ti dà il buongiorno appena accendi il PC.'),
    value: _on ?? false,
    onChanged: _on == null
        ? null
        : (v) async {
            await Autostart.set(v);
            await Connections.write(Autostart.choice, {'on': '$v'});
            if (mounted) setState(() => _on = v);
          },
  );
}

/// A key Aura sets up by itself: its page opens and the key is taken from
/// the clipboard as soon as the user copies it, then checked.
class AutoKey {
  const AutoKey({
    required this.label,
    required this.page,
    required this.pattern,
    required this.field,
    required this.check,
  });

  final String label;
  final String page;
  final RegExp pattern;

  /// The field the key is saved in.
  final String field;

  /// True when the service accepts the key.
  final Future<bool> Function(String key) check;
}

/// One account: its fields, Save (which also tests it) and Remove.
class ConnectionTile extends StatefulWidget {
  const ConnectionTile({
    super.key,
    required this.name,
    required this.title,
    required this.help,
    required this.fields,
    required this.save,
    this.auto,
    this.onChanged,
  });

  final String name;
  final String title;
  final String help;
  final AutoKey? auto;

  /// (key, label, secret).
  final List<(String, String, bool)> fields;

  /// Runs after saving: a short status for the user.
  final Future<String> Function(Map<String, String> values) save;
  final VoidCallback? onChanged;

  @override
  State<ConnectionTile> createState() => _ConnectionTileState();
}

class _ConnectionTileState extends State<ConnectionTile> {
  late final _controllers = {
    for (final f in widget.fields) f.$1: TextEditingController(),
  };
  bool _saved = false;
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    Connections.read(widget.name).then((v) {
      if (!mounted || v == null) return;
      setState(() {
        _saved = true;
        for (final f in widget.fields) {
          // Secrets are never shown again, only replaced.
          if (!f.$3) _controllers[f.$1]!.text = v[f.$1] ?? '';
        }
        _status = widget.name == Weather.name ? v['citta'] : 'Collegato.';
      });
    });
  }

  Timer? _watch;

  /// Opens the key page and watches the clipboard for up to 10 minutes. A
  /// copied text that looks like a key is tried first: only a key the
  /// service accepts is saved, then wiped from the clipboard.
  Future<void> _autoKey() async {
    final a = widget.auto!;
    if (!kIsWeb && Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', a.page]);
    }
    if (!mounted) return;
    setState(
      () => _status =
          'Si è aperta la pagina: accedi (o registrati gratis), apri le '
          'chiavi API e copia la chiave. Al resto penso io.',
    );
    _watch?.cancel();
    var left = 600;
    var last = '';
    var checking = false;
    _watch = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (checking) return;
      if (--left <= 0) {
        t.cancel();
        if (mounted) {
          setState(
            () => _status =
                'Non ho visto nessuna chiave copiata. Riprova quando vuoi.',
          );
        }
        return;
      }
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      final key = text == null ? null : a.pattern.firstMatch(text)?.group(0);
      if (key == null || key == last) return;
      last = key;
      checking = true;
      if (mounted) setState(() => _status = 'Chiave trovata, la provo…');
      final ok = await a.check(key);
      checking = false;
      if (!ok) {
        if (mounted) {
          setState(
            () => _status =
                'Quella chiave non funziona: copiane un\'altra (le chiavi '
                'nuove possono servire un minuto per attivarsi).',
          );
        }
        return;
      }
      t.cancel();
      final old = await Connections.read(widget.name) ?? const {};
      await Connections.write(widget.name, {...old, a.field: key});
      // The key does not stay in the clipboard.
      await Clipboard.setData(const ClipboardData(text: ''));
      widget.onChanged?.call();
      if (!mounted) return;
      setState(() {
        _saved = true;
        _status = 'Collegato.';
      });
    });
  }

  @override
  void dispose() {
    _watch?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _status = 'Provo…';
    });
    final old = await Connections.read(widget.name) ?? const {};
    final values = {
      for (final f in widget.fields)
        f.$1: _controllers[f.$1]!.text.trim().isEmpty && f.$3
            ? (old[f.$1] ?? '')
            : _controllers[f.$1]!.text.trim(),
    };
    String status;
    try {
      // The weather finds and saves the town itself.
      if (widget.name != Weather.name) {
        await Connections.write(widget.name, values);
      }
      status = await widget.save(values);
    } catch (e) {
      status = 'Non funziona: $e';
    }
    for (final f in widget.fields) {
      if (f.$3) _controllers[f.$1]!.clear();
    }
    widget.onChanged?.call();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _saved = true;
      _status = status;
    });
  }

  Future<void> _remove() async {
    await Connections.write(widget.name, null);
    for (final c in _controllers.values) {
      c.clear();
    }
    widget.onChanged?.call();
    if (mounted) {
      setState(() {
        _saved = false;
        _status = 'Rimosso.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      title: Text(widget.title),
      subtitle: Text(_status ?? (_saved ? 'Collegato.' : 'Non collegato.')),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        Text(widget.help, style: Theme.of(context).textTheme.bodySmall),
        if (widget.auto case final a? when !_saved) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            key: Key('${widget.name}-auto'),
            onPressed: _busy ? null : _autoKey,
            icon: const Icon(Icons.bolt),
            label: Text(a.label),
          ),
        ],
        for (final f in widget.fields)
          TextField(
            key: Key('${widget.name}-${f.$1}'),
            controller: _controllers[f.$1],
            obscureText: f.$3,
            decoration: InputDecoration(
              labelText: f.$2,
              hintText: f.$3 && _saved
                  ? 'salvata (scrivi per cambiarla)'
                  : null,
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            FilledButton(
              key: Key('${widget.name}-save'),
              onPressed: _busy ? null : _save,
              child: const Text('Salva e prova'),
            ),
            const SizedBox(width: 8),
            if (_saved)
              TextButton(
                onPressed: _busy ? null : _remove,
                child: const Text('Rimuovi'),
              ),
          ],
        ),
      ],
    );
  }
}
