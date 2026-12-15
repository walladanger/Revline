# Desktop-first Revline roadmap

## Direction

Keep shared vehicle data and recording formats usable on Android and desktop. Give the desktop room for multiple charts, comparisons and diagnostic workspaces. A phone can collect data independently, transfer a saved session later, or connect to a desktop when a secure link is available.

SpaceLab `obdh2` is a CubeSat project and is excluded from the automotive integration backlog.

## Delivery sequence

| Work | Intended behavior | Verification |
| --- | --- | --- |
| CAN workspace | Keep live adapter traffic, saved trace analysis and the adapter console together in the desktop navigation. Show direction, timestamps, filtering and a payload inspector. | Desktop layout, navigation, filtering and pause/resume checks. |
| CAN collection and communication | Add capture for supported interfaces with bounded buffers, timestamps, loss counters and explicit start/stop. Retain bidirectional diagnostic requests and replies through the adapter console. Evaluate separately authorized active CAN operations against hardware capabilities and vehicle safety. | Simulated frames, backpressure, disconnect, request/response and hardware validation. |
| Phone transfer and live link | Export/import recordings from the phone, then add an authenticated optional live desktop link. Keep local files usable while offline. | Interrupted transfers, duplicate imports, authentication and reconnect tests. |
| Drive recording and home sync | Offer an opt-in record-every-drive setting with clear start/stop rules, local storage limits and an optional authenticated home destination. Queue uploads when offline and expose status and retry. | Reconnect, duplicate prevention, retention, consent and network failure tests. |
| Performance and care | Store per-car hardware upgrades and ECU tunes with source and confidence. Show estimated power and torque only when evidence supports them. Offer editable maintenance advice for severe use. | Persistence, units, estimates and advisory tests. Verify intervals against manufacturer guidance. |
| Reference data and simulation | Catalog verified protocol definitions and simulated ECU fixtures with provenance and licensing. Expand coverage as evidence arrives. | Replay fixtures and track unsupported formats explicitly. |
| SmolAgent integration, last | Keep SmolAgent as a separate project. Once it is ready, evaluate a documented API for importing selected diagnostic cases and presenting a Revline-themed interface. Leave the original repository untouched and avoid cloning or copying its code. | Case validation, privacy, offline behavior and matching Revline theme. |

## Current increment

The desktop CAN workspace combines live adapter traffic, trace analysis and the existing adapter console. Live traffic shows buffered adapter requests and replies. Trace analysis accepts classic data frames in timestamped `candump -L` format, up to 8 MiB of file data. Unsupported, malformed and out-of-order frames are counted as skipped. Its inspector shows the latest payload by interface and ID. Physical raw capture, CAN FD and raw frame transmission remain future work. The existing console can send adapter commands and receive responses when connected.

Receive-only capture is useful for observing an existing bus without adding traffic. Active diagnostic requests are a separate capability with different hardware and safety requirements. Plan both modes in the same workspace, with explicit controls and clear indication of the active mode. A phone-to-desktop link should also support authenticated communication in both directions where the workflow needs it.

The existing Revline drive library already imports `.revline` and CSV files. The secure live link, automatic upload and upgrade database remain planned. SmolAgent is deferred until the end of the desktop-first work and is to remain a separate entity. No home destination or agent access is configured by this change.

## OpenBot assignments when connected

The coordinator should retain ownership of integration. Once the local bridge reports a connected API and opted-in agents, dispatch separate research tasks for passive interface compatibility and test fixtures, drive synchronization design, and SmolAgent case import and theme integration. Record request and delivery IDs in the task tracker and inspect the final answers. A queued delivery is not completion. Keep credentials out of task text and do not grant agents additional permissions automatically.
