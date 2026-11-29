import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/drive_library.dart';
import '../../../data/repositories/garage_repository.dart';
import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/widgets/surfaces.dart';
import '../connect/connect_sheet.dart';
import '../packs/packs_view.dart';
import 'car_editor.dart';
import 'car_panel.dart';

/// The Vehicle tab: the garage. Every stored car as a panel with its latest
/// data (Care, codes, readiness, battery, drives), readable without a
/// connection. One or two cars start open; three or more start minimised.
class VehicleView extends StatefulWidget {
  const VehicleView({super.key});
  @override
  State<VehicleView> createState() => _VehicleViewState();
}

class _VehicleViewState extends State<VehicleView> {
  @override
  void initState() {
    super.initState();
    // Drive counts on the panels come from the drive library.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lib = context.read<DriveLibrary?>();
      if (lib != null && !lib.loadedOnce && !lib.loading) lib.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final packs = context.watch<PackRepository>();
    final v = context.watch<VehicleRepository>();
    final cars = garage.ordered;
    final loaded = garage.loaded;
    final allOpen = cars.isNotEmpty && cars.every((c) => garage.isOpen(c.id));

    if (cars.isEmpty) {
      return EmptyState(
        icon: Icons.garage_outlined,
        title: 'Your garage is empty',
        body: 'Connect to a car and Revline adds it by its VIN, or add a car by hand to track its service '
            'without an adapter.',
        action: Wrap(spacing: 12, runSpacing: 10, alignment: WrapAlignment.center, children: [
          FilledButton.icon(
            onPressed: () => showCarEditor(context),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add a car'),
          ),
          OutlinedButton.icon(
            onPressed: v.state == ConnState.idle || v.state == ConnState.failed ? () => showConnectSheet(context) : null,
            icon: const Icon(Icons.power_settings_new_rounded),
            label: const Text('Connect'),
          ),
        ]),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 28)), children: [
          if (garage.loadError != null) ...[
            RevCard(highlight: t.warn, child: Text(garage.loadError!, style: TextStyle(color: t.text))),
            const SizedBox(height: 12),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 0, 10),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.label('Garage'), style: TextStyle(color: t.text, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: t.upperLabels ? 1.2 : 0)),
                  Text(
                    '${cars.length} car${cars.length == 1 ? '' : 's'}${loaded == null ? '' : ' · ${carTitle(packs, loaded)} loaded'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.muted, fontSize: 13),
                  ),
                ]),
              ),
              IconButton(
                tooltip: allOpen ? 'Minimise all' : 'Open all',
                onPressed: () => garage.setAllOpen(!allOpen),
                icon: Icon(allOpen ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, color: t.muted),
              ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                key: const ValueKey('garage-add'),
                onPressed: () => showCarEditor(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add car'),
              ),
            ]),
          ),
          if (v.isConnected) ...[const PackSuggestionBanner(), const SizedBox(height: 4)],
          for (final c in cars) ...[
            CarPanel(key: ValueKey('car-${c.id}'), car: c),
            const SizedBox(height: 12),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Load a car to make Care and Codes follow it. Connecting to a car loads it and saves what Revline reads.',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.muted, fontSize: 12, height: 1.35),
            ),
          ),
        ]),
      ),
    );
  }
}
