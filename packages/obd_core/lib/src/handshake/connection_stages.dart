/// Shared eight-stage diagnostic connection contract and attempt state.
///
/// Pure Dart so the mobile/desktop app, native dongle, ELM session and the
/// desktop Vehicle Simulator can all emit and consume the same per-attempt
/// stage events.
library;

/// Ordered diagnostic connection stages. The order is part of the contract.
enum HandshakeStageId {
  discoverAdapter,
  establishTransport,
  identifyAdapter,
  testAdapterCommands,
  detectProtocol,
  validateEcuResponse,
  identifyVehicleCapabilities,
  vehicleReady,
}

extension HandshakeStageIdX on HandshakeStageId {
  /// One-based position in the eight-stage checklist.
  int get order => index + 1;

  String get title => switch (this) {
        HandshakeStageId.discoverAdapter => 'Discover diagnostic adapter',
        HandshakeStageId.establishTransport => 'Establish physical/wireless transport',
        HandshakeStageId.identifyAdapter => 'Identify adapter and reported firmware',
        HandshakeStageId.testAdapterCommands => 'Test supported adapter commands',
        HandshakeStageId.detectProtocol => 'Detect vehicle communication protocol',
        HandshakeStageId.validateEcuResponse => 'Receive and validate an actual ECU response',
        HandshakeStageId.identifyVehicleCapabilities => 'Identify vehicle and available capabilities',
        HandshakeStageId.vehicleReady => 'Vehicle connected — diagnostics ready',
      };
}

enum HandshakeStageStatus { pending, running, passed, failed, skipped, retrying }

extension HandshakeStageStatusX on HandshakeStageStatus {
  String get label => switch (this) {
        HandshakeStageStatus.pending => 'Pending',
        HandshakeStageStatus.running => 'Running',
        HandshakeStageStatus.passed => 'Passed',
        HandshakeStageStatus.failed => 'Failed',
        HandshakeStageStatus.skipped => 'Skipped',
        HandshakeStageStatus.retrying => 'Retrying',
      };
}

enum HandshakeEvidenceDirection { tx, rx, info }

/// Redacts 17-character VIN tokens and explicitly supplied secrets from text.
String redactHandshakeText(String text, {Iterable<String> secrets = const []}) {
  var out = text;
  for (final secret in secrets) {
    if (secret.length < 4) continue;
    out = out.replaceAll(
      RegExp(RegExp.escape(secret), caseSensitive: false),
      '<SECRET>',
    );
  }
  out = out.replaceAllMapped(
    RegExp(r'(?<![A-Za-z0-9])[A-HJ-NPR-Z0-9]{17}(?![A-Za-z0-9])'),
    (match) {
      final value = match.group(0)!;
      final hasDigit = RegExp(r'[0-9]').hasMatch(value);
      final hasLetter = RegExp(r'[A-HJ-NPR-Z]').hasMatch(value);
      return hasDigit && hasLetter ? '<VIN>' : value;
    },
  );
  return out;
}

/// One redacted TX/RX/info line captured at an actual operation boundary.
class HandshakeEvidenceLine {
  HandshakeEvidenceLine(
    this.direction,
    String text, {
    this.at = Duration.zero,
    Iterable<String> secrets = const [],
  }) : text = redactHandshakeText(text, secrets: secrets);

  final HandshakeEvidenceDirection direction;
  final String text;

  /// Monotonic time since the attempt began, when known.
  final Duration at;

  String get prefix => switch (direction) {
        HandshakeEvidenceDirection.tx => 'TX',
        HandshakeEvidenceDirection.rx => 'RX',
        HandshakeEvidenceDirection.info => 'INFO',
      };

  @override
  String toString() => '$prefix $text';
}

/// An update emitted by the handshake engine at a real operation boundary.
///
/// [status] is null for evidence/summary-only updates. [at] is marked by the
/// attempt tracker if it uses its own Stopwatch clock.
class HandshakeStageEvent {
  HandshakeStageEvent({
    required this.stage,
    this.status,
    this.attemptId = 0,
    this.at = Duration.zero,
    String? summary,
    String? error,
    String? recovery,
    HandshakeEvidenceLine? evidence,
    List<HandshakeEvidenceLine> evidenceLines = const [],
    Iterable<String> unsupportedOptional = const [],
    this.attemptedProtocol,
    this.confirmedProtocol,
  })  : summary = summary == null ? null : redactHandshakeText(summary),
        error = error == null ? null : redactHandshakeText(error),
        recovery = recovery == null ? null : redactHandshakeText(recovery),
        evidence = evidence,
        evidenceLines = [
          if (evidence != null) evidence,
          ...evidenceLines,
        ],
        unsupportedOptional = List.unmodifiable(unsupportedOptional);

  final int attemptId;
  final HandshakeStageId stage;
  final HandshakeStageStatus? status;
  final Duration at;
  final String? summary;
  final String? error;
  final String? recovery;
  final HandshakeEvidenceLine? evidence;
  final List<HandshakeEvidenceLine> evidenceLines;
  final List<String> unsupportedOptional;
  final String? attemptedProtocol;
  final String? confirmedProtocol;
}

/// Callback accepted by the ELM/native handshake APIs.
typedef HandshakeStageObserver = void Function(HandshakeStageEvent event);

/// Immutable snapshot of one stage within an attempt.
class HandshakeStageSnapshot {
  HandshakeStageSnapshot({
    required this.id,
    this.status = HandshakeStageStatus.pending,
    this.summary = '',
    this.elapsed = Duration.zero,
    List<HandshakeEvidenceLine> evidence = const [],
    List<String> unsupportedOptional = const [],
    this.error,
    this.recovery,
  })  : evidence = List.unmodifiable(evidence),
        unsupportedOptional = List.unmodifiable(unsupportedOptional);

  final HandshakeStageId id;
  final HandshakeStageStatus status;
  final String summary;
  final Duration elapsed;
  final List<HandshakeEvidenceLine> evidence;
  final List<String> unsupportedOptional;
  final String? error;
  final String? recovery;

  bool get isActive => status == HandshakeStageStatus.running || status == HandshakeStageStatus.retrying;
  bool get isDone =>
      status == HandshakeStageStatus.passed ||
      status == HandshakeStageStatus.failed ||
      status == HandshakeStageStatus.skipped;

  HandshakeStageSnapshot copyWith({
    HandshakeStageStatus? status,
    String? summary,
    Duration? elapsed,
    List<HandshakeEvidenceLine>? evidence,
    List<String>? unsupportedOptional,
    String? error,
    String? recovery,
  }) =>
      HandshakeStageSnapshot(
        id: id,
        status: status ?? this.status,
        summary: summary ?? this.summary,
        elapsed: elapsed ?? this.elapsed,
        evidence: evidence ?? this.evidence,
        unsupportedOptional: unsupportedOptional ?? this.unsupportedOptional,
        error: error ?? this.error,
        recovery: recovery ?? this.recovery,
      );
}

/// Immutable snapshot of one complete connection attempt.
class HandshakeAttemptSnapshot {
  HandshakeAttemptSnapshot({
    required this.attemptId,
    required this.isSimulated,
    required this.isReconnect,
    required this.elapsed,
    required List<HandshakeStageSnapshot> stages,
    this.attemptedProtocol,
    this.confirmedProtocol,
  }) : stages = List.unmodifiable(stages);

  final int attemptId;
  final bool isSimulated;
  final bool isReconnect;
  final Duration elapsed;
  final List<HandshakeStageSnapshot> stages;
  final String? attemptedProtocol;
  final String? confirmedProtocol;

  HandshakeStageSnapshot stage(HandshakeStageId id) => stages[id.index];

  bool get isComplete => stages.length == HandshakeStageId.values.length &&
      stages.every((s) =>
          s.status == HandshakeStageStatus.passed ||
          s.status == HandshakeStageStatus.failed ||
          s.status == HandshakeStageStatus.skipped);

  int get passedCount => stages.where((s) => s.status == HandshakeStageStatus.passed).length;
  int get failedCount => stages.where((s) => s.status == HandshakeStageStatus.failed).length;
  int get skippedCount => stages.where((s) => s.status == HandshakeStageStatus.skipped).length;

  /// Redacted human-readable diagnostics suitable for the clipboard.
  String formatDiagnosticsReport({Iterable<String> secrets = const []}) {
    final b = StringBuffer()
      ..writeln('Revline connection diagnostics')
      ..writeln('Attempt: $attemptId${isReconnect ? ' (reconnect)' : ''}')
      ..writeln('SIMULATED: ${isSimulated ? 'YES — NOT REAL VEHICLE HARDWARE' : 'no'}')
      ..writeln('Elapsed: ${formatHandshakeDuration(elapsed)}')
      ..writeln('Attempted protocol: ${attemptedProtocol ?? 'not reported'}')
      ..writeln('Confirmed protocol: ${confirmedProtocol ?? 'not confirmed'}');
    for (final stage in stages) {
      b.writeln();
      b.writeln('${stage.id.order}. ${stage.id.title}');
      b.writeln('   Status: ${stage.status.label} · ${formatHandshakeDuration(stage.elapsed)}');
      if (stage.summary.trim().isNotEmpty) b.writeln('   Summary: ${stage.summary.trim()}');
      if (stage.unsupportedOptional.isNotEmpty) {
        b.writeln('   Unsupported optional: ${stage.unsupportedOptional.join(', ')}');
      }
      if (stage.error != null && stage.error!.trim().isNotEmpty) {
        b.writeln('   Error: ${stage.error!.trim()}');
      }
      if (stage.recovery != null && stage.recovery!.trim().isNotEmpty) {
        b.writeln('   Recovery: ${stage.recovery!.trim()}');
      }
      for (final line in stage.evidence) {
        b.writeln('   [${line.prefix}] ${line.text}');
      }
    }
    return redactHandshakeText(b.toString().trimRight(), secrets: secrets);
  }

  @override
  String toString() =>
      'HandshakeAttemptSnapshot(attemptId: $attemptId, simulated: $isSimulated, reconnect: $isReconnect, '
      'passed: $passedCount/8, failed: $failedCount, skipped: $skippedCount)';
}

String formatHandshakeDuration(Duration d) {
  final ms = d.inMilliseconds < 0 ? 0 : d.inMilliseconds;
  if (ms < 1000) return '$ms ms';
  return '${(ms / 1000).toStringAsFixed(1)} s';
}

/// Owns the mutable state of one attempt and fences updates by [attemptId].
///
/// Uses a [Stopwatch] so stage/event timestamps are monotonic even if the
/// device wall clock jumps.
class HandshakeAttemptTracker {
  HandshakeAttemptTracker({
    required this.attemptId,
    bool isSimulated = false,
    this.isReconnect = false,
    Stopwatch? stopwatch,
  })  : _simulated = isSimulated,
        _sw = stopwatch ?? (Stopwatch()..start()) {
    if (stopwatch == null) _sw.start();
    _stages = [
      for (final id in HandshakeStageId.values) HandshakeStageSnapshot(id: id),
    ];
    _snapshot = _build();
  }

  final int attemptId;
  final bool isReconnect;
  final Stopwatch _sw;
  bool _simulated;
  late List<HandshakeStageSnapshot> _stages;
  late HandshakeAttemptSnapshot _snapshot;
  final Map<HandshakeStageId, Duration> _stageStartedAt = {};

  Stopwatch get stopwatch => _sw;
  Duration get elapsed => _sw.elapsed;
  bool get isSimulated => _simulated;
  HandshakeAttemptSnapshot get snapshot => _snapshot;
  List<HandshakeStageSnapshot> get stages => _snapshot.stages;

  /// Marks a demo/simulator link; allowed before/at stage 1 or 2.
  void markSimulated(bool value) {
    if (_simulated == value) return;
    _simulated = value;
    _snapshot = _build();
  }

  void _replace(HandshakeStageSnapshot next) {
    _stages = [
      for (final s in _stages) if (s.id == next.id) next else s,
    ];
  }

  HandshakeAttemptSnapshot _build() => HandshakeAttemptSnapshot(
        attemptId: attemptId,
        isSimulated: _simulated,
        isReconnect: isReconnect,
        elapsed: elapsed,
        stages: _stages,
        attemptedProtocol: _attempted,
        confirmedProtocol: _confirmed,
      );

  String? _attempted;
  String? _confirmed;

  /// Applies [event] only when it belongs to this attempt. Returns false when
  /// fenced out (stale/cancelled/superseded event).
  bool apply(HandshakeStageEvent event) {
    if (event.attemptId != attemptId) return false;
    final now = elapsed;
    final stageId = event.stage;
    final old = _stages[stageId.index];
    var status = event.status ?? old.status;
    if (event.status != null) {
      if (event.status == HandshakeStageStatus.running || event.status == HandshakeStageStatus.retrying) {
        _stageStartedAt.putIfAbsent(stageId, () => now);
      }
      if (event.status == HandshakeStageStatus.pending) {
        _stageStartedAt.remove(stageId);
      }
      if (status == HandshakeStageStatus.passed ||
          status == HandshakeStageStatus.failed ||
          status == HandshakeStageStatus.skipped) {
        _stageStartedAt[stageId] ??= now;
      }
    }
    final evidence = [...old.evidence];
    // [HandshakeStageEvent.evidenceLines] already includes [evidence] when set.
    for (final line in event.evidenceLines) {
      evidence.add(HandshakeEvidenceLine(
        line.direction,
        line.text,
        at: now,
      ));
    }
    final unsupported = <String>[...old.unsupportedOptional];
    for (final item in event.unsupportedOptional) {
      if (item.trim().isNotEmpty && !unsupported.contains(item)) unsupported.add(item);
    }
    final stageElapsed = status == HandshakeStageStatus.pending
        ? Duration.zero
        : now - (_stageStartedAt[stageId] ?? now);
    final started = _stageStartedAt[stageId];
    final effectiveElapsed = started == null ? old.elapsed : stageElapsed;
    if (event.attemptedProtocol != null && event.attemptedProtocol!.trim().isNotEmpty) {
      _attempted = event.attemptedProtocol!.trim();
    }
    if (event.confirmedProtocol != null && event.confirmedProtocol!.trim().isNotEmpty) {
      _confirmed = event.confirmedProtocol!.trim();
    }
    final String? nextError;
    final String? nextRecovery;
    if (event.status == null) {
      nextError = event.error ?? old.error;
      nextRecovery = event.recovery ?? old.recovery;
    } else if (event.status == HandshakeStageStatus.failed) {
      nextError = event.error ?? old.error;
      nextRecovery = event.recovery ?? old.recovery;
    } else if (event.status == HandshakeStageStatus.retrying) {
      nextError = event.error;
      nextRecovery = event.recovery;
    } else {
      nextError = null;
      nextRecovery = null;
    }
    _replace(HandshakeStageSnapshot(
      id: stageId,
      status: status,
      summary: event.summary ?? old.summary,
      elapsed: effectiveElapsed,
      evidence: evidence,
      unsupportedOptional: unsupported,
      error: nextError,
      recovery: nextRecovery,
    ));
    _snapshot = _build();
    return true;
  }

  /// Resets stages 2–8 while keeping the adapter-discovery stage, used when a
  /// reconnect starts a fresh attempt id.
  void resetTransportStages() {
    _stageStartedAt.clear();
    _stages = [
      for (final s in _stages)
        if (s.id == HandshakeStageId.discoverAdapter)
          s
        else
          HandshakeStageSnapshot(id: s.id),
    ];
    _attempted = null;
    _confirmed = null;
    _snapshot = _build();
  }
}
