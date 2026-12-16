import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../../data/repositories/simulator_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/ble_transport.dart';
import '../../../data/services/classic_transport.dart';
import '../../../data/services/net_pin.dart';
import '../../../data/services/platform/io_bits.dart';
import '../../../data/services/platform/serial_bits.dart';
import '../../../data/services/usb_otg.dart';
import '../../core/tokens.dart';
import 'connection_stages_view.dart';
import 'last_adapter.dart';
import 'transport_specs.dart';

enum _Tab { demo, ble, classic, wifi, usb }

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
bool get _isWindows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
bool get _isMac => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
bool get _isLinux => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

/// Test seams for the screenshot tests (desktop ports and the Wi-Fi finder
/// talk to real hardware otherwise).
@visibleForTesting
Future<List<DesktopPort>> Function() debugListDesktopPorts = listDesktopPorts;
@visibleForTesting
bool? debugDesktopSerial;
@visibleForTesting
Future<List<FoundWifiAdapter>> Function() debugFindWifi = findWifiAdapters;

bool get _desktopSerial => debugDesktopSerial ?? desktopSerialAvailable;

/// True when [host]:[port] is the local simulator endpoint. Loopback aliases
/// only match when the server itself is bound to loopback; a LAN-bound server
/// is reachable at its bind address alone.
@visibleForTesting
bool isLocalSimulatorTarget({
  required String host,
  required int port,
  required bool serverRunning,
  required int currentPort,
  required String currentBind,
}) {
  if (!serverRunning || port != currentPort) return false;
  final target = _normalizedHost(host);
  final bind = _normalizedHost(currentBind);
  return target == bind || (_isLoopbackHost(bind) && _isLoopbackHost(target));
}

String _normalizedHost(String host) => host.trim().toLowerCase().replaceAll('[', '').replaceAll(']', '');

bool _isLoopbackHost(String host) => host == 'localhost' || host == '127.0.0.1' || host == '::1';

Future<void> showConnectSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const ConnectSheet(),
    );

class ConnectSheet extends StatefulWidget {
  const ConnectSheet({super.key, this.showConnectionOnOpen = false});

  /// Opens directly on the live connection checklist (used by tests/deep links).
  final bool showConnectionOnOpen;

  @override
  State<ConnectSheet> createState() => _ConnectSheetState();
}

class _ConnectSheetState extends State<ConnectSheet> {
  _Tab tab = _Tab.demo;
  ObdProtocol? force;
  bool _protocolEdited = false;
  int? baud; // null = detect
  bool showOptions = false;
  late bool _showConnection = widget.showConnectionOnOpen;
  SharedPreferences? _prefs;
  LastAdapter? _last;

  // Bluetooth LE
  final _scanner = BleScanner();
  StreamSubscription<List<BleDevice>>? _scanSub;
  List<BleDevice> _ble = [];
  bool _scanning = false;
  String? _err;

  // Bluetooth Classic: Android paired list, or desktop Bluetooth COM ports.
  List<PairedDevice>? _paired;

  // USB: Android OTG devices, or desktop serial ports (also feeds desktop Bluetooth).
  List<OtgDevice>? _otg;
  List<DesktopPort>? _ports;
  Timer? _portPoll;
  StreamSubscription<Map<Object?, Object?>>? _otgSub;
  bool _asking = false;

  // Wi-Fi
  final _host = TextEditingController(text: '192.168.0.10');
  final _port = TextEditingController(text: '35000');
  bool _finding = false;
  List<FoundWifiAdapter>? _found;
  WifiInfo? _wifi;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      _prefs = p;
      final last = p.getString('lastTab');
      setState(() {
        _last = LastAdapter.load(p);
        _host.text = p.getString('wifiHost') ?? _host.text;
        _port.text = p.getString('wifiPort') ?? _port.text;
        final b = p.getInt('baudChoice');
        baud = baudChoices.contains(b) ? b : null;
      });
      if (last != null) {
        final t = _Tab.values.asNameMap()[last];
        if (t != null && _available(t)) _select(t);
      }
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _scanner.dispose();
    _portPoll?.cancel();
    _otgSub?.cancel();
    super.dispose();
  }

  bool _available(_Tab t) => switch (t) {
        _Tab.demo => true,
        _Tab.ble => true,
        _Tab.classic => _isAndroid || _desktopSerial,
        _Tab.wifi => platformHasIo,
        _Tab.usb => UsbOtg.available || _desktopSerial,
      };

  String _tabLabel(_Tab t) => switch (t) {
        _Tab.demo => 'Demo',
        _Tab.ble => 'Bluetooth LE',
        _Tab.classic => 'Bluetooth',
        _Tab.wifi => 'Wi-Fi',
        _Tab.usb => 'USB',
      };

  Future<void> _select(_Tab t) async {
    setState(() {
      tab = t;
      _err = null;
    });
    _prefs?.setString('lastTab', t.name);
    if (t == _Tab.ble) {
      await _startScan();
    } else {
      await _stopScan();
    }
    _portPoll?.cancel();
    _portPoll = null;
    if (t == _Tab.classic && _isAndroid && _paired == null) {
      try {
        final list = await listPairedClassic();
        if (mounted) setState(() => _paired = list);
      } catch (e) {
        if (mounted) setState(() => _err = 'Bluetooth: $e');
      }
    }
    final wantPorts = (t == _Tab.usb || t == _Tab.classic) && _desktopSerial;
    final wantOtg = t == _Tab.usb && UsbOtg.available;
    if (wantPorts || wantOtg) {
      await _refreshUsb();
      // Hot-plug: desktops have no event, so re-list every 2 s while visible.
      if (wantPorts) _portPoll = Timer.periodic(const Duration(seconds: 2), (_) => _refreshUsb());
      if (wantOtg && _otgSub == null && await UsbOtg.ready() && mounted) {
        _otgSub = UsbOtg.events.listen((e) {
          if (e['t'] == 'attached' || e['t'] == 'detached') _refreshUsb();
        });
      }
    }
    if (t == _Tab.wifi && _isAndroid) {
      final w = await NetPin.wifiInfo();
      if (mounted) setState(() => _wifi = w);
    }
  }

  Future<void> _refreshUsb() async {
    try {
      if (UsbOtg.available) {
        final l = await UsbOtg.list();
        if (mounted) setState(() => _otg = l);
      } else if (_desktopSerial) {
        final l = await debugListDesktopPorts();
        if (mounted) setState(() => _ports = l);
      }
    } catch (e) {
      if (mounted) setState(() => _err = 'USB: ${'$e'.split('\n').first}');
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

  void _go(TransportSpec spec, {LastAdapter? remember}) {
    _stopScan();
    final prefs = _prefs;
    final remembered = remember != null && prefs != null ? rememberAdapterOnSuccess(spec, remember, prefs) : spec;
    final repo = context.read<VehicleRepository>();
    setState(() => _showConnection = true);
    repo.connect(remembered);
  }

  Future<void> _goLast() async {
    final repo = context.read<VehicleRepository>();
    final (spec, problem) = await resolveLastAdapter(repo, force: _protocolEdited ? force ?? ObdProtocol.auto : null);
    if (!mounted) return;
    if (spec == null) {
      repo.recordDiscoveryFailure(problem ?? 'Adapter or port not found.');
      setState(() {
        _err = problem;
        _showConnection = true;
      });
      return;
    }
    _go(spec);
  }

  Future<void> _cancel() async {
    final repo = context.read<VehicleRepository>();
    await repo.disconnect(reason: 'Cancel tapped (connection screen)');
    if (mounted) setState(() => _showConnection = false);
  }

  Future<void> _copyDiagnostics(HandshakeAttemptSnapshot snapshot) async {
    await Clipboard.setData(ClipboardData(text: snapshot.formatDiagnosticsReport()));
  }

  Widget _lastCard(RevTokens t, LastAdapter last) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: _OptionCard(
          icon: Icons.history_rounded,
          title: last.label,
          subtitle: 'Last used · ${last.detail}',
          action: FilledButton(
            key: const ValueKey('reconnect-last'),
            onPressed: _goLast,
            child: const Text('Reconnect'),
          ),
        ),
      );

  Future<void> _goOtg(OtgDevice d) async {
    final prefs = _prefs;
    if (prefs == null || _asking) return;
    if (!d.supported) {
      setState(() => _err = '${d.label} (${d.vidPid}) is not a USB serial adapter Revline can drive.');
      return;
    }
    if (!d.permitted) {
      setState(() => _asking = true);
      final ok = await UsbOtg.requestPermission(d.id).catchError((Object _) => false);
      if (!mounted) return;
      setState(() => _asking = false);
      if (!ok) {
        setState(() => _err = 'USB access was not allowed. Tap the adapter again and choose Allow.');
        return;
      }
    }
    if (!mounted) return;
    _go(otgSpec(d, repo: context.read<VehicleRepository>(), prefs: prefs, baud: baud, force: force),
        remember: LastAdapter(kind: LastAdapterKind.otg, label: d.label, id: d.rememberKey));
  }

  void _goPort(DesktopPort p) {
    final prefs = _prefs;
    if (prefs == null) return;
    _go(desktopPortSpec(p, repo: context.read<VehicleRepository>(), prefs: prefs, baud: baud, force: force),
        remember: LastAdapter(
          kind: LastAdapterKind.port,
          label: p.label,
          id: p.path,
          rememberKey: p.rememberKey,
          bluetoothPort: p.kind == DesktopPortKind.bluetooth,
        ));
  }

  void _goWifi(String host, int port) {
    _prefs
      ?..setString('wifiHost', host)
      ..setString('wifiPort', '$port');
    SimulatorRepository? sim;
    try {
      sim = context.read<SimulatorRepository?>();
    } catch (_) {
      sim = null;
    }
    final localSim = sim != null &&
        isLocalSimulatorTarget(
          host: host,
          port: port,
          serverRunning: sim.serverRunning,
          currentPort: sim.currentPort,
          currentBind: sim.currentBind,
        );
    final label = localSim ? 'Simulator TCP $host:$port' : 'Wi-Fi $host';
    _go(
        TransportSpec(
          label,
          () => createWifiTransport(host, port),
          forceProtocol: force,
          isSimulated: localSim ? true : null,
        ),
        remember: LastAdapter(kind: LastAdapterKind.wifi, label: label, host: host, port: port));
  }

  Future<void> _find() async {
    setState(() {
      _finding = true;
      _found = null;
      _err = null;
    });
    try {
      final r = await debugFindWifi();
      if (!mounted) return;
      setState(() => _found = r);
      if (r.length == 1) {
        _host.text = r.first.host;
        _port.text = '${r.first.port}';
      }
    } catch (e) {
      if (mounted) setState(() => _err = 'Find: $e');
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = context.watch<VehicleRepository>();
    final snapshot = repo.handshake;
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
              Text(repo.isConnected ? 'Online' : 'Offline', style: TextStyle(color: t.muted)),
            ]),
            const SizedBox(height: 14),
            if (_showConnection) ...[
              _connectionView(t, repo, snapshot),
            ] else ...[
              if (_last != null) _lastCard(t, _last!),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final x in _Tab.values)
                  ChoiceChip(
                    label: Text(_tabLabel(x)),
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
                    'Leave protocol and speed on Detect unless detection fails.',
                    style: TextStyle(color: t.muted, height: 1.4)),
                const SizedBox(height: 12),
                DropdownButtonFormField<ObdProtocol?>(
                  initialValue: force,
                  isExpanded: true,
                  decoration: const InputDecoration(
                      labelText: 'Protocol',
                      helperText: 'MS-CAN and GMLAN require compatible hardware and use the Terminal.',
                      helperMaxLines: 2),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Detect')),
                    for (final p in ObdProtocol.values.where((p) => p != ObdProtocol.auto))
                      DropdownMenuItem(
                          value: p, child: Text(protocolMenuLabel(p), overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() {
                    force = v;
                    _protocolEdited = true;
                  }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: baud,
                  decoration: const InputDecoration(
                      labelText: 'USB / serial speed', helperText: 'Detect tries 38400, 115200, 9600 … and remembers what worked'),
                  items: [
                    for (final b in baudChoices) DropdownMenuItem(value: b, child: Text(b == null ? 'Detect' : '$b baud')),
                  ],
                  onChanged: (v) {
                    setState(() => baud = v);
                    if (v == null) {
                      _prefs?.remove('baudChoice');
                    } else {
                      _prefs?.setInt('baudChoice', v);
                    }
                  },
                ),
              ],
            ],
          ]),
        ),
      ),
    );
  }

  Widget _connectionView(RevTokens t, VehicleRepository repo, HandshakeAttemptSnapshot? snapshot) {
    if (snapshot == null) return _loading();
    final state = repo.state;
    final active = state == ConnState.connecting ||
        state == ConnState.reconnecting ||
        state == ConnState.waitingForCar;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Text(
            repo.status,
            key: const ValueKey('connect-status'),
            style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 15),
          ),
        ),
        Text('Attempt ${snapshot.attemptId}${snapshot.isReconnect ? ' · reconnect' : ''}',
            style: TextStyle(color: t.muted, fontSize: 12)),
      ]),
      const SizedBox(height: 10),
      ConnectionStagesChecklist(snapshot: snapshot),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (active)
          OutlinedButton.icon(
            key: const ValueKey('connect-cancel'),
            onPressed: _cancel,
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('Cancel'),
          ),
        if (state == ConnState.failed || state == ConnState.waitingForCar)
          FilledButton.icon(
            key: const ValueKey('connect-retry'),
            onPressed: repo.retry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        OutlinedButton.icon(
          key: const ValueKey('connect-copy-diagnostics'),
          onPressed: () => _copyDiagnostics(snapshot),
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text('Copy diagnostics'),
        ),
        if (state == ConnState.connected)
          FilledButton.icon(
            key: const ValueKey('connect-done'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('Done'),
          ),
        if (state == ConnState.idle || state == ConnState.failed)
          TextButton(
            key: const ValueKey('connect-back'),
            onPressed: () => setState(() => _showConnection = false),
            child: const Text('Back'),
          ),
      ]),
    ]);
  }

  Widget _hint(RevTokens t, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: TextStyle(color: t.muted, height: 1.4)),
      );

  Widget _empty(RevTokens t, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(text, style: TextStyle(color: t.muted, height: 1.4)),
      );

  Widget _loading() => const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()));

  Widget _body(RevTokens t) {
    switch (tab) {
      case _Tab.demo:
        return _OptionCard(
          icon: Icons.science_rounded,
          title: 'Demo car',
          subtitle: 'Built-in simulated ELM327 + turbo petrol engine on CAN 11/500. '
              'Same code path as a real adapter. 3 trouble codes to play with.',
          action: FilledButton(
            onPressed: () => _go(TransportSpec('Demo car', () => DemoTransport(), forceProtocol: force),
                remember: const LastAdapter(kind: LastAdapterKind.demo, label: 'Demo car')),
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
            _empty(t, kIsWeb ? 'Your browser will show its own device picker.' : 'Nothing yet. Make sure the adapter is powered.'),
          for (final d in _ble.take(12))
            _DeviceTile(
              icon: Icons.bluetooth_rounded,
              name: (d.name ?? '').isEmpty ? 'Unnamed device' : d.name!,
              detail: '${d.deviceId}${d.rssi == null ? '' : ' · ${d.rssi} dBm'}',
              highlight: _scanner.looksLikeObd(d),
              onTap: () {
                final prefs = _prefs;
                if (prefs == null) return;
                final dongle = _scanner.looksLikeBinaryDongle(d);
                _go(bleSpec(deviceId: d.deviceId, name: d.name ?? '', prefs: prefs, isDongle: dongle, force: force),
                    remember: LastAdapter(
                        kind: LastAdapterKind.ble,
                        label: (d.name ?? '').isEmpty ? d.deviceId : d.name!,
                        id: d.deviceId,
                        isDongle: dongle));
              },
            ),
        ]);
      case _Tab.classic:
        return _isAndroid ? _classicAndroid(t) : _classicDesktop(t);
      case _Tab.wifi:
        return _wifiBody(t);
      case _Tab.usb:
        return UsbOtg.available ? _usbAndroid(t) : _usbDesktop(t);
    }
  }

  Widget _classicAndroid(RevTokens t) {
    final list = _paired;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _hint(t, 'Pair the adapter in Android Bluetooth settings first (PIN is usually 1234 or 0000).'),
      if (list == null) _loading(),
      if (list != null && list.isEmpty) _empty(t, 'No paired devices.'),
      for (final d in list ?? <PairedDevice>[])
        _DeviceTile(
          icon: Icons.bluetooth_rounded,
          name: d.name,
          detail: d.address,
          highlight: d.looksLikeObd,
          onTap: () => _go(TransportSpec(d.name, () => ClassicObdTransport(address: d.address, name: d.name), forceProtocol: force),
              remember: LastAdapter(kind: LastAdapterKind.classic, label: d.name, id: d.address)),
        ),
    ]);
  }

  Widget _classicDesktop(RevTokens t) {
    final list = _ports?.where((p) => p.kind == DesktopPortKind.bluetooth).toList();
    final how = _isWindows
        ? 'Pair the adapter in Settings → Bluetooth & devices (PIN 1234 or 0000). Windows then gives it a COM port, '
            'listed here. The first connect can take a few seconds while Windows opens the link.'
        : _isMac
            ? 'Pair the adapter in System Settings → Bluetooth (PIN 1234 or 0000). macOS then lists it here.'
            : 'Pair the adapter, then give it a port: sudo rfcomm bind 0 <adapter address>. /dev/rfcomm0 then shows here.';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _hint(t, how),
      if (list == null) _loading(),
      if (list != null && list.isEmpty) _empty(t, 'No Bluetooth serial ports yet.'),
      for (final p in list ?? <DesktopPort>[])
        _DeviceTile(icon: Icons.bluetooth_rounded, name: p.label, detail: p.detail, highlight: p.likelyObd, onTap: () => _goPort(p)),
    ]);
  }

  Widget _usbAndroid(RevTokens t) {
    final list = _otg;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _hint(t, 'Plug the adapter into the phone or tablet with an OTG cable (USB-C or micro-USB to USB-A). '
          'Revline asks for access the first time. FTDI, CH340, CP210x, PL2303 and CDC adapters work, '
          'and so do KKL cables.'),
      if (_asking) _hint(t, 'Waiting for you to tap Allow…'),
      if (list == null) _loading(),
      if (list != null && list.isEmpty)
        _empty(t, 'Nothing plugged in. If the adapter is plugged in and still not listed, '
            'this phone may not support USB OTG, or OTG may be switched off in its settings.'),
      for (final d in list ?? <OtgDevice>[])
        _DeviceTile(
          icon: Icons.usb_rounded,
          name: d.label,
          detail: [
            if (d.chip.isNotEmpty) d.chip,
            d.vidPid,
            if (!d.supported) 'not a serial adapter',
            if (d.supported && !d.permitted) 'tap to allow access',
          ].join(' · '),
          highlight: d.supported && d.likelyObd,
          enabled: d.supported,
          onTap: () => _goOtg(d),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(onPressed: _refreshUsb, icon: const Icon(Icons.refresh_rounded), label: const Text('Refresh')),
      ),
    ]);
  }

  Widget _usbDesktop(RevTokens t) {
    final list = _ports?.where((p) => p.kind != DesktopPortKind.bluetooth).toList();
    final how = _isWindows
        ? 'Plug the adapter in. Windows installs the chip driver (FTDI, CH340, CP210x) and gives it a COM port. '
            'If it shows with a warning in Device Manager, install the chip maker\'s driver.'
        : _isLinux
            ? 'Plug the adapter in; it appears as /dev/ttyUSB* or /dev/ttyACM*. If it will not open, '
                'add yourself to the dialout group and log in again.'
            : 'Plug the adapter in; it appears as /dev/cu.usbserial-… (FTDI) or cu.wchusbserial… (CH340).';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _hint(t, how),
      if (list == null) _loading(),
      if (list != null && list.isEmpty) _empty(t, 'No USB serial ports. Plug the adapter in; this list refreshes by itself.'),
      for (final p in list ?? <DesktopPort>[])
        _DeviceTile(icon: Icons.usb_rounded, name: p.label, detail: p.detail, highlight: p.likelyObd, onTap: () => _goPort(p)),
    ]);
  }

  Widget _wifiBody(RevTokens t) {
    final w = _wifi;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _hint(
          t,
          w != null && !w.connected
              ? "This phone is not on Wi-Fi. Join the adapter's network (often \"WiFi_OBDII\") in Android settings, then come back."
              : "Join the adapter's Wi-Fi network first (often \"WiFi_OBDII\"). Most use 192.168.0.10 port 35000; "
                  'Find tries the usual addresses for you. For the desktop Vehicle Simulator, use 127.0.0.1 and the port from Simulator → Network Server (labelled SIMULATED).'),
      if (w != null && w.connected && !w.internet)
        _hint(t, 'On a Wi-Fi with no internet (normal for an adapter). Revline routes the adapter over it while connected.'),
      Row(children: [
        Expanded(flex: 3, child: TextField(controller: _host, decoration: const InputDecoration(labelText: 'Address'))),
        const SizedBox(width: 10),
        Expanded(
            flex: 2,
            child: TextField(controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port'))),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _finding ? null : _find,
            icon: _finding
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.travel_explore_rounded),
            label: Text(_finding ? 'Looking…' : 'Find'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton(
            onPressed: () => _goWifi(_host.text.trim(), int.tryParse(_port.text.trim()) ?? 35000),
            child: const Text('Connect'),
          ),
        ),
      ]),
      if (_found != null && _found!.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text('No adapter answered on the usual addresses. Check you are on its Wi-Fi, or enter the address from its manual.',
              style: TextStyle(color: t.muted, height: 1.4)),
        ),
      if (_found != null && _found!.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final f in _found!)
          _DeviceTile(
            icon: Icons.wifi_rounded,
            name: f.reply,
            detail: '${f.host}:${f.port}',
            highlight: true,
            onTap: () => _goWifi(f.host, f.port),
          ),
      ],
    ]);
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
  const _DeviceTile({
    required this.icon,
    required this.name,
    required this.detail,
    required this.onTap,
    this.highlight = false,
    this.enabled = true,
  });
  final IconData icon;
  final String name, detail;
  final VoidCallback onTap;
  final bool highlight, enabled;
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
        leading: Icon(highlight ? Icons.directions_car_rounded : icon, color: highlight ? t.accent : t.muted),
        title: Text(name, style: TextStyle(color: enabled ? t.text : t.muted, fontWeight: FontWeight.w600)),
        subtitle: Text(detail, style: TextStyle(color: t.muted, fontSize: 12)),
        trailing: Icon(Icons.chevron_right_rounded, color: t.muted),
      ),
    );
  }
}

/// Label for a protocol in the connect sheet's Protocol menu. J1939 can be
/// chosen (the adapter supports it) but Revline does not read trucks yet.
String protocolMenuLabel(ObdProtocol p) =>
    p.code.length > 1 ? p.description :
    p == ObdProtocol.j1939 ? '${p.code} · SAE J1939 trucks (not supported yet)' : '${p.code} · ${p.description}';


