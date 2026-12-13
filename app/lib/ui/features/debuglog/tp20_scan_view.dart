import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/export/exporter.dart';
import '../../../data/services/log/capture_file.dart';
import '../../../data/services/log/scan_recorder.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../storage/deliver.dart' show deliverExport, formatBytes;
import 'debug_log_view.dart' show debugLogOf;
import 'log_file_view.dart';

Future<void> openTp20Scan(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(settings: const RouteSettings(name: 'TP2.0 scan & record'), builder: (_) => const Tp20ScanView()),
);

/// Settings → Debugging & logging → TP2.0 scan & record (PROD-040.18): the
/// verification scan in one tap, its capture file, and earlier captures.
class Tp20ScanView extends StatefulWidget {
  const Tp20ScanView({super.key});

  @override
  State<Tp20ScanView> createState() => _Tp20ScanViewState();
}

class _Tp20ScanViewState extends State<Tp20ScanView> {
  ScanCapture? _last;
  String? _error;
  bool _sharing = false;
  bool _starting = false;
  late Future<List<CaptureFile>> _files;

  ScanRecorder get _recorder => context.read<ScanRecorder>();

  @override
  void initState() {
    super.initState();
    _files = _list();
  }

  Future<List<CaptureFile>> _list() async {
    try {
      return await listCaptureFiles(await _recorder.dir());
    } catch (_) {
      return const [];
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
      _last = null;
    });
    try {
      final r = await _recorder.run();
      if (mounted) setState(() => _last = r);
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      // A failed run can still have written its capture.
      if (mounted) {
        setState(() {
          _starting = false;
          _files = _list();
        });
      }
    }
  }

  /// Zip of the capture (and the current debug log), redacted per the
  /// debug log's export settings.
  Future<void> _share(String path) async {
    final s = context.read<SettingsRepository>();
    final log = debugLogOf(context);
    setState(() => _sharing = true);
    try {
      final r = await context.read<Exporter>().exportDebugLogs(
        [path, ?log.currentPath],
        s.redactExports ? {...s.redactKinds} : const {},
      );
      if (mounted) await deliverExport(context, r);
    } catch (e) {
      if (mounted) setState(() => _error = 'Share failed: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final running = v.scanningModules || _recorder.running || _starting;
    final can = v.info?.protocol.isCan ?? false;
    final canStart = v.isConnected && can && !running && !_sharing;
    final hide = context.select<SettingsRepository, bool>((s) => s.redactExports);
    return Scaffold(
      appBar: AppBar(title: const Text('TP2.0 scan & record')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        RevCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Verification scan', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 6),
            Text(
              'Reads identification and fault memory from every module: UDS first, then VW TP2.0. '
              'Read-only: nothing is cleared or written.\n\n'
              'For the run the debug log goes to Verbose and every adapter command and reply is saved to its own '
              'capture file; the log level is put back afterwards.',
              style: TextStyle(color: t.muted, height: 1.4),
            ),
            const SizedBox(height: 10),
            Text(
              !v.isConnected
                  ? 'Connect the adapter with the ignition on (engine off) first.'
                  : !can
                      ? 'This car isn\'t on CAN: the module scan needs a CAN car.'
                      : 'Ready: ${v.adapterName.isEmpty ? 'adapter' : v.adapterName} connected.',
              key: const ValueKey('tp20scan:ready'),
              style: TextStyle(color: v.isConnected && can ? t.text : t.warn),
            ),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton.icon(
                key: const ValueKey('tp20scan:start'),
                onPressed: canStart ? _start : null,
                icon: const Icon(Icons.radar_rounded, size: 18),
                label: Text(running ? 'Scanning…' : 'Start scan & record'),
              ),
            ]),
            if (running) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: v.scanTotal == 0 ? null : v.scanDone / v.scanTotal),
              const SizedBox(height: 6),
              Text('${v.scanDone} of ${v.scanTotal} · ${v.scanStatus}', style: TextStyle(color: t.muted, fontSize: 12.5)),
              const SizedBox(height: 4),
              Text('Keep the screen on and Revline open.', style: TextStyle(color: t.muted, fontSize: 12.5)),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, key: const ValueKey('tp20scan:error'), style: TextStyle(color: t.warn)),
            ],
          ]),
        ),
        if (_last != null) ...[
          const SectionLabel('Result'),
          RevCard(
            key: const ValueKey('tp20scan:result'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_last!.found} of ${_last!.total} modules answered',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              Text('TP2.0: ${_last!.tp20Found} of ${_last!.tp20Tried} tried · ${_last!.seconds.toStringAsFixed(1)} s',
                  style: TextStyle(color: t.text)),
              if (_last!.error != null) Text(_last!.error!, style: TextStyle(color: t.warn)),
              const SizedBox(height: 4),
              Text('Codes → Control modules shows each module.', style: TextStyle(color: t.muted, fontSize: 12.5)),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                key: const ValueKey('tp20scan:share'),
                onPressed: _sharing ? null : () => _share(_last!.path),
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: Text(_sharing ? 'Preparing…' : 'Share capture + debug log'),
              ),
              const SizedBox(height: 4),
              Text(hide ? 'Personal details are hidden in the zip (Debug log → export settings).'
                  : 'Personal details (VIN) are not hidden: change it in Debug log → Export.',
                  style: TextStyle(color: t.muted, fontSize: 12)),
            ]),
          ),
        ],
        const SectionLabel('Earlier captures'),
        FutureBuilder<List<CaptureFile>>(
          future: _files,
          builder: (context, snap) {
            final files = snap.data ?? const <CaptureFile>[];
            if (files.isEmpty) {
              return RevCard(child: Text('None yet.', style: TextStyle(color: t.muted)));
            }
            return RevCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                for (final f in files)
                  ListTile(
                    title: Text(f.name, style: TextStyle(color: t.text, fontSize: 14)),
                    subtitle: Text(formatBytes(f.bytes), style: TextStyle(color: t.muted)),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => LogFileView(path: f.path),
                    )),
                    trailing: IconButton(
                      tooltip: 'Share',
                      icon: const Icon(Icons.ios_share_rounded),
                      onPressed: _sharing ? null : () => _share(f.path),
                    ),
                  ),
              ]),
            );
          },
        ),
      ]),
    );
  }
}
