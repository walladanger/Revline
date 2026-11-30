# Header details panel and REC pill — design

2026-11-29 · approved by Warwick ("Finish it") · branch `feature/header-details` off `feature/glass-bars`

## Why

On a phone the top bar cuts the protocol line off ("ISO 15765-4 (CAN 11…") and there is no way to see the
rest of the connection (bus speed, adapter serial speed, chip, refresh rate …) without leaving Live. The
record button is a hollow red circle that doesn't read as "record".

## Approaches

| | Approach | Trade-off |
| --- | --- | --- |
| **A (picked)** | Drop-down panel under the bar | Stays on Live; covers the top gauges while open |
| B | Bottom sheet | Room for everything, but covers the gauges and needs a swipe to close |
| C | Jump to Vehicle → car → Details | No new screen, but leaves Live |

Warwick picked A.

## Decided with Warwick

- Tap the car / protocol area to drop the details down under the bar; tap the bar again to close.
- When nothing is connected the tap still opens Connect.
- Record button becomes a labelled pill: outlined red "● REC" when idle, solid red "■ m:ss" with a running
  time while recording; tap to start / stop.
- While recording the pill has a slight red glow on its outline that pulses slowly: 2 s per pulse, strength 3
  of 5 (glow blur 5 → 13 px, spread 0 → 2 px, opacity 0.23 → 0.58).

## Claude's calls (shown to Warwick, not corrected)

- The panel opens when the adapter is connected, connecting, reconnecting or waiting for the car; idle or
  failed opens Connect. A ▾ / ▲ next to the protocol shows it opens.
- The second line shows the short protocol ("CAN 11/500"); the full ATDP text is in the panel.
- The panel floats over the page (doesn't push it), blurred like the glass bars when they are on, and closes
  on: tap the bar again, tap outside, page change, disconnect.
- Groups: **Car bus** (protocol, CAN ID size, bus speed from the protocol: CAN 500 / 250 kbit/s, J1850 PWM
  41.6 kbit/s, VPW 10.4 kbit/s, K-line 10.4 kbaud; USER1/2 "set in the adapter"), **Adapter** (name, link,
  chip, description, clone warning, serial speed), **Live** (state, refresh, sensors supported, reconnects,
  recording time + rows), **Car** (VIN, engine computer, calibration ID). Unknown values show "—".
- Serial speed: the speed the serial transport connected at (`SerialObdTransport.activeBaud`); BLE, Wi-Fi,
  demo show "none (… link)".
- Buttons: *Adapter settings* (Connect sheet, which the bar tap used to open) and *Car details* (Vehicle →
  connected car → Details tab).
- The Hz readout leaves the bar on phone widths (< 560 px); wide screens keep it.
- Studio style keeps its "● Record ▾" pill (gets the same glow) and gets the same tap-to-open.
- Reduced motion (system "remove animations"): the glow is steady.
- Cost: the glow is driven by a 20 fps timer, not a 60 fps ticker, and sits in its own repaint boundary, so a
  recording on an otherwise idle page doesn't run the bar blur 60 times a second.
- Version 0.1.13-header.1.

## Not in this change

A setting to keep the panel open; changes to the Vehicle → Details tab.
