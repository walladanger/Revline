import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../data/repositories/link_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/platform/io_bits.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/widgets/surfaces.dart';
import '../../shell.dart';

bool get _isMobile => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

class LinkView extends StatelessWidget {
  const LinkView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    if (!platformHasIo) {
      return const EmptyState(
        icon: Icons.devices_rounded,
        title: 'Link needs the installed app',
        body: 'Browsers can’t open local network sockets. Install Revline on your phone and computer to link them.',
      );
    }
    final host = _HostPanel();
    final client = _ClientPanel();
    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 0, 16, 32)), children: [
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'Stream your phone’s live data to a computer on the same Wi-Fi. No account, no cloud: the phone talks straight to the computer.',
          style: TextStyle(color: t.muted, height: 1.4),
        ),
      ),
      if (_isMobile) ...[client, host] else ...[host, client],
    ]);
  }
}

class _HostPanel extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final l = context.watch<LinkRepository>();
    final u = context.watch<SettingsRepository>().unitsHelper;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Use this device as the dashboard'),
      RevCard(
        child: !l.hosting
            ? Row(children: [
                Expanded(child: Text('Show a pairing code so a phone can connect.', style: TextStyle(color: t.text))),
                FilledButton(onPressed: l.startHosting, child: const Text('Start')),
              ])
            : Wrap(spacing: 24, runSpacing: 16, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                  child: QrImageView(data: l.qrPayload, size: 180, backgroundColor: Colors.white),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.label('Pairing code'), style: t.labelStyle),
                    Text(l.code, style: t.number(40, weight: FontWeight.w800).copyWith(letterSpacing: 4)),
                    const SizedBox(height: 10),
                    Text(t.label('Address'), style: t.labelStyle),
                    for (final a in l.addresses) SelectableText('$a : ${l.port}', style: t.number(16)),
                    if (l.addresses.isEmpty) Text('No network found. Is Wi-Fi on?', style: TextStyle(color: t.warn)),
                    const SizedBox(height: 10),
                    Text(
                      l.clients == 0 ? 'Waiting for a phone…' : '${l.clients} phone connected${l.remoteHz > 0 ? ' · ${l.remoteHz.toStringAsFixed(1)} Hz' : ''}',
                      style: TextStyle(color: l.clients == 0 ? t.muted : t.ok, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, children: [
                      FilledButton.icon(
                        onPressed: () => ShellNav.of(context).go(Section.dash),
                        icon: const Icon(Icons.dashboard_customize_rounded),
                        label: const Text('Open dash'),
                      ),
                      OutlinedButton(onPressed: l.stopHosting, child: const Text('Stop')),
                    ]),
                  ]),
                ),
              ]),
      ),
      if (l.remoteValues.isNotEmpty) ...[
        const SizedBox(height: 10),
        RevCard(
          child: Wrap(spacing: 22, runSpacing: 12, children: [
            for (final e in l.remoteValues.entries)
              if (pidById[e.key] != null)
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.label(pidById[e.key]!.label), style: t.labelStyle.copyWith(fontSize: 11)),
                  Text('${u.format(pidById[e.key]!, e.value)} ${u.unit(pidById[e.key]!)}', style: t.number(18)),
                ]),
          ]),
        ),
      ],
      if (l.error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(l.error!, style: TextStyle(color: t.danger))),
    ]);
  }
}

class _ClientPanel extends StatefulWidget {
  @override
  State<_ClientPanel> createState() => _ClientPanelState();
}

class _ClientPanelState extends State<_ClientPanel> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '35100');
  final _code = TextEditingController();
  bool _busy = false;

  Future<void> _connect(LinkRepository l) async {
    setState(() => _busy = true);
    await l.connectTo(_host.text.trim(), int.tryParse(_port.text) ?? 35100, _code.text.trim(),
        deviceName: defaultTargetPlatform.name);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _scan(LinkRepository l) async {
    final raw = await showDialog<String>(
      context: context,
      builder: (c) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 340,
          height: 400,
          child: Stack(children: [
            MobileScanner(
              onDetect: (cap) {
                final v = cap.barcodes.firstOrNull?.rawValue;
                if (v != null && LinkRepository.parseQr(v) != null) Navigator.of(c).pop(v);
              },
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(child: TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel'))),
            ),
          ]),
        ),
      ),
    );
    final p = raw == null ? null : LinkRepository.parseQr(raw);
    if (p == null) return;
    _host.text = p.$1;
    _port.text = '${p.$2}';
    _code.text = p.$3;
    await _connect(l);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final l = context.watch<LinkRepository>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Send this device’s data to a computer'),
      RevCard(
        child: l.linked
            ? Row(children: [
                Icon(Icons.link_rounded, color: t.ok),
                const SizedBox(width: 10),
                Expanded(child: Text('Linked to ${l.linkedTo}. Live data is streaming.', style: TextStyle(color: t.text))),
                OutlinedButton(onPressed: l.unlink, child: const Text('Unlink')),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_isMobile) ...[
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _scan(l),
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: const Text('Scan the QR on your computer'),
                  ),
                  const SizedBox(height: 12),
                  Text('or enter it by hand', textAlign: TextAlign.center, style: TextStyle(color: t.muted, fontSize: 12)),
                  const SizedBox(height: 8),
                ],
                Row(children: [
                  Expanded(flex: 3, child: TextField(controller: _host, decoration: const InputDecoration(labelText: 'Computer address', isDense: true))),
                  const SizedBox(width: 8),
                  Expanded(flex: 2, child: TextField(controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port', isDense: true))),
                ]),
                const SizedBox(height: 8),
                TextField(controller: _code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pairing code', isDense: true)),
                const SizedBox(height: 10),
                OutlinedButton(onPressed: _busy ? null : () => _connect(l), child: Text(_busy ? 'Linking…' : 'Link')),
              ]),
      ),
    ]);
  }
}
