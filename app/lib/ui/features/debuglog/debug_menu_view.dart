import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/log/capture_file.dart';
import '../../../data/services/storage/data_folder.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../storage/deliver.dart' show formatBytes;
import '../terminal/terminal_view.dart';
import 'debug_log_view.dart';
import 'log_file_view.dart';
import 'tp20_scan_view.dart';

Future<void> openDebugMenu(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(settings: const RouteSettings(name: 'Debugging & logging'), builder: (_) => const DebugMenuView()),
);

/// Opens Revline's ELM327 console as its own page.
Future<void> openTerminal(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    settings: const RouteSettings(name: 'Terminal'),
    builder: (_) => Scaffold(appBar: AppBar(title: const Text('Terminal')), body: const SafeArea(child: TerminalView())),
  ),
);

/// Settings → Debugging & logging (PROD-040.19): everything for finding out
/// what happened — the debug log, the diagnostics text, the TP2.0
/// verification scan, the terminal and its transcripts, and the recording
/// settings. Each lives only here (moved from Settings → Data, Behaviour and
/// More, Warwick 2026-12-13: "Move, no duplicates").
class DebugMenuView extends StatefulWidget {
  const DebugMenuView({super.key});

  @override
  State<DebugMenuView> createState() => _DebugMenuViewState();
}

class _DebugMenuViewState extends State<DebugMenuView> {
  /// Bumped after the Terminal closes, so a transcript saved there shows.
  int _transcriptsRev = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    Widget row(String key, IconData icon, String title, String sub, VoidCallback onTap) => ListTile(
          key: ValueKey(key),
          leading: Icon(icon, color: t.text),
          title: Text(title, style: TextStyle(color: t.text)),
          subtitle: Text(sub, style: TextStyle(color: t.muted)),
          trailing: Icon(Icons.chevron_right_rounded, color: t.muted),
          onTap: onTap,
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Debugging & logging')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        const SectionLabel('Debug log'),
        RevCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            row('debugMenu:log', Icons.receipt_long_outlined, 'Debug log', '${s.debugLevel.label} · view, export or clear',
                () => openDebugLog(context)),
            ListTile(
              key: const ValueKey('debugMenu:diagnostics'),
              leading: Icon(Icons.bug_report_outlined, color: t.text),
              title: Text('Copy diagnostics', style: TextStyle(color: t.text)),
              subtitle: Text('Connection state and recent events, to paste for support',
                  style: TextStyle(color: t.muted)),
              trailing: Icon(Icons.copy_rounded, color: t.muted, size: 20),
              onTap: () async {
                final v = context.read<VehicleRepository>();
                await Clipboard.setData(ClipboardData(text: v.diagnosticsReport()));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Diagnostics copied — paste it to support')),
                  );
                }
              },
            ),
          ]),
        ),
        const SectionLabel('Module scan'),
        RevCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: row('debugMenu:tp20', Icons.radar_rounded, 'TP2.0 scan & record',
              'Read-only scan of every module with a full capture', () => openTp20Scan(context)),
        ),
        const SectionLabel('Terminal'),
        RevCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            row('debugMenu:terminal', Icons.terminal_rounded, 'Terminal', 'Raw AT / OBD console', () async {
              await openTerminal(context);
              if (mounted) setState(() => _transcriptsRev++);
            }),
            _Transcripts(key: ValueKey(_transcriptsRev)),
          ]),
        ),
        const SectionLabel('Recording'),
        RevCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: SwitchListTile(
            key: const ValueKey('debugMenu:autoStop'),
            title: Text('Stop recording when the engine is off', style: TextStyle(color: t.text)),
            subtitle: Text(
                'After 5 minutes with the engine off and not moving, or the car not answering. '
                'Demo car: after 10 minutes with Revline off screen.',
                style: TextStyle(color: t.muted)),
            value: s.autoStopRecording,
            onChanged: s.setAutoStopRecording,
          ),
        ),
      ]),
    );
  }
}

/// Saved terminal transcripts (Terminal → Save transcript), newest first.
class _Transcripts extends StatefulWidget {
  const _Transcripts({super.key});

  @override
  State<_Transcripts> createState() => _TranscriptsState();
}

class _TranscriptsState extends State<_Transcripts> {
  Future<List<CaptureFile>>? _files;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final folder = context.read<DataFolder?>();
    _files ??= folder == null
        ? Future.value(const [])
        : listCaptureFiles(folder.dir(DataKind.terminal), prefix: 'terminal-', suffix: '.txt')
            .catchError((Object _) => const <CaptureFile>[]);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return FutureBuilder<List<CaptureFile>>(
      future: _files,
      builder: (context, snap) {
        final files = snap.data ?? const <CaptureFile>[];
        return ExpansionTile(
          key: const ValueKey('debugMenu:transcripts'),
          leading: Icon(Icons.description_outlined, color: t.text),
          title: Text('Terminal transcripts', style: TextStyle(color: t.text)),
          subtitle: Text(files.isEmpty ? 'None saved yet' : '${files.length} saved', style: TextStyle(color: t.muted)),
          children: [
            for (final f in files)
              ListTile(
                dense: true,
                title: Text(f.name, style: TextStyle(color: t.text)),
                subtitle: Text(formatBytes(f.bytes), style: TextStyle(color: t.muted)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LogFileView(path: f.path))),
              ),
          ],
        );
      },
    );
  }
}
