# Bluetooth reliability

This work improves Revline's handling of inconsistent ELM327-family adapters. It cannot add protocols or electrical interfaces missing from the dongle.

## First increment

- Cancel/disconnect closes pending transports. A late completion is disposed and cannot replace the current adapter state. Both ELM and native dongle paths are covered.
- Remember the selected adapter only after its protocol handshake succeeds, including adapter-ready with the ignition off. Preference write failures do not break a working connection.
- Validate BLE notification/indication and write properties. Probe saved/known/unknown ELM channels with ATI and try alternatives when a cached pair does not answer. Limit candidate count and probe duration.
- Save a BLE layout only after ELM initialization or the native dongle acknowledgement. Native dongles never receive ASCII probes. Existing 19/20-byte write limits remain in place.

Public regression boundaries are VehicleRepository.connect/disconnect, successful-adapter persistence through TransportSpec, and BleObdTransport with a fake platform radio. Tests use synthetic data, without owner VINs or adapter addresses from captured logs.

## Next increments

- Recover scanning state after permission/startup errors; respond to Bluetooth availability and late advertising information.
- Require a matching positive vehicle response before reporting the car connected.
- Keep capability history by stable adapter identity instead of display name.
- Add small redacted fixtures from historical sessions and measure real-adapter behavior.

## Native dongle capture follow-up

The three captured OBDeleven 2 bring-up attempts establish a BLE link and
receive framed bytes, but none contains the SetProtocol acknowledgement this
client implements. Those exact fragmented replies now have replay tests.
They produce an explicit native-protocol mismatch instead of claiming radio
silence, and a link that closes during a write fails promptly. Unmatched
frames are bounded in memory.

Neither native SetProtocol acknowledgement nor an ELM prompt/OK alone means the car is connected.
A complete positive Mode 01 PID 00 reply is required before live polling;
otherwise the adapter waits for the car, with the existing reconnect owner.

This does not establish OBDeleven hardware compatibility. A successful
official-app BLE capture, including its connection setup, is still needed to
implement the missing device-specific exchange. Captured replies are not
reinterpreted as success and no authentication flow is guessed.

## Checks

PR checks use Flutter 3.50.1, matching the existing build workflow. Run obd_core tests, app analysis and app tests excluding screenshot captures. A physical Android/adapter check remains required: cold connect, Cancel during bring-up, repeated reconnect, ignition off/on, Bluetooth off/on, out-of-range recovery and background/foreground.

Keep automatic reconnect owned by VehicleRepository. Do not add a second transport reconnect loop or infer hardware support from an ELM version banner.

