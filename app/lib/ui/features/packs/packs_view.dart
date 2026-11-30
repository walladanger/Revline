import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

Future<void> openDataPacks(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'Data packs'), builder: (_) => const DataPacksView()));

Future<void> openReference(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'Reference'), builder: (_) => const ReferenceView()));

String _mb(int bytes) => bytes >= 1e6 ? '${(bytes / 1e6).toStringAsFixed(1)} MB' : '${(bytes / 1e3).round()} kB';

void _snack(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

Future<void> installFromFile(BuildContext context) async {
  final packs = context.read<PackRepository>();
  // No extension filter: Android's picker greys out unknown types like .pack.
  final file = await openFile();
  if (file == null || !context.mounted) return;
  try {
    final meta = await packs.installBytes(await file.readAsBytes());
    if (context.mounted) _snack(context, 'Installed ${meta.title} pack (${meta.version})');
  } catch (e) {
    if (context.mounted) _snack(context, '$e'.replaceFirst('PackFormatException: ', ''));
  }
}

Future<void> _addSource(BuildContext context) async {
  final ctl = TextEditingController();
  final url = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Add source or link'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: '192.168.1.20:8765  ·  https://…/revline-vag.pack'),
        ),
        const SizedBox(height: 10),
        const Text(
          'A source is any folder with a Revline index.json — your desktop (serve-packs.bat), your NAS or a private '
          'server — and offers updates. A link straight to a .pack file (also Google Drive, Dropbox or GitHub share '
          'links) installs that one file. Keep personal-use packs on private storage.',
          style: TextStyle(fontSize: 12.5),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Add')),
      ],
    ),
  );
  if (url == null || url.trim().isEmpty || !context.mounted) return;
  final repo = context.read<PackRepository>();
  if (PackRepository.looksLikePackLink(url)) {
    try {
      final m = await repo.installFromLink(url);
      if (context.mounted) _snack(context, 'Installed ${m.title} pack (${m.version})');
    } catch (e) {
      if (context.mounted) _snack(context, '$e'.replaceFirst('PackFormatException: ', ''));
    }
    return;
  }
  try {
    final s = await repo.addSource(url);
    if (context.mounted) _snack(context, 'Added ${s.name.isEmpty ? s.url : s.name}: ${s.packs.length} packs');
  } catch (e) {
    if (context.mounted) _snack(context, '$e'.replaceFirst('PackFormatException: ', ''));
  }
}

Future<void> _download(BuildContext context, PackSource s, PackMeta p) async {
  try {
    final m = await context.read<PackRepository>().download(s, p);
    if (context.mounted) _snack(context, 'Installed ${m.title} pack (${m.version})');
  } catch (e) {
    if (context.mounted) _snack(context, 'Download failed: ${'$e'.replaceFirst('PackFormatException: ', '')}');
  }
}

class DataPacksView extends StatelessWidget {
  const DataPacksView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final packs = context.watch<PackRepository>();
    final suggestion = packs.suggestion;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Data packs'),
        actions: [
          IconButton(tooltip: 'Check sources for updates', onPressed: packs.refreshSources, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: !packs.supported
          ? const EmptyState(icon: Icons.inventory_2_outlined, title: 'Not available here', body: 'Data packs need the phone or desktop app.')
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Text(
                'Packs add make-specific knowledge: fault-code wording, model names, adaptation, output-test and coding names. '
                'Revline picks the right pack from the connected car’s VIN.',
                style: TextStyle(color: t.muted, height: 1.4),
              ),
              const SizedBox(height: 12),
              if (suggestion != null) ...[
                RevCard(
                  highlight: t.selection,
                  child: Row(children: [
                    Icon(Icons.directions_car_outlined, color: t.text),
                    const SizedBox(width: 12),
                    Expanded(child: Text('${suggestion.$2.title} pack is available for this car.', style: TextStyle(color: t.text))),
                    _DownloadButton(source: suggestion.$1, meta: suggestion.$2, label: 'Download'),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              const SectionLabel('Installed'),
              if (packs.loading) const LinearProgressIndicator(),
              if (packs.installed.isEmpty && !packs.loading)
                RevCard(child: Text('No packs yet. Add a source below or install a downloaded .pack file.', style: TextStyle(color: t.muted))),
              for (final p in packs.installed.values) ...[
                _InstalledTile(pack: p),
                const SizedBox(height: 10),
              ],
              Row(children: [
                OutlinedButton.icon(onPressed: () => installFromFile(context), icon: const Icon(Icons.file_open_outlined), label: const Text('Install from file')),
                const SizedBox(width: 10),
                if (packs.installed.isNotEmpty)
                  OutlinedButton.icon(onPressed: () => openReference(context), icon: const Icon(Icons.search_rounded), label: const Text('Browse reference')),
              ]),
              const SizedBox(height: 8),
              const SectionLabel('Sources'),
              for (final s in packs.sources) ...[
                _SourceCard(source: s),
                const SizedBox(height: 10),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: packs.linkBusy
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(children: [
                          Expanded(child: LinearProgressIndicator(value: packs.linkProgress)),
                          const SizedBox(width: 10),
                          Text('Downloading pack…', style: TextStyle(color: t.muted, fontSize: 13)),
                        ]),
                      )
                    : TextButton.icon(
                        onPressed: () => _addSource(context), icon: const Icon(Icons.add_rounded), label: const Text('Add source or link')),
              ),
              if (packs.lastError != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(packs.lastError!, style: TextStyle(color: t.danger))),
            ]),
    );
  }
}

class _InstalledTile extends StatelessWidget {
  const _InstalledTile({required this.pack});
  final InstalledPack pack;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = context.watch<PackRepository>();
    final m = pack.meta;
    final isActive = identical(repo.active, pack);
    final update = repo.updateFor(m.id);
    final c = m.counts;
    final summary = [
      if ((c['dtc'] ?? 0) > 0) '${c['dtc']} make codes',
      if ((c['obd_dtc'] ?? 0) > 0) '${c['obd_dtc']} generic codes',
      if ((c['adaptation'] ?? 0) > 0) '${c['adaptation']} adaptations',
      if ((c['actuator'] ?? 0) > 0) '${c['actuator']} output tests',
      if ((c['coding'] ?? 0) > 0) '${c['coding']} coding names',
      if ((c['models'] ?? 0) > 0) '${c['models']} models',
    ].join(' · ');
    return RevCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(m.title, style: TextStyle(color: t.text, fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          if (isActive) Pill(label: repo.activeMatchesVin ? 'This car' : 'Active', icon: Icons.check_rounded, color: t.accent),
        ]),
        const SizedBox(height: 4),
        Text('${m.make} · version ${m.version} · ${_mb(pack.bytes)}', style: TextStyle(color: t.muted, fontSize: 13)),
        if (summary.isNotEmpty) Text(summary, style: TextStyle(color: t.muted, fontSize: 13)),
        if (m.brands.isNotEmpty) Text(m.brands.join(', '), style: TextStyle(color: t.muted, fontSize: 12.5)),
        if (m.notice.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(m.notice, style: TextStyle(color: t.muted, fontSize: 12, fontStyle: FontStyle.italic))),
        const SizedBox(height: 8),
        Row(children: [
          if (update != null) ...[
            _DownloadButton(source: repo.sourceOf(update)!, meta: update, label: 'Update to ${update.version}'),
            const SizedBox(width: 8),
          ],
          TextButton(
            style: TextButton.styleFrom(foregroundColor: t.danger),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text('Remove ${m.title} pack?'),
                  content: const Text('You can install it again from its source or file.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
                  ],
                ),
              );
              if (ok == true) await repo.remove(m.id);
            },
            child: const Text('Remove'),
          ),
        ]),
      ]),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.source});
  final PackSource source;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = context.watch<PackRepository>();
    return RevCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.dns_outlined, color: t.muted, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(source.name.isEmpty ? 'Pack source' : source.name, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
              Text(source.url, style: TextStyle(color: t.muted, fontSize: 12), overflow: TextOverflow.ellipsis),
            ]),
          ),
          IconButton(tooltip: 'Remove source', onPressed: () => repo.removeSource(source), icon: const Icon(Icons.close_rounded)),
        ]),
        if (source.error != null) Text(source.error!, style: TextStyle(color: t.danger, fontSize: 13)),
        for (final p in source.packs)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.title, style: TextStyle(color: t.text)),
                  Text('${p.make} · ${p.version}${p.size == null ? '' : ' · ${_mb(p.size!)}'}', style: TextStyle(color: t.muted, fontSize: 12.5)),
                ]),
              ),
              if (repo.installed[p.id] != null && repo.updateFor(p.id) == null)
                Pill(label: 'Installed', icon: Icons.check_rounded, color: t.muted)
              else
                _DownloadButton(source: source, meta: p, label: repo.installed[p.id] == null ? 'Download' : 'Update'),
            ]),
          ),
      ]),
    );
  }
}

class _DownloadButton extends StatelessWidget {
  const _DownloadButton({required this.source, required this.meta, required this.label});
  final PackSource source;
  final PackMeta meta;
  final String label;

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<PackRepository>();
    if (repo.progress.containsKey(meta.id)) {
      final p = repo.progress[meta.id];
      return SizedBox(
        width: 120,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(value: p),
          const SizedBox(height: 4),
          Text(p == null ? 'Downloading…' : '${(p * 100).round()} %', style: const TextStyle(fontSize: 12)),
        ]),
      );
    }
    return FilledButton.icon(
      onPressed: () => _download(context, source, meta),
      icon: const Icon(Icons.download_rounded, size: 18),
      label: Text(label),
    );
  }
}

/// Search the active pack: fault codes, adaptations, output tests, coding, models, formulas.
class ReferenceView extends StatefulWidget {
  const ReferenceView({super.key});
  @override
  State<ReferenceView> createState() => _ReferenceViewState();
}

class _ReferenceViewState extends State<ReferenceView> {
  RefKind kind = RefKind.codes;
  String query = '';
  String? packId;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = context.watch<PackRepository>();
    final pack = repo.installed[packId] ?? repo.active ?? (repo.installed.isEmpty ? null : repo.installed.values.first);
    final hits = pack == null ? const <RefHit>[] : pack.data.search(kind, query);
    return Scaffold(
      appBar: AppBar(title: Text(pack == null ? 'Reference' : '${pack.meta.title} reference')),
      body: pack == null
          ? const EmptyState(icon: Icons.menu_book_outlined, title: 'No pack installed', body: 'Install a data pack to browse its reference.')
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  autofocus: false,
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search, e.g. "start stop" or P0171'),
                  onChanged: (s) => setState(() => query = s),
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                  if (repo.installed.length > 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: DropdownButton<String>(
                        value: pack.meta.id,
                        underline: const SizedBox.shrink(),
                        items: [for (final p in repo.installed.values) DropdownMenuItem(value: p.meta.id, child: Text(p.meta.make))],
                        onChanged: (id) => setState(() => packId = id),
                      ),
                    ),
                  for (final k in RefKind.values)
                    if (k.browsable && pack.data.count(k) > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: ChoiceChip(
                          // Chip labels don't inherit the preset's bundled font; pass it explicitly.
                          label: Text('${k.label} (${pack.data.count(k)})',
                              style: TextStyle(fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily)),
                          selected: kind == k,
                          onSelected: (_) => setState(() => kind = k),
                        ),
                      ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(hits.length >= 200 ? 'First 200 matches — refine the search' : '${hits.length} matches',
                      style: TextStyle(color: t.muted, fontSize: 12.5)),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: hits.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: t.outline),
                  itemBuilder: (_, i) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: SelectableText(hits[i].title, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                    subtitle: SelectableText(hits[i].detail, style: TextStyle(color: t.muted)),
                  ),
                ),
              ),
            ]),
    );
  }
}

/// Settings → Data packs summary card.
class DataPacksSettingsCard extends StatelessWidget {
  const DataPacksSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = context.watch<PackRepository>();
    final active = repo.active;
    return RevCard(
      onTap: () => openDataPacks(context),
      child: Row(children: [
        Icon(Icons.inventory_2_outlined, color: t.text),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${repo.installed.length} installed${repo.sources.isEmpty ? '' : ' · ${repo.sources.length} source${repo.sources.length == 1 ? '' : 's'}'}',
                style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
            Text(active == null ? 'Install a pack to add make-specific data' : 'Using ${active.meta.title} (${active.meta.version})',
                style: TextStyle(color: t.muted, fontSize: 13)),
          ]),
        ),
        Icon(Icons.chevron_right_rounded, color: t.muted),
      ]),
    );
  }
}

/// One-line "pack available for this car" prompt used on the Vehicle screen.
class PackSuggestionBanner extends StatelessWidget {
  const PackSuggestionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<PackRepository>().suggestion;
    context.watch<VehicleRepository>();
    if (s == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: RevCard(
        child: Row(children: [
          Icon(Icons.inventory_2_outlined, color: t.text),
          const SizedBox(width: 12),
          Expanded(child: Text('${s.$2.title} data pack available for this car', style: TextStyle(color: t.text))),
          _DownloadButton(source: s.$1, meta: s.$2, label: 'Download'),
        ]),
      ),
    );
  }
}
