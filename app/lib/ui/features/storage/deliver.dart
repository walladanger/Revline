import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../data/services/drives/drive_io.dart';
import '../../../data/services/export/exporter.dart';

/// `12.4 MB`, `830 kB`, `0 B`.
String formatBytes(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).round()} kB';
  return '$bytes B';
}

/// Hands a finished export zip to the user. Phones: the share sheet (mail,
/// Drive, Files…). Desktop: a Save dialog, then a copy there; the zip also
/// stays in the Revline `exports` folder either way.
Future<void> deliverExport(BuildContext context, ExportResult r) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final name = p.basename(r.path);
  final summary = '${r.files} files, ${formatBytes(r.bytes)}';
  try {
    if (isDesktopPlatform) {
      final loc = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Zip', extensions: ['zip']),
        ],
      );
      if (loc == null) {
        messenger?.showSnackBar(
          SnackBar(content: Text('Kept in the exports folder: $name ($summary)')),
        );
        return;
      }
      if (p.normalize(loc.path) != p.normalize(r.path)) {
        await copyFileTo(r.path, loc.path);
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Saved $name ($summary)'),
          action: SnackBarAction(
            label: 'Show',
            onPressed: () => revealInFolder(loc.path),
          ),
        ),
      );
    } else {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(r.path)], subject: name),
      );
    }
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('Export saved in the exports folder, but: $e')));
  }
}
