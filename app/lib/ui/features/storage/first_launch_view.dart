import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/services/storage/data_folder.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'folder_choices.dart';

/// Shown once, before the app, until a data folder is chosen: where drives,
/// CSV logs, debug logs, exports and data packs go.
class FirstLaunchView extends StatefulWidget {
  const FirstLaunchView({super.key, required this.folder, required this.onDone});

  final DataFolder folder;
  final VoidCallback onDone;

  @override
  State<FirstLaunchView> createState() => _FirstLaunchViewState();
}

class _FirstLaunchViewState extends State<FirstLaunchView> {
  static final _log = RevLog.of('storage');

  late final Future<List<FolderChoice>> _choices = widget.folder.choices();
  String? _selected;
  bool _busy = false;

  Future<void> _pick() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Use this folder');
    if (dir == null || !mounted) return;
    setState(() => _selected = widget.folder.rootFor(dir));
  }

  Future<void> _continue(String root) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    _log.info('first launch: folder $root');
    await widget.folder.choose(root);
    final why = widget.folder.fallbackReason;
    final failed = widget.folder.lastMigration?.failed ?? const [];
    if (why != null) {
      messenger?.showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(why)));
    } else if (failed.isNotEmpty) {
      messenger?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text("${failed.length} older file${failed.length == 1 ? '' : 's'} couldn't be moved "
            'into the new folder and stayed where they were.'),
      ));
    }
    if (mounted) setState(() => _busy = false);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: FutureBuilder<List<FolderChoice>>(
              future: _choices,
              builder: (context, snap) {
                final choices = snap.data;
                final first = choices?.where((c) => !c.isPicker && c.writable).firstOrNull;
                final defaultPath =
                    choices?.where((c) => c.isDefault && c.writable).firstOrNull?.path ?? first?.path;
                final selected = _selected ?? defaultPath;
                return ListView(padding: const EdgeInsets.fromLTRB(20, 32, 20, 24), children: [
                  Icon(Icons.folder_special_outlined, size: 44, color: t.accent),
                  const SizedBox(height: 16),
                  Text('Where should Revline keep its files?',
                      style: TextStyle(color: t.text, fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(
                    'One Revline folder holds your drives, CSV logs, debug logs, exports and data packs. '
                    'Pick a place you can find later. You can change it in Settings → Storage.',
                    style: TextStyle(color: t.muted, height: 1.4),
                  ),
                  const SizedBox(height: 18),
                  if (choices == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (choices.isEmpty)
                    RevCard(child: Text('No folder is needed here.', style: TextStyle(color: t.muted)))
                  else
                    FolderChoiceList(
                      choices: choices,
                      selected: selected,
                      onSelect: (p) => setState(() => _selected = p),
                      onPick: _pick,
                    ),
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      key: const ValueKey('firstLaunch:continue'),
                      onPressed: _busy || choices == null || (choices.isNotEmpty && selected == null)
                          ? null
                          : () => _continue(selected ?? widget.folder.root),
                      child: _busy
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Continue'),
                    ),
                  ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }
}
