import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/agent_endpoint.dart';
import '../models/snapshot.dart';
import '../services/agent_api.dart';
import '../services/discovery_service.dart';
import '../state/providers.dart';
import '../theme/pulse_theme.dart';
import '../widgets/gauges.dart';
import 'dashboard_screen.dart';
import 'pin_dialog.dart';
import 'settings_screen.dart';

final agentApiProvider = Provider<AgentApi>((ref) => AgentApi());
final discoveryServiceProvider = Provider<DiscoveryService>((ref) => DiscoveryService());

/// Message for a failed pairing attempt.
String probeErrorText(ProbeResult r, String host, int port) => switch (r.outcome) {
      ProbeOutcome.ok => '',
      ProbeOutcome.wrongPin => 'Wrong PIN. Check the PIN in the agent\'s tray menu.',
      ProbeOutcome.versionMismatch =>
        'Update the agent: it uses data version ${r.agentVersion ?? '?'}, this app needs $kSchemaVersion.',
      ProbeOutcome.notFound => 'Agent not found at $host:$port'
          '${r.message == null ? '' : ' (${r.message})'}. Check that the agent is running, the phone '
          'is on the same network, and the PC\'s firewall allows TCP $port.',
    };

class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _found = <DiscoveredAgent>[];
  StreamSubscription<DiscoveredAgent>? _scan;
  bool _scanning = false;
  String? _scanError;
  String? _busyId;
  String? _error;

  final _host = TextEditingController();
  final _port = TextEditingController(text: '8765');
  final _pin = TextEditingController();

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  @override
  void dispose() {
    _scan?.cancel();
    _host.dispose();
    _port.dispose();
    _pin.dispose();
    super.dispose();
  }

  void _startScan() {
    _scan?.cancel();
    setState(() {
      _found.clear();
      _scanning = true;
      _scanError = null;
    });
    _scan = ref.read(discoveryServiceProvider).scan().listen(
          (a) => setState(() {
            if (!_found.any((f) => f.id == a.id)) _found.add(a);
          }),
          onError: (Object e) => setState(() => _scanError = '$e'),
          onDone: () {
            if (mounted) setState(() => _scanning = false);
          },
        );
  }

  Future<void> _pair({
    required String name,
    required String host,
    required int port,
    required bool pinRequired,
    String? knownPin,
  }) async {
    final id = '$host:$port';
    var pin = knownPin ?? '';
    String? pinError;
    while (true) {
      if (pinRequired && (pin.isEmpty || pinError != null)) {
        if (!mounted) return;
        final entered = await showPinDialog(context, pcName: name, error: pinError);
        if (entered == null || !mounted) return;
        pin = entered;
      }
      setState(() {
        _busyId = id;
        _error = null;
      });
      final result = await ref.read(agentApiProvider).probe(host, port, pin);
      if (!mounted) return;
      setState(() => _busyId = null);
      if (result.outcome == ProbeOutcome.wrongPin) {
        pinRequired = true;
        pinError = 'Wrong PIN';
        continue;
      }
      if (!result.ok) {
        setState(() => _error = probeErrorText(result, host, port));
        return;
      }
      final pc = PairedPc(name: result.info?.name ?? name, host: host, port: port, pin: pin);
      ref.read(pairedPcsProvider.notifier).remember(pc);
      ref.read(connectionProvider.notifier).connect(pc);
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => DashboardScreen(pc: pc)));
      return;
    }
  }

  void _connectManual() {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 8765;
    if (host.isEmpty) {
      setState(() => _error = 'Enter the PC\'s IP address (shown in the agent\'s tray menu).');
      return;
    }
    _pair(name: host, host: host, port: port, pinRequired: _pin.text.isEmpty, knownPin: _pin.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final paired = ref.watch(pairedPcsProvider);
    final pairedIds = {for (final p in paired) p.id};
    return Scaffold(
      appBar: AppBar(
        title: const Text('PC Pulse'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (_error != null)
            Card(
              color: t.levels.crit.withValues(alpha: 0.15),
              child: ListTile(
                leading: Icon(Icons.error_outline_rounded, color: t.levels.crit),
                title: Text(_error!),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _error = null)),
              ),
            ),
          _SectionTitle(
            'On this network',
            trailing: _scanning
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : TextButton.icon(onPressed: _startScan, icon: const Icon(Icons.refresh), label: const Text('Scan')),
          ),
          if (_found.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _scanning
                    ? 'Looking for PCs running the PC Pulse agent…'
                    : _scanError != null
                        ? 'Scan failed: $_scanError'
                        : 'No PC answered. Check the agent is running and on the same Wi-Fi, or add it by address below.',
                style: smallStyle(context, size: 14),
              ),
            ),
          for (final a in _found)
            _PcTile(
              icon: a.host == '127.0.0.1' ? Icons.computer_rounded : Icons.desktop_windows_rounded,
              title: a.host == '127.0.0.1' ? '${a.name} (this PC)' : a.name,
              subtitle: '${a.host}:${a.port}${pairedIds.contains(a.id) ? '  ·  paired' : ''}'
                  '${a.v != kSchemaVersion ? '  ·  needs agent update' : ''}',
              busy: _busyId == a.id,
              onTap: () {
                final known = paired.where((p) => p.id == a.id).firstOrNull;
                _pair(name: a.name, host: a.host, port: a.port, pinRequired: a.pinRequired, knownPin: known?.pin);
              },
            ),
          if (paired.isNotEmpty) ...[
            const _SectionTitle('Paired PCs'),
            for (final p in paired)
              _PcTile(
                icon: Icons.link_rounded,
                title: p.name,
                subtitle: '${p.host}:${p.port}',
                busy: _busyId == p.id,
                onTap: () => _pair(name: p.name, host: p.host, port: p.port, pinRequired: p.pin.isNotEmpty, knownPin: p.pin),
              ),
          ],
          const _SectionTitle('Add by address'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _host,
                      decoration: const InputDecoration(labelText: 'IP address or host', hintText: '192.168.1.20'),
                      keyboardType: TextInputType.url,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _port,
                      decoration: const InputDecoration(labelText: 'Port'),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: _pin,
                  decoration: const InputDecoration(labelText: 'PIN (leave empty if switched off)'),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _busyId == null ? _connectManual : null,
                    icon: const Icon(Icons.login_rounded),
                    label: const Text('Connect'),
                  ),
                ),
              ]),
            ),
          ),
          if (Platform.isWindows) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => _pair(name: 'This PC', host: '127.0.0.1', port: 8765, pinRequired: true),
              icon: const Icon(Icons.computer_rounded),
              label: const Text('Connect to the agent on this PC'),
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Row(children: [
          Expanded(
            child: Text(text.toUpperCase(),
                style: smallStyle(context, size: 12, weight: FontWeight.w800).copyWith(letterSpacing: 1.4)),
          ),
          ?trailing,
        ]),
      );
}

class _PcTile extends StatelessWidget {
  const _PcTile({required this.icon, required this.title, required this.subtitle, required this.onTap, this.busy = false});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          child: ListTile(
            leading: Icon(icon, color: PulseTheme.of(context).accent),
            title: Text(title),
            subtitle: Text(subtitle),
            trailing: busy
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chevron_right_rounded),
            onTap: busy ? null : onTap,
          ),
        ),
      );
}
