# The `.revline` drive file (format 1)

One recorded drive. Written by *Record* on the phone or desktop (0.1.9 and later), read by the *Drives* viewer. Code: `packages/obd_core/lib/src/session/drive_session.dart`.

## Layout

UTF-8 text, one JSON object per line (JSON Lines). The file is written as the drive goes, so a recording cut short by a crash or a flat battery still opens: everything up to the last whole line is read, a torn last line is skipped and counted.

| Line | Starts with | Meaning |
|---|---|---|
| first | `{"revline":"session"` | Header |
| sample | `{"s":` | `{"s": seconds, "v": [one value per channel, or null]}` |
| event | `{"e":` | `{"e": "link lost", "s": 31.2}` (also `reconnected after 4.5 s (attempt 2)`, `gave up reconnecting`) |
| snapshot | `{"k":` | something read from the car at time `s` (see below) |
| end | `{"end":` | `{"end": true, "s": 1510.2, "rows": 15004}`; missing = recording was cut short |

Everything except samples starts with its own key, so a quick scan can read the metadata without decoding the samples.

## Header

```json
{"revline":"session","format":1,"app":"0.1.9","source":"android",
 "started":"2026-11-27T08:10:04.000-05:00",
 "car":{"vin":"WVWZZZ3CZEE512345","ecu":"ECM-EngineControl","calId":"06J906026CQ"},
 "adapter":{"name":"OBDLink MX+","kind":"ble","version":"STN2255 v5.10.3","protocol":"ISO 15765-4 CAN (11 bit, 500 kbaud)"},
 "demo":false,"units":"metric",
 "channels":[{"key":"0C","pid":12,"name":"Engine speed","short":"RPM","unit":"rpm","min":0,"max":8000,"decimals":0}, …,
             {"key":"volt","name":"Adapter voltage","short":"Voltage","unit":"V","min":10,"max":15,"decimals":2}]}
```

- `started` is local wall-clock time with its UTC offset; the viewer shows the wall-clock time as recorded.
- `source`: `android`, `windows`, `linux`, `macOS`, `iOS` (Flutter platform name).
- `car` holds what was known when recording started; identity read later arrives as an `identity` snapshot.
- Channel `key`: Mode 01 PID in hex (`"0C"`), computed values `"1001"`…`"1007"` (fuel rate, economy, trip economy, trip distance, trip fuel, boost, commanded AFR), `"volt"` for the adapter's voltage.
- Values are **metric, as the car reports them**, rounded to the channel's decimals + 2. `null` = not read in that cycle. Slow PIDs repeat their last value between reads.

## Snapshots

`{"k": kind, "s": seconds, …data}`. The latest of each kind is what the viewer shows.

| kind | data |
|---|---|
| `identity` | `vin`, `ecu`, `calId` |
| `codes` | `dtcs`: `[{"code":"P0301","kind":"stored","ecu":"7E8"}]`, kind = `stored` / `pending` / `permanent` |
| `freeze` | `dtc` (the code that stored it), `values`: `{"0C": 2410, "0D": 63, …}` (metric) |
| `readiness` | `mil`, `dtcCount`, `diesel`, `monitors`: `{"Catalyst": [available, complete], …}` |
| `modules` | `modules`: `[{"address":"01","name":"Engine","tx":2016,"rx":2024,"present":true,"part":"…","sw":"…","hw":"…","system":"…","coding":"…","dtcs":[{"code":"…","ftb":0,"status":9}]}]` |

Connecting writes `identity` and `readiness`; reading codes writes `codes`, `freeze` and `readiness`; a module scan writes `modules`. Whatever was already read when *Record* starts goes in at the top.

## Older CSV logs

0.1.x CSV logs (`time_s`, `Label (unit)` columns in display units, `voltage (V)`, `event`) open in the viewer as live data only. Columns are matched to PIDs by label; values stay in the units they were written in.

## Compatibility

Readers ignore keys they don't know. A future format bumps `format`; this reader refuses files that are not `"revline":"session"`.
