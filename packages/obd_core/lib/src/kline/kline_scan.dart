import '../log/rev_log.dart';
import '../tp20/kwp2000.dart';
import '../uds/module_scan.dart';
import 'kline_port.dart';
import 'kline_sessions.dart';

final _log = RevLog.of('modules');

/// Addresses the K-line scan wakes, in order: the CAN scan's addresses plus
/// a few that were mostly K-line-only on older VW-group cars.
List<String> klineScanAddresses() => {...vagScanAddresses(), '35', '45', '76'}.toList()..sort();

const _extraNames = {
  '35': 'Central locking',
  '45': 'Interior monitoring',
  '76': 'Park assist',
};

String _nameOf(String address) {
  for (final m in vagUdsModules) {
    if (m.address == address) return m.name;
  }
  return vagTp20Module(address)?.name ?? _extraNames[address] ?? 'Module $address';
}

/// Read-only module scan through a K-line (KKL 409.1) cable. Each address is
/// tried with ISO 14230 fast init first (≈0.5 s, and the only init newer
/// KWP2000 ECUs accept), then with the 5-baud wake-up for KW1281 and older
/// KWP2000 modules (≈2.7 s). KW1281 modules give their identification and
/// fault list (07), KWP2000 ones `1A 9B` and `18`. Nothing is written or
/// cleared.
Future<List<ModuleResult>> scanKLineModules(
  KLinePort port, {
  List<String>? addresses,
  List<int> bauds = const [10400, 9600, 4800],
  bool fastInit = true,
  void Function(int done, int total, ModuleResult latest)? onProgress,
}) async {
  final list = addresses ?? klineScanAddresses();
  final out = <ModuleResult>[];
  for (final a in list) {
    final r = ModuleResult(UdsModule(a, _nameOf(a), 0, 0));
    final address = int.parse(a, radix: 16);
    try {
      var fast = false;
      var init = fastInit ? await port.fastInit(address) : null;
      if (init != null) {
        fast = true;
      } else {
        init = await port.wake(address, bauds: bauds);
      }
      if (init != null) {
        r
          ..present = true
          ..channel = fast ? '0x$a, fast init' : '0x$a at ${init.baud} baud';
        if (init.isKw1281) {
          r.transport = 'K-line KW1281';
          final s = Kw1281Session(port);
          await s.connect();
          final id = s.partAndComponent;
          r
            ..partNumber = id.part
            ..systemName = id.component;
          for (final f in await s.readFaults()) {
            r.dtcs.add(UdsDtc.kw1281(f.codeText, f.elaboration));
          }
          await s.end();
        } else if (init.isKwp2000) {
          r.transport = 'K-line KWP2000';
          final s = KwpKLineSession(port, address);
          final ident = KwpIdent.parse(await s.request(const [0x1A, 0x9B]));
          if (ident != null) {
            r
              ..partNumber = ident.partNumber
              ..softwareVersion = ident.softwareVersion
              ..systemName = ident.component;
          }
          for (final req in const [
            [0x18, 0x00, 0xFF, 0x00],
            [0x18, 0x02, 0xFF, 0x00],
          ]) {
            final reply = await s.request(req);
            if (kwpPositive(reply, 0x18)) {
              r.dtcs.addAll(parseKwpDtcs(reply, sae: a == '01').map(UdsDtc.kwp));
              break;
            }
          }
          await s.stop();
        } else {
          r
            ..transport = 'K-line'
            ..note = 'Keywords ${init.kb1.toRadixString(16)} ${init.kb2.toRadixString(16)}: not KW1281 or KWP2000';
        }
      }
    } on KLineException catch (e) {
      r.note = e.message;
    }
    _log.fine('K-line $a ${r.module.name}: ${r.present ? 'found (${r.transport})' : 'no answer'}');
    out.add(r);
    onProgress?.call(out.length, list.length, r);
  }
  return out;
}
