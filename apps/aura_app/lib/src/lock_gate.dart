/// Covers the app until it is unlocked (fingerprint, face, PIN), when the
/// "Blocca l'app" setting is on; locks again after a while in background.
library;

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/app_lock.dart';

class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.memory, required this.child});
  final MemoryStore memory;
  final Widget child;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  final _lock = AppLock.instance;
  bool _locked = false;
  bool _asking = false;
  DateTime? _leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _check() async {
    if (!await _lock.appLocked(widget.memory)) return;
    if (!mounted) return;
    setState(() => _locked = true);
    await _ask();
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final ok = await _lock.unlock('Sblocca Aura');
    _asking = false;
    if (mounted && ok) setState(() => _locked = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = _leftAt == null
          ? Duration.zero
          : DateTime.now().difference(_leftAt!);
      _leftAt = null;
      if (away >= AppLock.grace && !_asking) {
        _lock.expire();
        _check();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      // The app keeps running underneath (voice, reminders): only the
      // screen is covered.
      ExcludeSemantics(excluding: _locked, child: widget.child),
      if (_locked)
        Positioned.fill(
          child: Material(
            key: const Key('lock-screen'),
            color: const Color(0xFF070A14),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.lock_outline,
                    size: 56,
                    color: Colors.white70,
                  ),
                  const SizedBox(height: 16),
                  const Text('Aura è bloccata', style: TextStyle(fontSize: 20)),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('unlock'),
                    onPressed: _ask,
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('Sblocca'),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

/// Settings: the two switches, shown only where the device can unlock.
class LockTile extends StatefulWidget {
  const LockTile({super.key, required this.memory});
  final MemoryStore memory;

  @override
  State<LockTile> createState() => _LockTileState();
}

class _LockTileState extends State<LockTile> {
  final _lock = AppLock.instance;
  bool? _supported;
  bool _app = false, _mem = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await _lock.supported();
    final a = await _lock.appLocked(widget.memory);
    final m = await _lock.memoryLocked(widget.memory);
    if (!mounted) return;
    setState(() {
      _supported = s;
      _app = a;
      _mem = m;
    });
  }

  Future<void> _set(String key, bool on) async {
    // Proves it works (and that it is you) before turning it on or off.
    if (!await _lock.unlock('Conferma con impronta, volto o PIN')) return;
    await _lock.set(widget.memory, key, on);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_supported != true) return const SizedBox.shrink();
    return Column(
      children: [
        SwitchListTile(
          key: const Key('lock-app'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Blocca l\'app'),
          subtitle: const Text(
            'Impronta, volto o PIN per aprire Aura; si richiude dopo 2 minuti '
            'in background. La voce continua a funzionare.',
          ),
          value: _app,
          onChanged: (v) => _set(AppLock.appKey, v),
        ),
        SwitchListTile(
          key: const Key('lock-memory'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Proteggi la memoria'),
          subtitle: const Text(
            'Impronta, volto o PIN per vedere cosa so di te, cosa ho imparato '
            'ed esportare i dati.',
          ),
          value: _mem,
          onChanged: (v) => _set(AppLock.memoryKey, v),
        ),
      ],
    );
  }
}
