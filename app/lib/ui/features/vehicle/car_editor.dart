import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/models/garage_car.dart';
import '../../../data/repositories/garage_repository.dart';
import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../core/tokens.dart';

/// Add a car by hand, or edit one (pass [car]). Returns the car, or null if
/// cancelled.
Future<GarageCar?> showCarEditor(BuildContext context, {GarageCar? car}) {
  return showModalBottomSheet<GarageCar>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CarEditor(car: car),
  );
}

class _CarEditor extends StatefulWidget {
  const _CarEditor({this.car});
  final GarageCar? car;
  @override
  State<_CarEditor> createState() => _CarEditorState();
}

class _CarEditorState extends State<_CarEditor> {
  late final _nick = TextEditingController(text: widget.car?.nickname ?? '');
  late final _vin = TextEditingController(text: widget.car?.vin ?? '');
  late final _make = TextEditingController(text: widget.car?.make ?? '');
  late final _model = TextEditingController(text: widget.car?.model ?? '');
  late final _year = TextEditingController(text: widget.car?.year?.toString() ?? '');
  late final _engine = TextEditingController(text: widget.car?.engine ?? '');
  final _odo = TextEditingController();

  bool get _editing => widget.car != null;
  bool get _vinLocked => widget.car?.vin != null;

  @override
  void initState() {
    super.initState();
    _vin.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    for (final c in [_nick, _vin, _make, _model, _year, _engine, _odo]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _vinText => _vin.text.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();

  String? get _vinError {
    final v = _vinText;
    if (v.isEmpty || v.length == 17) return null;
    return 'A VIN has 17 characters (this has ${v.length})';
  }

  VinInfo? get _decoded {
    final v = _vinText;
    if (v.length != 17) return null;
    final i = decodeVin(v);
    return i.valid ? i : null;
  }

  void _save() {
    if (_vinError != null) return;
    final garage = context.read<GarageRepository>();
    final unit = context.read<SettingsRepository>().unitsHelper.distance;
    final year = int.tryParse(_year.text.trim());
    final vin = _vinLocked ? null : (_vinText.isEmpty ? null : _vinText);
    if (_editing) {
      garage.edit(widget.car!,
          nickname: _nick.text, vin: vin, make: _make.text, model: _model.text, year: year, engine: _engine.text);
      Navigator.pop(context, widget.car);
      return;
    }
    final odo = double.tryParse(_odo.text.replaceAll(RegExp(r'[^0-9.]'), ''));
    final car = garage.addManual(
      nickname: _nick.text,
      vin: vin,
      make: _make.text,
      model: _model.text,
      year: year,
      engine: _engine.text,
      odometerKm: odo == null ? null : unit.toKm(odo),
    );
    Navigator.pop(context, car);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final unit = context.watch<SettingsRepository>().unitsHelper.distance;
    final packs = context.watch<PackRepository>();
    final d = _decoded;
    final packModel = GarageCar.shortModel(packs.modelFor(d?.vin));
    final decodedMake = d?.manufacturer.replaceAll(RegExp(r'\s*\(.*\)$'), '');
    Widget field(TextEditingController c, String label,
            {String? hint, String? helper, String? error, TextInputType? keys, bool enabled = true, TextCapitalization caps = TextCapitalization.words}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            enabled: enabled,
            keyboardType: keys,
            textCapitalization: caps,
            decoration: InputDecoration(labelText: label, hintText: hint, helperText: helper, errorText: error, helperMaxLines: 2),
          ),
        );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_editing ? 'Edit car' : 'Add a car', style: TextStyle(color: t.text, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            _editing
                ? 'Leave a field blank to use what Revline reads from the car or its data pack.'
                : 'Track its service without connecting. With the VIN, Revline matches the car the first time you connect.',
            style: TextStyle(color: t.muted, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: 16),
          field(_nick, 'Name (optional)', hint: 'e.g. Daily, Wife’s car'),
          field(
            _vin,
            'VIN',
            caps: TextCapitalization.characters,
            enabled: !_vinLocked,
            error: _vinError,
            helper: _vinLocked
                ? 'Read from the car'
                : d != null
                    ? [decodedMake, if (d.modelYear != null) '${d.modelYear}', ?packModel].join(' · ')
                    : 'Optional. On the windscreen, door frame or registration.',
          ),
          Row(children: [
            Expanded(child: field(_make, 'Make', hint: decodedMake)),
            const SizedBox(width: 12),
            Expanded(child: field(_model, 'Model', hint: packModel)),
          ]),
          Row(children: [
            Expanded(child: field(_year, 'Year', hint: d?.modelYear?.toString(), keys: TextInputType.number)),
            const SizedBox(width: 12),
            Expanded(child: field(_engine, 'Engine', hint: widget.car?.engineOrDecoded ?? 'e.g. 2.0 TSI')),
          ]),
          if (!_editing)
            field(_odo, 'Odometer (optional)', keys: TextInputType.number, helper: 'Current reading in ${unit.label}. You can set it later in Care.'),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: _vinError == null ? _save : null, child: Text(_editing ? 'Save' : 'Add car'))),
          ]),
        ]),
      ),
    );
  }
}
