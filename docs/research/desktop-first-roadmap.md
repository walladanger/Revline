# Desktop-first Revline roadmap

## Direction

Keep shared vehicle data and recording formats usable on Android and desktop. Give the desktop room for multiple charts, comparisons and diagnostic workspaces. A phone can collect data independently, transfer a saved session later, or connect to a desktop when a secure link is available.

SpaceLab `obdh2` is a CubeSat project and is excluded from the automotive integration backlog.

## Delivery sequence

| Work | Intended behavior | Verification |
| --- | --- | --- |
| CAN trace analysis | Open or paste classic SocketCAN `candump -L` data in the desktop Terminal workspace. Group by interface and ID, show frame count, payload changes, last payload and mean interval. | Parser tests, invalid frame tests, desktop layout and file picker checks. |
| Passive collection | Add a receive-only capture source for supported interfaces, with bounded buffers, timestamps, loss counters and explicit start/stop. Discover hardware capabilities before offering capture. | Simulated frames, backpressure, disconnect and hardware validation. |
| Phone transfer and live link | Export/import recordings from the phone, then add an authenticated optional live desktop link. Keep local files usable while offline. | Interrupted transfers, duplicate imports, authentication and reconnect tests. |
| Drive recording and home sync | Offer an opt-in record-every-drive setting with clear start/stop rules, local storage limits and an optional authenticated home destination. Queue uploads when offline and expose status and retry. | Reconnect, duplicate prevention, retention, consent and network failure tests. |
| Performance and care | Store per-car hardware upgrades and ECU tunes with source and confidence. Show estimated power and torque only when evidence supports them. Offer editable maintenance advice for severe use. | Persistence, units, estimates and advisory tests. Verify intervals against manufacturer guidance. |
| SmolAgent desktop workspace | Import a diagnostic case containing selected drive data, codes and vehicle context. Integrate a themed desktop interface with user-controlled sharing and review of manual references. | Case validation, privacy, offline behavior and matching Revline theme. |
| Reference data and simulation | Catalog verified protocol definitions and simulated ECU fixtures with provenance and licensing. Expand coverage as evidence arrives. | Replay fixtures and track unsupported formats explicitly. |

## Current increment

The desktop Terminal has an offline CAN trace viewer. It accepts classic data frames in the timestamped `candump -L` format, up to 8 MiB of file data. Unsupported, malformed and out-of-order frames are counted as skipped. CAN FD, remote frames and error frames remain future work. It does not capture from a physical bus or send traffic.

The existing Revline drive library already imports `.revline` and CSV files. The secure live link, automatic upload, upgrade database and embedded SmolAgent remain planned. No home destination or agent access is configured by this change.

## OpenBot assignments when connected

The coordinator should retain ownership of integration. Once the local bridge reports a connected API and opted-in agents, dispatch separate research tasks for passive interface compatibility and test fixtures, drive synchronization design, and SmolAgent case import and theme integration. Record request and delivery IDs in the task tracker and inspect the final answers. A queued delivery is not completion. Keep credentials out of task text and do not grant agents additional permissions automatically.
