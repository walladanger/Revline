import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

void _shareFile(String path) => SharePlus.instance.share(ShareParams(files: [XFile(path)]));

/// Share a drive file. A System data drive holds the raw adapter traffic and
/// the VIN, which otherwise stay on the phone, so it asks first.
Future<void> shareDrive(BuildContext context, String path, {required bool system, void Function(String path)? share}) async {
  final go = share ?? _shareFile;
  if (!system) {
    go(path);
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Share this drive?'),
      content: const Text(
        'It was recorded with system data, so it includes raw adapter traffic and your VIN. '
        'Only send it to someone you trust with both.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Share')),
      ],
    ),
  );
  if (ok == true) go(path);
}
