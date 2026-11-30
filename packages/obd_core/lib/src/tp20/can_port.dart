import 'dart:async';

import '../demo/tp20_sim.dart';

/// Raw 11-bit CAN frames in and out, the way a TP2.0 tester needs them.
///
/// One [exchange] sends one frame and returns what arrived on [listenId]
/// until the bus went quiet: that is how an ELM327 in raw mode works
/// (`ATCAF0`, one frame per command, replies until its timeout), and a
/// simulator or a PCAN / SocketCAN adapter can do the same.
abstract class CanPort {
  /// Send [frame] and return every frame received on [listenId] (11-bit id;
  /// for 0x2xx ids [listenAny2xx] widens it to every 0x200–0x2FF answer)
  /// until nothing more arrives, oldest first. An empty list means no answer.
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false});

  /// Put the port back the way the rest of the app expects it (e.g. the
  /// ELM327 back to ISO-TP formatting). Safe to call more than once.
  Future<void> release();
}

/// A [CanPort] on a [Tp20SimBus]: the simulated modules answer at once.
class SimCanPort implements CanPort {
  SimCanPort(this.bus, {this.dropTesterFrame});
  final Tp20SimBus bus;

  /// Test hook: return true to "lose" a frame the tester sends.
  final bool Function(CanFrame f)? dropTesterFrame;

  /// Frames the modules sent that nobody listened for (wrong id).
  final ignored = <CanFrame>[];

  @override
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false}) async {
    if (dropTesterFrame?.call(frame) ?? false) return const [];
    final out = <CanFrame>[];
    for (final f in bus.send(frame)) {
      final hit = f.id == listenId || (listenAny2xx && f.id >= 0x200 && f.id <= 0x2FF);
      (hit ? out : ignored).add(f);
    }
    return out;
  }

  @override
  Future<void> release() async {}
}
