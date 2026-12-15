import 'package:flutter_test/flutter_test.dart';
import 'package:revline/ui/features/connect/connect_sheet.dart';

void main() {
  test('LAN-bound simulator is not labeled when the target is loopback', () {
    for (final host in ['127.0.0.1', 'localhost', '::1', '[::1]']) {
      expect(
        isLocalSimulatorTarget(
          host: host,
          port: 35000,
          serverRunning: true,
          currentPort: 35000,
          currentBind: '192.168.1.5',
        ),
        isFalse,
        reason: '$host must not match a simulator listening only on the LAN bind',
      );
    }
  });

  test('LAN-bound simulator is labeled at its bind address', () {
    expect(
      isLocalSimulatorTarget(
        host: '192.168.1.5',
        port: 35000,
        serverRunning: true,
        currentPort: 35000,
        currentBind: '192.168.1.5',
      ),
      isTrue,
    );
  });

  test('loopback-bound simulator is labeled for loopback aliases', () {
    for (final host in ['127.0.0.1', 'localhost', '::1', '[::1]']) {
      expect(
        isLocalSimulatorTarget(
          host: host,
          port: 35000,
          serverRunning: true,
          currentPort: 35000,
          currentBind: '127.0.0.1',
        ),
        isTrue,
        reason: '$host is a loopback alias of the loopback bind',
      );
    }
  });

  test('only the running server port is labeled', () {
    expect(
      isLocalSimulatorTarget(
        host: '127.0.0.1',
        port: 35001,
        serverRunning: true,
        currentPort: 35000,
        currentBind: '127.0.0.1',
      ),
      isFalse,
    );
    expect(
      isLocalSimulatorTarget(
        host: '127.0.0.1',
        port: 35000,
        serverRunning: false,
        currentPort: 35000,
        currentBind: '127.0.0.1',
      ),
      isFalse,
    );
  });
}
