#!/usr/bin/env python3
"""Build a Revline data pack of manufacturer live values from OBDb signal sets.

OBDb (https://github.com/OBDb) publishes one repository per model with a
`signalsets/v3/default.json` describing mode 22 requests and how to decode
them. This tool turns one or more of those repositories into a `revline-pack`
JSON file whose `uds.live` rows `obd_core`'s `BrandLivePid` reads.

OBDb data is licensed CC BY-SA 4.0. The generated pack keeps that licence and
its credit in `meta.notice`; it is installed by the user like any other pack and
must not be committed to this repository or bundled in the app build.

Only what Revline reads safely today is converted: 11-bit CAN, normal
addressing, service 22. J1979 (service 01) rows are skipped because `obd_core`
already has them; 29-bit, extended-address and K-line commands are skipped and
counted in the summary.

Usage:
  python3 tools/obdb_to_pack.py --year 2014 --id vag-audi-a5-2014 --wmi WAU --wmi WUA \\
      --title "Audi A5 2014 live values (OBDb)" --out revline-vag-audi-a5-2014.pack \\
      path/to/OBDb/Audi-A5 [path/to/OBDb/Audi ...]

  One pack for several cars (rows that differ between them are tagged with
  that car's VIN prefixes, so the app only shows a car its own rows):
  python3 tools/obdb_to_pack.py --year 2014 --id vag-2014 --title "VAG 2014 (OBDb)" \\
      --out revline-vag-2014.pack path/to/OBDb/Audi-A5=WAU,WUA,TRU path/to/OBDb/Volkswagen-CC=WVW,WVG,3VW
"""

from __future__ import annotations

import argparse
import datetime as _dt
import gzip
import json
import sys
from pathlib import Path

NOTICE = (
    "Live-value definitions from the Open Vehicle Database (OBDb, https://github.com/OBDb), "
    "licensed CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/). "
    "Converted to the Revline pack format by tools/obdb_to_pack.py; this pack is shared "
    "under the same licence. Sources: {sources}."
)

UNITS = {
    "celsius": "°C",
    "fahrenheit": "°F",
    "percent": "%",
    "degrees": "°",
    "newtonMeters": "Nm",
    "milliseconds": "ms",
    "seconds": "s",
    "minutes": "min",
    "hours": "h",
    "bars": "bar",
    "kilopascal": "kPa",
    "psi": "psi",
    "kilometers": "km",
    "miles": "mi",
    "meters": "m",
    "centimeters": "cm",
    "millimeters": "mm",
    "volts": "V",
    "millivolts": "mV",
    "amps": "A",
    "milliamps": "mA",
    "ampereHours": "Ah",
    "kilowattHours": "kWh",
    "watts": "W",
    "milliohms": "mΩ",
    "rpm": "rpm",
    "kilometersPerHour": "km/h",
    "liters": "l",
    "metersPerSecondSquared": "m/s²",
    "radians": "rad",
    "gravity": "g",
}

STATE_UNITS = {
    "offon": {0: "Off", 1: "On"},
    "noyes": {0: "No", 1: "Yes"},
}


def matches_year(flt: dict | None, year: int) -> bool:
    """OBDb's model-year filter: a missing filter applies to every year;
    `from` > `to` means "outside the gap" (year >= from or year <= to)."""
    if not flt:
        return True
    lo, hi, years = flt.get("from"), flt.get("to"), flt.get("years") or []
    if lo is not None and hi is not None:
        if lo < hi and lo <= year <= hi:
            return True
        if lo >= hi and (year >= lo or year <= hi):
            return True
    elif hi is not None:
        if year <= hi:
            return True
    elif lo is not None:
        if year >= lo:
            return True
    return year in years


def convert_signal(cmd: dict, sig: dict) -> dict:
    fmt = sig.get("fmt") or {}
    unit_key = fmt.get("unit") or ""
    row: dict = {
        "id": sig["id"],
        "did": cmd["cmd"]["22"].upper(),
        "name": sig.get("name") or sig["id"],
        "unit": UNITS.get(unit_key, ""),
        "tx": cmd["hdr"].upper(),
    }
    if "rax" in cmd:
        row["rx"] = cmd["rax"].upper()
    if sig.get("path"):
        row["group"] = sig["path"]
    row["len"] = int(fmt["len"])
    if fmt.get("bix"):
        row["bix"] = int(fmt["bix"])
    if fmt.get("sign"):
        row["signed"] = True
    if fmt.get("blsb"):
        row["lsbFirst"] = True
    for key in ("mul", "div", "add"):
        if key in fmt:
            row[key] = fmt[key]
    if "max" in fmt:
        # OBDb clamps to [min, max] with min defaulting to 0.
        row["min"] = fmt.get("min", 0)
        row["max"] = fmt["max"]
    if "map" in fmt:
        texts = {}
        for raw, v in fmt["map"].items():
            texts[str(int(raw))] = (v.get("description") or v.get("value")) if isinstance(v, dict) else str(v)
        row["map"] = texts
    elif unit_key in STATE_UNITS and row["len"] == 1:
        row["map"] = {str(k): t for k, t in STATE_UNITS[unit_key].items()}
    return row


def year_fields(flt: dict | None) -> dict:
    """OBDb's year filter as row keys, for packs that cover every year:
    `years` [from, to], `yearGap` when from > to ("outside the gap"), and
    `yearList` for single years."""
    if not flt:
        return {}
    out: dict = {}
    lo, hi = flt.get("from"), flt.get("to")
    if lo is not None or hi is not None:
        out["years"] = [lo, hi]
        if lo is not None and hi is not None and lo >= hi:
            out["yearGap"] = True
    if flt.get("years"):
        out["yearList"] = sorted(int(y) for y in flt["years"])
    return out


def convert(repos: list[Path], year: int | None) -> tuple[list[dict], dict]:
    """Rows for one model year, or for every year (year None) with each
    row keeping OBDb's year filter."""
    rows: list[dict] = []
    seen: set[tuple] = set()
    skipped = {"other_service": 0, "not_11bit": 0, "extended_address": 0, "kline": 0, "year": 0, "duplicate": 0}
    for repo in repos:
        path = repo / "signalsets" / "v3" / "default.json"
        data = json.loads(path.read_text(encoding="utf-8"))
        for cmd in data.get("commands", []):
            service = cmd.get("cmd") or {}
            if set(service) != {"22"}:
                skipped["other_service"] += 1
                continue
            if len(cmd.get("hdr", "")) != 3:
                skipped["not_11bit"] += 1
                continue
            if "eax" in cmd or "tst" in cmd:
                skipped["extended_address"] += 1
                continue
            if "proto" in cmd:
                skipped["kline"] += 1
                continue
            if year is not None and not matches_year(cmd.get("filter"), year):
                skipped["year"] += 1
                continue
            years = {} if year is not None else year_fields(cmd.get("filter"))
            for sig in cmd.get("signals", []):
                key = (cmd["hdr"].upper(), service["22"].upper(), sig["id"], json.dumps(years, sort_keys=True))
                if key in seen:
                    skipped["duplicate"] += 1
                    continue
                seen.add(key)
                rows.append({**convert_signal(cmd, sig), **years})
    return rows, skipped


def parse_repo_arg(arg: str) -> tuple[Path, list[str]]:
    """`path` or `path=WAU,WUA`: a repo, and the VIN prefixes its rows are for."""
    path, _, wmi = arg.partition("=")
    return Path(path), [w.strip().upper() for w in wmi.split(",") if w.strip()]


def merge_cars(per_car: list[tuple[list[dict], list[str]]], field: str = "wmi", keep_all: bool = False) -> list[dict]:
    """Combine rows from several cars. A row that decodes the same way on
    every car that has it is kept once; it is tagged with those cars' WMIs
    unless every car has it. Rows that differ stay separate, each tagged
    with its own car's WMIs."""
    all_wmi = sorted({w for _, wmi in per_car for w in wmi})
    merged: dict[str, dict] = {}
    for rows, wmi in per_car:
        for row in rows:
            # OBDb ids carry the model (A5_…, CC_…), so they don't count.
            key = json.dumps({k: v for k, v in row.items() if k != "id"}, sort_keys=True)
            if key in merged:
                merged[key].setdefault("_wmi", set()).update(wmi)
            else:
                merged[key] = dict(row, _wmi=set(wmi))
    out = []
    for row in merged.values():
        wmi = row.pop("_wmi")
        if wmi and (keep_all or sorted(wmi) != all_wmi):
            row[field] = sorted(wmi)
        out.append(row)
    return out


def build_pack(repos: list, year: int | None, pack_id: str, title: str, make: str, today: _dt.date,
               wmi: list[str] | None = None, models: dict[str, list[str]] | None = None) -> tuple[dict, dict]:
    """`repos` holds paths, or `(path, [wmi…])` pairs to combine several cars
    into one pack with rows tagged per car. With `models` (repo name → VIN
    model codes, plus `_makes`: make repo name → WMIs), rows are tagged by
    make and model code: a make-wide pack. A make repo's rows are the
    fallback for that make's models that have no repo of their own."""
    pairs = [(Path(r[0]), [w.upper() for w in r[1]]) if isinstance(r, tuple) else (Path(r), []) for r in repos]
    skipped: dict = {}
    if models is not None:
        makes = models.get("_makes", {})
        codes_of = {k: [c.upper() for c in v] for k, v in models.items() if not k.startswith("_")}
        rows = []
        for make, make_wmi in makes.items():
            per_model, fallback = [], []
            for path, _ in pairs:
                if path.name != make and not path.name.startswith(make + "-"):
                    continue
                got, sk = convert([path], year)
                for k, v in sk.items():
                    skipped[k] = skipped.get(k, 0) + v
                if path.name == make:
                    fallback.extend(got)
                elif codes_of.get(path.name):
                    per_model.append((got, codes_of[path.name]))
            known = sorted({c for _, cs in per_model for c in cs})
            tagged = merge_cars(per_model, "models", keep_all=True)
            # OBDb's make repo is the fallback for models without their own repo.
            for r in fallback:
                r["notModels"] = known
            for r in tagged + fallback:
                r["wmi"] = sorted(w.upper() for w in make_wmi)
            rows.extend(tagged + fallback)
        wmi = sorted({w.upper() for w in (wmi or [])} | {w.upper() for ws in makes.values() for w in ws})
    elif any(w for _, w in pairs):
        per_car = []
        for path, car_wmi in pairs:
            rows, sk = convert([path], year)
            per_car.append((rows, car_wmi))
            for k, v in sk.items():
                skipped[k] = skipped.get(k, 0) + v
        rows = merge_cars(per_car)
        wmi = sorted({w.upper() for w in (wmi or [])} | {w for _, cw in pairs for w in cw})
    else:
        rows, skipped = convert([p for p, _ in pairs], year)
    sources = ", ".join(f"OBDb/{p.name}" for p, _ in pairs)
    pack = {
        "meta": {
            "format": "revline-pack",
            "schema": 1,
            "id": pack_id,
            "make": make,
            "title": title,
            "wmi": [w.upper() for w in (wmi or [])],
            "version": today.strftime("%Y.%m.%d"),
            "built": _dt.datetime(today.year, today.month, today.day, tzinfo=_dt.timezone.utc).isoformat(),
            "counts": {"live": len(rows)},
            "notice": NOTICE.format(sources=sources),
        },
        "uds": {"live": rows},
    }
    return pack, skipped


def write_pack(pack: dict, out: Path) -> None:
    """A `.pack` file is gzipped JSON, which is what the app installs; any
    other name gets plain JSON for reading."""
    data = (json.dumps(pack, ensure_ascii=False, indent=1) + "\n").encode("utf-8")
    out.write_bytes(gzip.compress(data, mtime=0) if out.suffix == ".pack" else data)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("repos", nargs="+", type=parse_repo_arg,
                    help="checked-out OBDb model repositories; write PATH=WAU,WUA to combine several cars "
                         "into one pack, tagging car-specific rows with those VIN prefixes")
    ap.add_argument("--year", type=int, help="model year; OBDb filters rows by year. Leave out for every year "
                                             "(rows keep OBDb's year filter)")
    ap.add_argument("--models", type=Path, help="JSON file: OBDb repo name → VIN model codes (characters 7–8). "
                                                 "Tags each model's rows so one pack covers a whole make")
    ap.add_argument("--id", required=True, help="pack id, e.g. vag-audi-a5-2014")
    ap.add_argument("--title", required=True)
    ap.add_argument("--make", default="Volkswagen Group")
    ap.add_argument("--wmi", action="append", default=[],
                    help="VIN prefix (first 3 characters) the pack covers, e.g. WAU; repeat for more. "
                         "The app picks the pack whose WMI matches the car's VIN.")
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args(argv)

    models = None
    if args.models:
        models = json.loads(args.models.read_text(encoding="utf-8"))
    pack, skipped = build_pack(args.repos, args.year, args.id, args.title, args.make, _dt.date.today(), args.wmi, models)
    write_pack(pack, args.out)
    live = pack["uds"]["live"]
    modules = sorted({r["tx"] for r in live})
    print(f"{args.out}: {len(live)} live values on {len(modules)} modules ({', '.join(modules)})")
    print("skipped: " + ", ".join(f"{k} {v}" for k, v in skipped.items() if v))
    return 0


if __name__ == "__main__":
    sys.exit(main())
