class SimulatorClientSession {
  SimulatorClientSession({
    required this.id,
    required this.remoteAddress,
    required this.connectedAt,
  });

  final int id;
  final String remoteAddress;
  final DateTime connectedAt;
  int commands = 0;
  String lastCommand = '';
  bool active = true;
  DateTime? disconnectedAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'remoteAddress': remoteAddress,
        'connectedAt': connectedAt.toUtc().toIso8601String(),
        'commands': commands,
        'lastCommand': lastCommand,
        'active': active,
        if (disconnectedAt != null) 'disconnectedAt': disconnectedAt!.toUtc().toIso8601String(),
      };
}
