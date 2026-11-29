import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/ble_transport.dart';
import '../../../data/services/classic_transport.dart';
import '../../../data/services/platform/io_bits.dart';
import '../../core/tokens.dart';

enum _Tab { demo, ble, classic, wifi, usb }

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

Future<void> showConnectSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const ConnectSheet(),
    );

class ConnectSheet extends StatefulWidget {
  const ConnectSheet({super.key});
  @override
  State<ConnectSheet> createState() => _ConnectSheetState();
}

class _ConnectSheetState extends State<ConnectSheet> {
  _Tab tab = _Tab.demo;
  ObdProtocol? force;
  bool showOptions = false;

  final _scanner = BleScanner();
  StreamSubscription<List<BleDevice>>? _scanSub;
  List<BleDevice> _ble = [];
  bool _scanning = false;
  String? _err;

  List<PairedDevice>? _paired;
  final _host = TextEditingController(text: '192.168.0.10');
  final _port = TextEditingController(text: '35000');

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final last = p.getString('lastTab');
      if (last != null && mounted) {
        final t = _Tab.values.asNameMap()[last];
        if (t != null && _available(t)) _select(t);
      }
      _host.text = p.getString('wifiHost') ?? _host.text;
      _port.text = p.getString('wifiPort') ?? _port.text;
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _scanner.dispose();
    super.dispose();
  }

  bool _available(_Tab t) => switch (t) {
        _Tab.demo => true,
        _Tab.ble => true,
        _Tab.classic => _isAndroid,
        _Tab.wifi => platformHasIo,
        _Tab.usb => false,
      };

  String _tabLabel(_Tab t) => switch (t) {
        _Tab.demo => 'Demo',
        _Tab.ble => 'Bluetooth LE',
        _Tab.classic => 'BT paired',
        _Tab.wifi => 'Wi-Fi',
        _Tab.usb => 'USB',
      };

  Future<void> _select(_Tab t) async {
    setState(() {
      tab = t;
      _err = null;
    });
    SharedPreferences.getInstance().then((p) => p.setString('lastTab', t.name));
    if (t == _Tab.ble) {
      await _startScan();
    } else {
      await _stopScan();
    }
    if (t == _Tab.classic && _paired == null) {
      try {
        final list = await listPairedClassic();
        if (mounted) setState(() => _paired = list);
      } catch (e) {
        if (mounted) setState(() => _err = 'Bluetooth: $e');
      }
    }
  }

  Future<void> _startScan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      _scanSub ??= _scanner.results.listen((l) => mounted ? setState(() => _ble = l) : null);
      await _scanner.start();
    } catch (e) {
      if (mounted) setState(() => _err = 'Bluetooth LE: ${'$e'.split('\n').first}');
    }
  }

  Future<void> _stopScan() async {
    if (!_scanning) return;
    await _scanner.stop();
    if (mounted) setState(() => _scanning = false);
  }

  void _go(TransportSpec spec) {
    _stopScan();
    context.read<VehicleRepository>().connect(spec);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Text('Connection', style: TextStyle(color: t.text, fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              Text(context.select<VehicleRepository, String>((v) => v.isConnected ? 'Online' : 'Offline'),
                  style: TextStyle(color: t.muted)),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final x in _Tab.values)
                ChoiceChip(
                  label: Text(_tabLabel(x) + (x == _Tab.usb ? ' (soon)' : '')),
                  selected: tab == x,
                  onSelected: _available(x) ? (_) => _select(x) : null,
                  selectedColor: t.accent.withValues(alpha: 0.18),
                  labelStyle: TextStyle(color: tab == x ? t.accent : (_available(x) ? t.text : t.muted)),
                ),
            ]),
            const SizedBox(height: 16),
            _body(t),
            if (_err != null) ...[
              const SizedBox(height: 12),
              Text(_err!, style: TextStyle(color: t.danger)),
            ],
            const SizedBox(height: 12),
            InkWell(
              onTap: () => setState(() => showOptions = !showOptions),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Icon(showOptions ? Icons.expand_more_rounded : Icons.chevron_right_rounded, color: t.muted),
                  Text('Setup & adapter options', style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
            if (showOptions) ...[
              Text('Plug the adapter in, turn the ignition on (engine off is fine), then pick it above. '
                  'Leave protocol on Detect unless detection fails.',
                  style: TextStyle(color: t.muted, height: 1.4)),
              const SizedBox(height: 12),
              DropdownButtonFormField<ObdProtocol?>(
                initialValue: force,
                decoration: const InputDecoration(labelText: 'Protocol'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Detect')),
                  for (final p in ObdProtocol.values.where((p) => p != ObdProtocol.auto && p.code != 'B' && p.code != 'C'))
                    DropdownMenuItem(value: p, child: Text('${p.code} · ${p.description}')),
                ],
                onChanged: (v) => setState(() => force = v),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _body(RevTokens t) {
    switch (tab) {
      case _Tab.demo:
        return _OptionCard(
          icon: Icons.science_rounded,
          title: 'Demo car',
          subtitle: 'Built-in simulated ELM327 + turbo petrol engine on CAN 11/500. '
              'Same code path as a real adapter. 3 trouble codes to play with.',
          action: FilledButton(
            onPressed: () => _go(TransportSpec('Demo car', () => DemoTransport(), forceProtocol: force)),
            child: const Text('Connect'),
          ),
        );
      case _Tab.ble:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text(
                _isIos
                    ? 'iPhone needs a BLE or Wi-Fi adapter (OBDLink CX, vLinker MC+/BLE, Veepeak BLE).'
                    : 'Looking for Bluetooth LE adapters…',
                style: TextStyle(color: t.muted),
              ),
            ),
            if (_scanning) SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent)),
          ]),
          const SizedBox(height: 10),
          if (_ble.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(kIsWeb ? 'Your browser will show its own device picker.' : 'Nothing yet. Make sure the adapter is powered.',
                  style: TextStyle(color: t.muted)),
            ),
          for (final d in _ble.take(12))
            _DeviceTile(
              name: (d.name ?? '').isEmpty ? 'Unnamed device' : d.name!,
              detail: '${d.deviceId}${d.rssi == null ? '' : ' · ${d.rssi} dBm'}',
              highlight: _scanner.looksLikeObd(d),
              onTap: () => _go(TransportSpec(d.name ?? d.deviceId,
                  () => BleObdTransport(deviceId: d.deviceId, name: d.name ?? ''),
                  forceProtocol: force, isDongle: _scanner.looksLikeBinaryDongle(d))),
            ),
        ]);
      case _Tab.classic:
        final list = _paired;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Pair the adapter in Android Bluetooth settings first (PIN is usually 1234 or 0000).',
              style: TextStyle(color: t.muted)),
          const SizedBox(height: 10),
          if (list == null) const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())),
          if (list != null && list.isEmpty) Text('No paired devices.', style: TextStyle(color: t.muted)),
          for (final d in list ?? <PairedDevice>[])
            _DeviceTile(
              name: d.name,
              detail: d.address,
              highlight: d.looksLikeObd,
              onTap: () => _go(TransportSpec(d.name, () => ClassicObdTransport(address: d.address, name: d.name), forceProtocol: force)),
            ),
        ]);
      case _Tab.wifi:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text("Join the adapter's Wi-Fi network first (often \"WiFi_OBDII\"). Most use 192.168.0.10 port 35000.",
              style: TextStyle(color: t.muted, height: 1.4)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(flex: 3, child: TextField(controller: _host, decoration: const InputDecoration(labelText: 'Address'))),
            const SizedBox(width: 10),
            Expanded(
                flex: 2,
                child: TextField(controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port'))),
          ]),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () {
              final host = _host.text.trim();
              final port = int.tryParse(_port.text.trim()) ?? 35000;
              SharedPreferences.getInstance().then((p) => p
                ..setString('wifiHost', host)
                ..setString('wifiPort', '$port'));
              _go(TransportSpec('Wi-Fi $host', () => createWifiTransport(host, port), forceProtocol: force));
            },
            child: const Text('Connect'),
          ),
        ]);
      case _Tab.usb:
        return Text('USB adapters are coming in v0.1.x.', style: TextStyle(color: t.muted));
    }
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({required this.icon, required this.title, required this.subtitle, required this.action});
  final IconData icon;
  final String title, subtitle;
  final Widget action;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: t.surfaceHigh,
        borderRadius: BorderRadius.circular(t.radius * 0.7),
        border: Border.all(color: t.outline),
      ),
      child: Row(children: [
        Icon(icon, color: t.accent, size: 30),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 16)),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(color: t.muted, height: 1.35)),
          ]),
        ),
        const SizedBox(width: 12),
        action,
      ]),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.name, required this.detail, required this.onTap, this.highlight = false});
  final String name, detail;
  final VoidCallback onTap;
  final bool highlight;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: t.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.radius * 0.6),
        side: BorderSide(color: highlight ? t.accent.withValues(alpha: 0.6) : t.outline),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(highlight ? Icons.directions_car_rounded : Icons.bluetooth_rounded, color: highlight ? t.accent : t.muted),
        title: Text(name, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
        subtitle: Text(detail, style: TextStyle(color: t.muted, fontSize: 12)),
        trailing: Icon(Icons.chevron_right_rounded, color: t.muted),
      ),
    );
  }
}
