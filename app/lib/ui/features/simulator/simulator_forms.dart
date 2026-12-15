import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/repositories/simulator_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

String _hex2(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();

String _fmtNum(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

List<int> parsePidList(String raw) {
  final out = <int>{};
  for (final token in raw.split(RegExp(r'[^0-9A-Fa-fxX]+'))) {
    final t = token.trim().replaceFirst(RegExp(r'^0[xX]'), '');
    if (t.isEmpty) continue;
    final v = int.tryParse(t, radix: 16);
    if (v != null && v >= 0 && v <= 0xFFFF) out.add(v);
  }
  final list = out.toList()..sort();
  return list;
}

class SimNumField extends StatefulWidget {
  const SimNumField({
    super.key,
    required this.value,
    required this.onSubmitted,
    this.fieldKey,
    this.applyKey,
    this.width = 132,
  });

  final double value;
  final ValueChanged<double> onSubmitted;
  final Key? fieldKey;
  final Key? applyKey;
  final double width;

  @override
  State<SimNumField> createState() => SimNumFieldState();
}

class SimNumFieldState extends State<SimNumField> {
  late final TextEditingController _controller;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _fmtNum(widget.value));
  }

  @override
  void didUpdateWidget(SimNumField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && widget.value != oldWidget.value) {
      _controller.text = _fmtNum(widget.value);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = double.tryParse(_controller.text.trim().replaceAll(',', '.'));
    if (parsed == null) {
      _controller.text = _fmtNum(widget.value);
    } else {
      widget.onSubmitted(parsed);
    }
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return SizedBox(
      width: widget.width,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Expanded(
          child: TextField(
            key: widget.fieldKey,
            controller: _controller,
            focusNode: _focus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: (_) => _submit(),
            style: TextStyle(color: t.text, fontFeatures: const [FontFeature.tabularFigures()]),
            decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 9)),
          ),
        ),
        IconButton(
          key: widget.applyKey,
          tooltip: 'Apply value',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          icon: Icon(Icons.check_rounded, size: 18, color: t.accent),
          onPressed: _submit,
        ),
      ]),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t.label(label), style: t.labelStyle.copyWith(fontSize: 12)),
        const SizedBox(height: 4),
        child,
      ]),
    );
  }
}

class SimulatorProfilesPanel extends StatelessWidget {
  const SimulatorProfilesPanel({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final selected = repo.simulator.selectedProfileIndex;
    final p = repo.profile;
    return Column(key: const ValueKey('sim-section-vehicleProfiles'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Vehicle profiles'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Editable synthetic profiles', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 16))),
            OutlinedButton.icon(
              key: const ValueKey('sim-profile-add'),
              onPressed: () => repo.addSyntheticProfile('Synthetic profile ${repo.profileList.length + 1}'),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add'),
            ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < repo.profileList.length; i++)
              ChoiceChip(
                key: ValueKey('sim-profile-chip-$i'),
                label: Text(repo.profileList[i].name),
                selected: i == selected,
                onSelected: (_) => repo.setProfile(i),
              ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Pill(label: 'SYNTHETIC', color: t.warn, icon: Icons.science_rounded),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Not hardware-verified. Not physical vehicle evidence.',
                key: const ValueKey('sim-profile-synthetic-notice'),
                style: TextStyle(color: t.warn, fontWeight: FontWeight.w600, fontSize: 12.5),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          _LabeledField(
            label: 'Profile name',
            child: TextFormField(
              key: ValueKey('sim-profile-name-${p.id}'),
              initialValue: p.name,
              onChanged: (v) => repo.updateProfile(name: v),
            ),
          ),
          _LabeledField(
            label: 'VIN (synthetic; redacted in diagnostics)',
            child: TextFormField(
              key: ValueKey('sim-profile-vin-${p.id}'),
              initialValue: p.vin,
              onChanged: (v) => repo.updateProfile(vin: v),
            ),
          ),
          _LabeledField(
            label: 'Calibration ID',
            child: TextFormField(
              key: ValueKey('sim-profile-cal-${p.id}'),
              initialValue: p.calId,
              onChanged: (v) => repo.updateProfile(calId: v),
            ),
          ),
          _LabeledField(
            label: 'ECU name',
            child: TextFormField(
              key: ValueKey('sim-profile-ecuname-${p.id}'),
              initialValue: p.ecuName,
              onChanged: (v) => repo.updateProfile(ecuName: v),
            ),
          ),
          _LabeledField(
            label: 'Description',
            child: TextFormField(
              key: ValueKey('sim-profile-desc-${p.id}'),
              initialValue: p.description,
              maxLines: 2,
              onChanged: (v) => repo.updateProfile(description: v),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const ValueKey('sim-profile-remove'),
              onPressed: repo.profileList.length > 1 ? repo.removeSelectedProfile : null,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Remove selected'),
            ),
          ),
        ]),
      ),
    ]);
  }
}

class SimulatorEcuPanel extends StatelessWidget {
  const SimulatorEcuPanel({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final modules = repo.profile.modules;
    return Column(key: const ValueKey('sim-section-ecuModules'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel('ECU modules', trailing: OutlinedButton.icon(
        key: const ValueKey('sim-module-add'),
        onPressed: () => repo.addModule(name: 'Added synthetic module', requestId: '7E${(modules.length + 2).toRadixString(16).toUpperCase()}', responseId: '7E${(modules.length + 10).toRadixString(16).toUpperCase()}'),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('Add module'),
      )),
      if (modules.isEmpty)
        RevCard(child: Text('No synthetic ECU modules. 0100 will return NO DATA.', style: TextStyle(color: t.muted)))
      else
        for (final m in modules)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: RevCard(
              key: ValueKey('sim-module-${m.id}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Switch(
                    key: ValueKey('sim-module-enabled-${m.id}'),
                    value: m.enabled,
                    onChanged: (v) => repo.setModuleEnabled(m.id, v),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(m.name, style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
                      Text('${m.requestId} → ${m.responseId} · ${m.enabled ? 'available' : 'disabled'}',
                          style: TextStyle(color: m.enabled ? t.ok : t.muted, fontSize: 12.5)),
                    ]),
                  ),
                  IconButton(
                    key: ValueKey('sim-module-remove-${m.id}'),
                    tooltip: 'Remove module',
                    onPressed: () => repo.removeModule(m.id),
                    icon: Icon(Icons.delete_outline_rounded, color: t.muted),
                  ),
                ]),
                _LabeledField(
                  label: 'Module name',
                  child: TextFormField(
                    key: ValueKey('sim-module-name-${m.id}'),
                    initialValue: m.name,
                    onFieldSubmitted: (v) => repo.updateModule(m.id, name: v),
                  ),
                ),
                Row(children: [
                  Expanded(
                    child: _LabeledField(
                      label: 'Request ID',
                      child: TextFormField(
                        key: ValueKey('sim-module-req-${m.id}'),
                        initialValue: m.requestId,
                        onFieldSubmitted: (v) => repo.updateModule(m.id, requestId: v),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _LabeledField(
                      label: 'Response ID',
                      child: TextFormField(
                        key: ValueKey('sim-module-rsp-${m.id}'),
                        initialValue: m.responseId,
                        onFieldSubmitted: (v) => repo.updateModule(m.id, responseId: v),
                      ),
                    ),
                  ),
                ]),
                _LabeledField(
                  label: 'Supported PIDs (hex, comma separated)',
                  child: TextFormField(
                    key: ValueKey('sim-module-pids-${m.id}'),
                    initialValue: m.supportedPids.map(_hex2).join(', '),
                    onFieldSubmitted: (v) => repo.updateModule(m.id, supportedPids: parsePidList(v)),
                  ),
                ),
              ]),
            ),
          ),
    ]);
  }
}

class SimulatorSensorsPanel extends StatefulWidget {
  const SimulatorSensorsPanel({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  State<SimulatorSensorsPanel> createState() => _SimulatorSensorsPanelState();
}

class _SimulatorSensorsPanelState extends State<SimulatorSensorsPanel> {
  final _newPid = TextEditingController();
  final _newValue = TextEditingController(text: '0');

  @override
  void dispose() {
    _newPid.dispose();
    _newValue.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = widget.repo;
    final pids = <int>{...repo.supportedPids, ...repo.profile.sensors.keys}.toList()..sort();
    return Column(key: const ValueKey('sim-section-liveSensors'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Live sensors and vehicle state'),
      RevCard(
        child: Column(children: [
          SwitchListTile(
            key: const ValueKey('sim-ignition'),
            contentPadding: EdgeInsets.zero,
            title: Text('Ignition on', style: TextStyle(color: t.text)),
            subtitle: Text(repo.ignitionOn ? 'ECU answers OBD requests' : 'Adapter answers AT commands; ECU returns UNABLE TO CONNECT',
                style: TextStyle(color: t.muted)),
            value: repo.ignitionOn,
            onChanged: repo.setIgnition,
          ),
          Row(children: [
            Expanded(
              child: Text('Battery voltage (ATRV / PID 42)', style: TextStyle(color: t.text)),
            ),
            SimNumField(
              value: repo.batteryVoltage,
              fieldKey: const ValueKey('sim-battery-voltage'),
              applyKey: const ValueKey('sim-battery-voltage-apply'),
              onSubmitted: repo.setBatteryVoltage,
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        child: Row(children: [
          SizedBox(
            width: 90,
            child: TextField(
              key: const ValueKey('sim-sensor-add-pid'),
              controller: _newPid,
              decoration: const InputDecoration(labelText: 'PID hex', isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('sim-sensor-add-value'),
              controller: _newValue,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Value', isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('sim-sensor-add'),
            onPressed: () {
              final pidText = _newPid.text.trim().replaceFirst(RegExp(r'^0[xX]'), '');
              final pid = int.tryParse(pidText, radix: 16);
              final v = double.tryParse(_newValue.text.trim().replaceAll(',', '.'));
              if (pid != null && v != null) {
                repo.setSensor(pid, v);
                _newPid.clear();
                _newValue.text = '0';
              }
            },
            child: const Text('Add'),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      for (final pid in pids)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: RevCard(
            key: ValueKey('sim-sensor-row-${_hex2(pid)}'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('PID ${_hex2(pid)} · ${pidById[pid]?.name ?? 'Synthetic sensor'}', style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                  Text(pidById[pid]?.unit.isNotEmpty == true ? pidById[pid]!.unit : 'raw value', style: TextStyle(color: t.muted, fontSize: 12)),
                ]),
              ),
              const SizedBox(width: 8),
              SimNumField(
                value: repo.profile.sensors[pid] ?? 0,
                fieldKey: ValueKey('sim-sensor-value-${_hex2(pid)}'),
                applyKey: ValueKey('sim-sensor-apply-${_hex2(pid)}'),
                onSubmitted: (v) => repo.setSensor(pid, v),
              ),
            ]),
          ),
        ),
      Text('Sensor edits feed the synthetic ELM response encoder only. No physical vehicle is contacted.',
          style: TextStyle(color: t.muted, fontSize: 12.5)),
    ]);
  }
}

class SimulatorFaultsPanel extends StatefulWidget {
  const SimulatorFaultsPanel({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  State<SimulatorFaultsPanel> createState() => _SimulatorFaultsPanelState();
}

class _SimulatorFaultsPanelState extends State<SimulatorFaultsPanel> {
  SimFaultKind _newKind = SimFaultKind.malformed;
  final _newPattern = TextEditingController(text: '0100');
  final _newPayload = TextEditingController();
  final _newRemaining = TextEditingController(text: '0');
  final _freezePid = TextEditingController();
  final _freezeValue = TextEditingController();

  @override
  void dispose() {
    _newPattern.dispose();
    _newPayload.dispose();
    _newRemaining.dispose();
    _freezePid.dispose();
    _freezeValue.dispose();
    super.dispose();
  }

  void _applyDtcs({Iterable<String>? stored, Iterable<String>? pending, Iterable<String>? permanent}) {
    try {
      widget.repo.setDtcs(stored: stored, pending: pending, permanent: permanent);
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Invalid DTC list: ${e.message}')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = widget.repo;
    final p = repo.profile;
    return Column(key: const ValueKey('sim-section-faultInjection'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('DTC and freeze-frame scenarios'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _LabeledField(
            label: 'Stored DTCs (comma separated, blank to clear)',
            child: TextFormField(
              key: ValueKey('sim-dtcs-stored-${p.id}'),
              initialValue: p.storedDtcs.join(', '),
              onFieldSubmitted: (v) => _applyDtcs(stored: v.split(',')),
            ),
          ),
          _LabeledField(
            label: 'Pending DTCs',
            child: TextFormField(
              key: ValueKey('sim-dtcs-pending-${p.id}'),
              initialValue: p.pendingDtcs.join(', '),
              onFieldSubmitted: (v) => _applyDtcs(pending: v.split(',')),
            ),
          ),
          _LabeledField(
            label: 'Permanent DTCs',
            child: TextFormField(
              key: ValueKey('sim-dtcs-permanent-${p.id}'),
              initialValue: p.permanentDtcs.join(', '),
              onFieldSubmitted: (v) => _applyDtcs(permanent: v.split(',')),
            ),
          ),
          for (final e in p.freezeFrame.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(child: Text('Freeze frame PID ${_hex2(e.key)} · ${pidById[e.key]?.name ?? 'sensor'}', style: TextStyle(color: t.text))),
                SimNumField(
                  value: e.value,
                  fieldKey: ValueKey('sim-freeze-value-${_hex2(e.key)}'),
                  applyKey: ValueKey('sim-freeze-apply-${_hex2(e.key)}'),
                  onSubmitted: (v) => repo.setFreezeFrameValue(e.key, v),
                ),
              ]),
            ),
          Row(children: [
            SizedBox(
              width: 90,
              child: TextField(
                key: const ValueKey('sim-freeze-pid'),
                controller: _freezePid,
                decoration: const InputDecoration(labelText: 'PID hex', isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('sim-freeze-add-value'),
                controller: _freezeValue,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Freeze value', isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('sim-freeze-add'),
              onPressed: () {
                final pidText = _freezePid.text.trim().replaceFirst(RegExp(r'^0[xX]'), '');
                final pid = int.tryParse(pidText, radix: 16);
                final v = double.tryParse(_freezeValue.text.trim().replaceAll(',', '.'));
                if (pid != null && v != null) {
                  repo.setFreezeFrameValue(pid, v);
                  _freezePid.clear();
                  _freezeValue.clear();
                }
              },
              child: const Text('Add'),
            ),
          ]),
        ]),
      ),
      SectionLabel('Scripted faults', trailing: TextButton(
        key: const ValueKey('sim-fault-clear'),
        onPressed: repo.faults.isEmpty ? null : repo.clearFaults,
        child: const Text('Clear all'),
      )),
      for (final f in repo.faults)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: RevCard(
            key: ValueKey('sim-fault-${f.id}'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Switch(
                  key: ValueKey('sim-fault-enabled-${f.id}'),
                  value: f.enabled,
                  onChanged: (v) => repo.updateFault(f.copyWith(enabled: v)),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonFormField<SimFaultKind>(
                    key: ValueKey('sim-fault-kind-${f.id}'),
                    initialValue: f.kind,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Fault kind', isDense: true),
                    items: [
                      for (final k in SimFaultKind.values) DropdownMenuItem(value: k, child: Text(k.label)),
                    ],
                    onChanged: (v) {
                      if (v != null) repo.updateFault(f.copyWith(kind: v));
                    },
                  ),
                ),
                IconButton(
                  key: ValueKey('sim-fault-remove-${f.id}'),
                  tooltip: 'Remove fault',
                  onPressed: () => repo.removeFault(f.id),
                  icon: Icon(Icons.delete_outline_rounded, color: t.muted),
                ),
              ]),
              const SizedBox(height: 6),
              _LabeledField(
                label: 'Command pattern (* wildcard)',
                child: TextFormField(
                  key: ValueKey('sim-fault-pattern-${f.id}'),
                  initialValue: f.commandPattern,
                  onFieldSubmitted: (v) => repo.updateFault(f.copyWith(commandPattern: v)),
                ),
              ),
              Row(children: [
                Expanded(
                  child: _LabeledField(
                    label: 'Remaining (0 = unlimited)',
                    child: SimNumField(
                      value: f.remaining.toDouble(),
                      width: 120,
                      fieldKey: ValueKey('sim-fault-remaining-${f.id}'),
                      applyKey: ValueKey('sim-fault-remaining-apply-${f.id}'),
                      onSubmitted: (v) => repo.updateFault(f.copyWith(remaining: v.round().clamp(0, 9999))),
                    ),
                  ),
                ),
                Expanded(
                  child: _LabeledField(
                    label: 'Payload (malformed text or hex bytes)',
                    child: TextFormField(
                      key: ValueKey('sim-fault-payload-${f.id}'),
                      initialValue: f.payload,
                      onFieldSubmitted: (v) => repo.updateFault(f.copyWith(payload: v)),
                    ),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Add scripted fault', style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          DropdownButtonFormField<SimFaultKind>(
            key: const ValueKey('sim-fault-new-kind'),
            initialValue: _newKind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Fault kind', isDense: true),
            items: [for (final k in SimFaultKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
            onChanged: (v) {
              if (v != null) setState(() => _newKind = v);
            },
          ),
          const SizedBox(height: 8),
          _LabeledField(
            label: 'Command pattern (* wildcard)',
            child: TextField(
              key: const ValueKey('sim-fault-new-pattern'),
              controller: _newPattern,
              decoration: const InputDecoration(isDense: true),
            ),
          ),
          Row(children: [
            Expanded(
              child: _LabeledField(
                label: 'Remaining (0 = unlimited)',
                child: TextField(
                  key: const ValueKey('sim-fault-new-remaining'),
                  controller: _newRemaining,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _LabeledField(
                label: 'Payload (optional)',
                child: TextField(
                  key: const ValueKey('sim-fault-new-payload'),
                  controller: _newPayload,
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
            ),
          ]),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const ValueKey('sim-fault-add'),
              onPressed: () {
                final remaining = int.tryParse(_newRemaining.text.trim()) ?? 0;
                repo.addFault(SimFault(
                  kind: _newKind,
                  commandPattern: _newPattern.text.trim().isEmpty ? '*' : _newPattern.text.trim(),
                  remaining: remaining.clamp(0, 9999),
                  payload: _newPayload.text.trim(),
                ));
                _newPattern.text = '0100';
                _newPayload.clear();
                _newRemaining.text = '0';
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add fault'),
            ),
          ),
        ]),
      ),
    ]);
  }
}

class SimulatorAdapterPanel extends StatelessWidget {
  const SimulatorAdapterPanel({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Column(key: const ValueKey('sim-section-adapterEmulator'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Adapter emulator'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.memory_rounded, color: t.accent),
            const SizedBox(width: 8),
            Expanded(child: Text('ELM327-compatible synthetic command/response engine', style: TextStyle(color: t.text, fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 10),
          for (final e in repo.adapterState.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.5),
              child: Row(children: [
                SizedBox(width: 130, child: Text(e.key, style: TextStyle(color: t.muted, fontSize: 12.5))),
                Expanded(child: Text(e.value, key: ValueKey('sim-adapter-${e.key}'), style: TextStyle(color: t.text, fontSize: 13))),
              ]),
            ),
          const SizedBox(height: 10),
          Text('Supported commands: ATZ, ATI, AT@1, ATRV, ATIGN, ATDP, ATDPN, ATE0/E1, ATL0/L1, ATS0/S1, ATH0/H1, '
              'ATSH, ATCRA/ATCF/ATCM, ATCAF0/1, ATV0/1, ATCFC0/1, ATR0/1, ATAR, ATSPn, ATSTnn, ATAL, ATM0, ATAT0/1.',
              style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.4)),
          const SizedBox(height: 8),
          Text('OBD modes: 01 live PIDs/supported masks, 02 freeze frame, 03/07/0A DTCs, 04 simulated clear, '
              '09 VIN/calibration/ECU name (ISO-TP multi-frame). Scripted faults can override any matching command. '
              'This is a synthetic emulator only — it never writes to real hardware.',
              style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.4)),
        ]),
      ),
    ]);
  }
}

class SimulatorAutomationPanel extends StatefulWidget {
  const SimulatorAutomationPanel({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  State<SimulatorAutomationPanel> createState() => _SimulatorAutomationPanelState();
}

class _SimulatorAutomationPanelState extends State<SimulatorAutomationPanel> {
  late final TextEditingController _json;
  String? _status;

  @override
  void initState() {
    super.initState();
    _json = TextEditingController(text: widget.repo.exportScenarioJson());
  }

  @override
  void dispose() {
    _json.dispose();
    super.dispose();
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    setState(() => _status = '$what copied to clipboard.');
  }

  void _apply() {
    try {
      final name = widget.repo.importScenarioJson(_json.text);
      setState(() => _status = 'Loaded scenario: $name');
    } on FormatException catch (e) {
      setState(() => _status = 'Import error: ${e.message}');
    } catch (e) {
      setState(() => _status = 'Import error: $e');
    }
  }

  void _run() {
    try {
      final scenario = SimScenario.fromJsonString(_json.text);
      final run = widget.repo.runScenario(scenario);
      setState(() => _status = run.summary);
    } on FormatException catch (e) {
      setState(() => _status = 'Run error: ${e.message}');
    } catch (e) {
      setState(() => _status = 'Run error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = widget.repo;
    final run = repo.lastRun;
    return Column(key: const ValueKey('sim-section-testAutomation'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel('Test automation', trailing: OutlinedButton.icon(
        key: const ValueKey('sim-scenario-load'),
        onPressed: () => setState(() {
          _json.text = repo.exportScenarioJson();
          _status = 'Loaded current simulator state and default steps.';
        }),
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text('Reload current'),
      )),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Scenario JSON (import/export, deterministic seed, synthetic-only)',
              style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('sim-scenario-json'),
            controller: _json,
            maxLines: 12,
            minLines: 6,
            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: t.text),
            decoration: const InputDecoration(labelText: 'Scenario JSON', alignLabelWithHint: true),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              key: const ValueKey('sim-scenario-apply'),
              onPressed: _apply,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Import / apply'),
            ),
            FilledButton.icon(
              key: const ValueKey('sim-scenario-run'),
              onPressed: _run,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Run scenario'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('sim-scenario-copy'),
              onPressed: () => _copy(_json.text, 'Scenario JSON'),
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy scenario JSON'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('sim-results-copy'),
              onPressed: () => _copy(repo.exportResultsJson(), 'Results JSON'),
              icon: const Icon(Icons.summarize_outlined, size: 18),
              label: const Text('Copy results JSON'),
            ),
          ]),
          if (_status != null) ...[
            const SizedBox(height: 8),
            Text(_status!, key: const ValueKey('sim-automation-status'), style: TextStyle(color: t.muted, fontSize: 12.5)),
          ],
          const SizedBox(height: 8),
          Text('Exported results include synthetic=true and hardwareVerified=false. Timings are local wall-clock milliseconds.',
              style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.4)),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        key: const ValueKey('sim-run-results'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Last scenario results', style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (run == null)
            Text('No scenario run yet. Run the current synthetic scenario to populate pass/fail results.',
                style: TextStyle(color: t.muted))
          else ...[
            Text('${run.scenarioName} · ${run.summary} · ${run.passed ? 'PASS' : 'FAIL'}',
                key: const ValueKey('sim-run-summary'),
                style: TextStyle(color: run.passed ? t.ok : t.danger, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (var i = 0; i < run.results.length; i++)
              Padding(
                key: ValueKey('sim-result-$i'),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(run.results[i].passed ? Icons.check_circle_rounded : Icons.error_rounded,
                      color: run.results[i].passed ? t.ok : t.danger, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${run.results[i].name} · ${run.results[i].command}${run.results[i].passed ? '' : ' (failed)'}',
                          style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 13)),
                      Text(run.results[i].detail, style: TextStyle(color: t.muted, fontSize: 12, fontFamily: 'monospace')),
                    ]),
                  ),
                  Text('${run.results[i].elapsedMs} ms', style: TextStyle(color: t.muted, fontSize: 12)),
                ]),
              ),
          ],
        ]),
      ),
    ]);
  }
}
