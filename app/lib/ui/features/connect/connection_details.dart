import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';

/// The part of an ATDP protocol name a phone's top bar has room for:
/// "ISO 15765-4 (CAN 11/500)" → "CAN 11/500", "SAE J1850 PWM" → "J1850 PWM".
String shortProtocol(String atdp) {
  final s = atdp.trim();
  final open = s.indexOf('(');
  final close = s.lastIndexOf(')');
  if (open >= 0 && close > open + 1) return s.substring(open + 1, close).trim();
  return s.startsWith('SAE ') ? s.substring(4) : s;
}

/// Bit rate of the car's diagnostic bus for [p], or null when it isn't known
/// (automatic search not finished).
String? busSpeedOf(ObdProtocol p) => switch (p) {
      ObdProtocol.can11_500 || ObdProtocol.can29_500 => '500 kbit/s',
      ObdProtocol.can11_250 || ObdProtocol.can29_250 || ObdProtocol.j1939 => '250 kbit/s',
      ObdProtocol.j1850Pwm => '41.6 kbit/s',
      ObdProtocol.j1850Vpw => '10.4 kbit/s',
      ObdProtocol.iso9141 || ObdProtocol.kwp5baud || ObdProtocol.kwpFast => '10.4 kbaud',
      ObdProtocol.user1 || ObdProtocol.user2 || ObdProtocol.user3 ||
      ObdProtocol.user4 || ObdProtocol.user5 => 'set in the adapter',
      ObdProtocol.fordMsCan || ObdProtocol.fordMsCanManual => '125 kbit/s',
      ObdProtocol.gmSwCan || ObdProtocol.gmSwCanManual => '33.3 kbit/s',
      ObdProtocol.auto => null,
    };

/// CAN identifier size for [p]; null for buses without CAN ids.
String? idSizeOf(ObdProtocol p) => p.isCan ? (p.is29Bit ? '29-bit' : '11-bit') : null;

/// Recording time: "0:42", "12:05", then "1:02:05" from one hour.
String elapsedText(Duration d) {
  final s = math.max(0, d.inSeconds);
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// One block of the details panel.
class DetailGroup {
  const DetailGroup(this.title, this.rows, {this.warning});
  final String title;

  /// (label, value); unknown values are "—".
  final List<(String, String)> rows;
  final String? warning;
}

const _none = '—';
String _or(String? s) => (s == null || s.trim().isEmpty) ? _none : s.trim();

String _stateText(VehicleRepository v) => switch (v.state) {
      ConnState.connected => 'Connected',
      ConnState.connecting => 'Connecting',
      ConnState.reconnecting => 'Reconnecting (attempt ${v.reconnectAttempt})',
      ConnState.waitingForCar => v.terminalBus ? 'Adapter connected · Terminal ready' : 'Adapter only · turn the ignition on',
      ConnState.failed => 'Connection failed',
      ConnState.idle => 'Not connected',
    };

/// Everything known about the connection, for the panel under the top bar.
List<DetailGroup> connectionDetails(VehicleRepository v, {DateTime? now}) {
  final info = v.info;
  final carUp = info != null && info.carConnected;
  final p = carUp ? info.protocol : null;
  final kind = v.transportKind;
  final baud = v.lineBaud;
  final rows = v.logging && v.logStarted != null
      ? '${elapsedText((now ?? DateTime.now()).difference(v.logStarted!))} · ${v.logRows} rows'
      : null;
  return [
    DetailGroup('Car bus', [
      ('Protocol', carUp ? _or(info.protocolText.replaceFirst('AUTO, ', '')) : _none),
      ('IDs', _or(p == null ? null : idSizeOf(p))),
      ('Bus speed', _or(p == null ? null : busSpeedOf(p))),
    ]),
    DetailGroup(
      'Adapter',
      [
        ('Adapter', _or(v.adapterName)),
        ('Link', _or(kind?.label)),
        ('Chip', _or(info?.version)),
        if ((info?.description ?? '').trim().isNotEmpty) ('Device', info!.description.trim()),
        ('Serial speed', baud != null ? '$baud baud' : (kind != null ? 'none (${kind.label} link)' : _none)),
        if (v.handshake != null) ('Handshake', _handshakeSummary(v.handshake!)),
      ],
      warning: (info?.isClone ?? false)
          ? 'Looks like a clone ELM327: refresh rate and long messages are often worse.'
          : null,
    ),
    DetailGroup('Live', [
      ('State', _stateText(v)),
      ('Refresh', v.isConnected ? '${v.hz.toStringAsFixed(1)} Hz' : _none),
      ('Sensors', v.supported.isEmpty ? _none : '${v.supported.length} supported'),
      ('Battery', v.voltage == null ? _none : '${v.voltage!.toStringAsFixed(1)} V'),
      ('Reconnects', '${v.reconnects}'),
      if (rows != null) ('Recording', rows),
    ]),
    DetailGroup('Car', [
      ('VIN', _or(v.vin)),
      ('Engine computer', _or(v.ecuName)),
      ('Calibration ID', _or(v.calId)),
    ]),
  ];
}

String _handshakeSummary(HandshakeAttemptSnapshot snap) {
  final failed = snap.stages.where((s) => s.status == HandshakeStageStatus.failed).firstOrNull;
  final state = failed == null
      ? '${snap.passedCount}/8 passed'
      : '${snap.passedCount}/8 passed · blocked at ${failed.id.order}. ${failed.id.title}';
  return '${snap.isSimulated ? 'SIMULATED / DEMO · ' : ''}$state'
      '${snap.skippedCount > 0 ? ' · ${snap.skippedCount} skipped' : ''}'
      '${snap.isReconnect ? ' · reconnect' : ''}';
}

/// The drop-down under the top bar: [connectionDetails] in blocks, plus the
/// adapter settings (the Connect sheet) and the car's Details tab.
class ConnectionDetailsPanel extends StatelessWidget {
  const ConnectionDetailsPanel({super.key, required this.onAdapterSettings, required this.onCarDetails});
  final VoidCallback onAdapterSettings;
  final VoidCallback onCarDetails;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final glass = context.select<SettingsRepository?, bool>((s) => s?.glassBars ?? false);
    final groups = connectionDetails(v);
    final radius = BorderRadius.circular(math.max(10.0, t.radius * 0.6));

    Widget row((String, String) r) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2.5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 122,
              child: Text(r.$1, style: TextStyle(color: t.muted, fontSize: 13)),
            ),
            Expanded(
              child: Text(
                r.$2,
                key: ValueKey('detail-${r.$1}'),
                style: TextStyle(
                  color: r.$2 == _none || r.$2.startsWith('none') ? t.muted : t.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ]),
        );

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, g) in groups.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          Text(t.label(g.title), style: t.labelStyle.copyWith(fontSize: 12)),
          const SizedBox(height: 2),
          for (final r in g.rows) row(r),
          if (g.warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(g.warning!, style: TextStyle(color: t.warn, fontSize: 12.5, height: 1.35)),
            ),
        ],
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('details-adapter-settings'),
              onPressed: onAdapterSettings,
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('Adapter settings', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('details-car'),
              onPressed: onCarDetails,
              icon: const Icon(Icons.directions_car_outlined, size: 18),
              label: const Text('Car details', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
      ]),
    );

    final decorated = DecoratedBox(
      decoration: BoxDecoration(
        color: t.surfaceHigh.withValues(alpha: glass ? 0.80 : 1),
        borderRadius: radius,
        border: Border.all(color: t.outline),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Material(type: MaterialType.transparency, child: SingleChildScrollView(child: body)),
    );
    if (!glass) return decorated;
    // Over the page like the glass bars: the page shows through, blurred.
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: decorated,
      ),
    );
  }
}
