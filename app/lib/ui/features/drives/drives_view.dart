import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/drive_library.dart';
import '../../../data/services/drives/drive_io.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../../../data/repositories/settings_repository.dart';
import 'quality_badge.dart';
import 'share_drive.dart';
import 'drive_chart.dart' show formatElapsed;
import 'drive_viewer.dart';
import '../storage/storage_view.dart' show openStorage;

/// Drives: the history of recorded drives (left) and the viewer (right).
/// On a phone the list opens each drive full screen.
class DrivesView extends StatefulWidget {
  const DrivesView({super.key});
  @override
  State<DrivesView> createState() => _DrivesViewState();
}

class _DrivesViewState extends State<DrivesView> {
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    // Pick up files copied into the folder since last time.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<DriveLibrary>().refresh();
    });
  }

  Future<void> _import(List<String> paths) async {
    if (paths.isEmpty) return;
    final lib = context.read<DriveLibrary>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final (ok, problems) = await lib.importFiles(paths);
    final msg = [if (ok.isNotEmpty) 'Added ${ok.length} drive${ok.length == 1 ? '' : 's'}.', ...problems].join('\n');
    if (msg.isNotEmpty) messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openDialog() async {
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Revline drives', extensions: ['revline', 'csv']),
      ],
    );
    await _import([for (final f in files) f.path]);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final lib = context.watch<DriveLibrary>();
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        Widget body;
        if (wide) {
          body = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 300,
                child: _LibraryPane(onOpen: _openDialog, onTap: lib.open, selected: lib.openPath),
              ),
              VerticalDivider(width: 1, color: t.outline),
              Expanded(
                child: lib.openPath == null
                    ? _Placeholder(empty: lib.entries.isEmpty && lib.loadedOnce, onOpen: _openDialog)
                    : DriveViewer(path: lib.openPath!),
              ),
            ],
          );
        } else {
          body = _LibraryPane(
            onOpen: isDesktopPlatform ? _openDialog : null,
            selected: null,
            onTap: (p) {
              lib.open(p);
              Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'Drive viewer'), builder: (_) => DriveViewerPage(path: p)));
            },
          );
        }
        if (!isDesktopPlatform) return body;
        return DropTarget(
          onDragEntered: (_) => setState(() => _dragging = true),
          onDragExited: (_) => setState(() => _dragging = false),
          onDragDone: (d) {
            setState(() => _dragging = false);
            _import([for (final f in d.files) f.path]);
          },
          child: Stack(
            children: [
              Positioned.fill(child: body),
              if (_dragging)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      margin: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: t.selection.withValues(alpha: 0.08),
                        border: Border.all(color: t.selection, width: 2),
                        borderRadius: BorderRadius.circular(t.radius),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.file_download_outlined, size: 44, color: t.selection),
                            const SizedBox(height: 10),
                            Text(
                              'Drop .revline or .csv files to add them',
                              style: TextStyle(color: t.text, fontSize: 17, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Phone: one drive full screen.
class DriveViewerPage extends StatelessWidget {
  const DriveViewerPage({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(title: const Text('Drive'), backgroundColor: t.bg, foregroundColor: t.text, elevation: 0),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, box) => DriveViewer(path: path, compact: box.maxWidth < 700),
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.empty, required this.onOpen});
  final bool empty;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.stacked_line_chart_rounded,
    title: empty ? 'No drives yet' : 'Pick a drive',
    body: empty
        ? 'Record on the phone (● Record while connected), share the .revline file to this PC, then drop it on this window or use Open…\n'
              'Drives recorded here on the desktop show up on their own.'
        : 'Choose a drive on the left. Compare overlays a second drive, dashed, on the same strips.',
    action: empty
        ? FilledButton.icon(onPressed: onOpen, icon: const Icon(Icons.folder_open_rounded), label: const Text('Open…'))
        : null,
  );
}

class _LibraryPane extends StatelessWidget {
  const _LibraryPane({required this.onOpen, required this.onTap, required this.selected});
  final VoidCallback? onOpen;
  final void Function(String path) onTap;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final lib = context.watch<DriveLibrary>();
    final groups = lib.groups;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Drives',
                  style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              if (lib.loading) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent)),
              IconButton(
                tooltip: 'Refresh',
                onPressed: lib.loading ? null : lib.refresh,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
              if (onOpen != null)
                Padding(
                  padding: const EdgeInsets.only(left: 2, right: 2),
                  child: FilledButton.tonalIcon(
                    onPressed: onOpen,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Open…'),
                  ),
                ),
              if (!kIsWeb) _FolderMenu(lib: lib),
            ],
          ),
        ),
        FutureBuilder<String>(
          future: lib.dir(),
          builder: (context, snap) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              snap.data == null ? '' : (lib.usingDefaultDir ? 'Folder: ${snap.data}' : 'Your folder: ${snap.data}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.muted, fontSize: 11.5),
            ),
          ),
        ),
        if (lib.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(lib.error!, style: TextStyle(color: t.danger, fontSize: 13)),
          ),
        Expanded(
          child: groups.isEmpty
              ? (lib.loadedOnce
                    ? EmptyState(
                        icon: Icons.route_outlined,
                        title: 'No drives yet',
                        body: isDesktopPlatform
                            ? 'Drop .revline files here or use Open….'
                            : 'Connect, tap ● Record, drive, then stop. Each drive is kept here with its codes and readiness.',
                      )
                    : const SizedBox())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
                  children: [
                    for (final g in groups) ...[
                      SectionLabel(g.label),
                      for (final e in g.entries)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: _DriveTile(e: e, selected: e.path == selected, onTap: () => onTap(e.path)),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _FolderMenu extends StatelessWidget {
  const _FolderMenu({required this.lib});
  final DriveLibrary lib;
  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'Drives folder',
    onSelected: (k) async {
      if (k == 'storage') {
        await openStorage(context);
      } else if (k == 'pick') {
        final dir = await getDirectoryPath(confirmButtonText: 'Use this folder');
        if (dir != null) await lib.setDir(dir);
      } else if (k == 'default') {
        await lib.setDir(null);
      } else if (k == 'show') {
        final d = await lib.dir();
        await ensureDir(d);
        await openFolder(d);
      }
    },
    // Phones: the folder lives in Settings → Storage. Desktop also keeps its
    // own drives-folder choice.
    itemBuilder: (_) => [
      if (isDesktopPlatform) ...[
        const PopupMenuItem(value: 'show', child: Text('Show folder')),
        const PopupMenuItem(value: 'pick', child: Text('Use another folder…')),
        if (!lib.usingDefaultDir) const PopupMenuItem(value: 'default', child: Text('Back to the default folder')),
        const PopupMenuDivider(),
      ],
      const PopupMenuItem(value: 'storage', child: Text('Storage settings…')),
    ],
  );
}

class _DriveTile extends StatelessWidget {
  const _DriveTile({required this.e, required this.selected, required this.onTap});
  final DriveEntry e;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = e.summary;
    final lib = context.read<DriveLibrary>();
    final comparing = lib.comparePath == e.path;
    final line2 = s.error != null
        ? s.error!
        : [formatElapsed(s.duration), '${s.channelCount} ch', if (s.adapter.isNotEmpty) s.adapter].join(' · ');
    return GestureDetector(
      onSecondaryTapDown: (d) => _menu(context, d.globalPosition),
      child: RevCard(
        selected: selected,
        onTap: s.error != null ? null : onTap,
        onLongPress: () => _menu(context, null),
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    driveTitle(s.started),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    line2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: s.error != null ? t.danger : t.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (comparing)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Icon(Icons.compare_arrows_rounded, size: 18, color: t.accent2),
              ),
            if (s.quality != null)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: QualityBadge(q: s.quality, greenPct: context.select<SettingsRepository, int>((x) => x.greenPct)),
              ),
            if ((s.codeCount ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Pill(label: '${s.codeCount}', icon: Icons.warning_amber_rounded, color: t.danger),
              ),
            if (!s.complete && s.error == null)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Icon(Icons.content_cut_rounded, size: 16, color: t.warn),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, Offset? at) async {
    final lib = context.read<DriveLibrary>();
    final box = context.findRenderObject() as RenderBox?;
    final pos = at ?? (box == null ? Offset.zero : box.localToGlobal(box.size.center(Offset.zero)));
    final canCompare = lib.openPath != null && lib.openPath != e.path && e.summary.error == null;
    final k = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        PopupMenuItem(value: 'open', enabled: e.summary.error == null, child: const Text('Open')),
        if (canCompare)
          PopupMenuItem(
            value: 'compare',
            child: Text(lib.comparePath == e.path ? 'Stop comparing' : 'Compare with the open drive'),
          ),
        if (isDesktopPlatform) const PopupMenuItem(value: 'show', child: Text('Show in folder')),
        if (!isDesktopPlatform) const PopupMenuItem(value: 'share', child: Text('Share drive file')),
      ],
    );
    switch (k) {
      case 'open':
        onTap();
      case 'compare':
        lib.compare(lib.comparePath == e.path ? null : e.path);
      case 'show':
        await revealInFolder(e.path);
      case 'share':
        if (context.mounted) await shareDrive(context, e.path, system: e.summary.system);
    }
  }
}
