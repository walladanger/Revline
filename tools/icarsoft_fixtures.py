#!/usr/bin/env python3
"""
icarsoft_fixtures.py - turn iCarsoft VCI DataLog traces into Revline test fixtures.

Usage:
  python tools/icarsoft_fixtures.py "I:\\CAR SOFTWARE\\iCarsoft OBD2\\DataLog" [out_dir]
  (out_dir defaults to packages/obd_core/test/fixtures next to this script)

Writes:
  vag_module_map.json        every module that answered, per car: VAG address, protocol, CAN ids / TP2.0 address, part no
  vag_tp20_modules.json      per car and TP2.0 address: channel setup, parameters and the request -> reply pairs seen
  vag_tp20_cc_engine.json.gz the full CC engine TP2.0 sessions (KWP2000 ident, group list, measuring blocks, fault list)

The traces are the owner's own scans of his own cars. Privacy and safety rules applied here:
  * both VINs are replaced with VINREDACTED00000N (ASCII, same length) wherever they appear
  * the immobiliser (VAG 25, TP2.0 0x14) keeps only its part number; its replies are not written
  * a trace that contains SecurityAccess (0x27) is refused

DataLog format (iCarsoft code V25.081 / VDB V34.30, worked out 2026-11-28):
  0x000-0x0FF  text header "Key:Value\\n", zero padded
  0x100-       every byte except 0x00 and 0x81 is XOR 0x81; records:
               u16 BE len | u16 BE seq | u32 BE timestamp (us, wraps) | u8 type | body
  0x31 protocol name (STUDS = ISO-TP, TP20, TP16, BOSCH/KWP2000 = K-line)   0x21 module name   0x23 part no / ODX
  0x51 tester->car, 0x52 car->tester: u8 sub (0x1D/0x1E for frames, 0x05 = app text) | u16 BE n | u16 LE chan |
               u16 LE innerlen | frame;  CAN frame = u8 dlc | u32 LE id | data (multi-frame messages stored reassembled:
               every frame's first byte dropped except the very first. TP2.0 = header byte, then per message 2 length
               bytes + payload, bit 7 of the length = another message follows; ISO-TP = PCI + whole payload)
  body "02 00 00" = no answer
"""
import gzip, json, os, re, struct, sys, collections

KEY = 0x81
VINS = {}  # real VIN -> placeholder, filled per run
VIN_RE = re.compile(rb"[A-HJ-NPR-Z0-9]{17}")


def deob(b):
    return bytes(x if x in (0, KEY) else x ^ KEY for x in b)


def parse_log(path):
    b = open(path, "rb").read()
    head = b[:256].split(b"\0", 1)[0].decode("latin1")
    hdr = dict(l.split(":", 1) for l in head.splitlines() if ":" in l)
    body = deob(b[256:])
    i = 0
    recs = []
    while i + 2 <= len(body):
        n = struct.unpack_from(">H", body, i)[0]
        if n < 7 or i + 2 + n > len(body):
            break
        r = body[i + 2:i + 2 + n]
        i += 2 + n
        seq, ts = struct.unpack_from(">HI", r, 0)
        recs.append((seq, ts, r[6], r[7:]))
    if i != len(body):
        raise SystemExit(f"{path}: parsed {i} of {len(body)} bytes - format changed?")
    return hdr, recs


def lpstr(pl, off=2):
    out = []
    while off < len(pl):
        n = pl[off]
        out.append(pl[off + 1:off + 1 + n].decode("latin1").rstrip("~").strip())
        off += 2 + n
    return [s for s in out if s]


def hx(b):
    return " ".join(f"{x:02X}" for x in b)


def redact(b):
    b = bytes(b)
    for real, fake in VINS.items():
        b = b.replace(real, fake)
    return b


def frame_of(pl):
    """(dlc, can_id, data) for a 0x51/0x52 frame record, None for no answer, 'text' for app notes."""
    if pl[0] not in (0x1D, 0x1E):
        return "text"
    if len(pl) < 12:
        return None
    inner = struct.unpack_from("<H", pl, 5)[0]
    fr = pl[7:7 + inner - 2]
    return fr[0], struct.unpack_from("<I", fr, 1)[0], fr[5:]


def is_setup(cid, data):
    return 0x200 <= cid <= 0x2FF and len(data) == 7 and data[1] in (0xC0, 0xD0, 0xD6, 0xD7, 0xD8)


def tp20_messages(data):
    """The KWP messages in one stored TP2.0 transfer: a length with bit 7 set is followed by another message."""
    if not (data and data[0] >> 4 in (0, 1, 2, 3) and len(data) >= 3):
        return None
    out = []
    pos = 1
    while pos + 1 < len(data):
        more = data[pos] & 0x80
        n = ((data[pos] & 0x7F) << 8) | data[pos + 1]
        out.append(bytes(data[pos + 2:pos + 2 + n]))
        pos += 2 + n
        if not more:
            break
    return out


def tp20_payload(data):
    m = tp20_messages(data)
    return m[0] if m else None


def chain_hex(msgs):
    return " | ".join(hx(redact(m)) for m in msgs)


def isotp_payload(data):
    if not data:
        return None
    if data[0] >> 4 == 0:
        return data[1:1 + (data[0] & 0xF)]
    if data[0] >> 4 == 1 and len(data) >= 2:
        return data[2:2 + (((data[0] & 0xF) << 8) | data[1])]
    return None


def walk(path):
    """Yield events: ('proto', name) ('name', s) ('part', s) ('vin', s) ('tx'|'rx', t_ms, proto, cid, data) ('none', t_ms)."""
    hdr, recs = parse_log(path)
    prev = recs[0][1]
    t_us = 0
    proto = ""
    for seq, ts, ty, pl in recs:
        # u32 microsecond counter: modular step, so a wrap is a small forward step. The VCI also jumps
        # (a block of records offset by about -107 s / +4080 s, a restart at a new menu); those steps
        # count as 1 ms so times stay monotonic and reply times inside a block stay exact.
        d = (ts - prev) & 0xFFFFFFFF
        if d >= 0x80000000:
            d -= 1 << 32
        if d < -10000 or d > 60_000_000:
            d = 1000
        t_us += max(d, 0)
        prev = ts
        t = round(t_us / 1000.0, 1)
        if ty == 0x31:
            proto = (lpstr(pl) or [""])[0]
            yield ("proto", proto)
        elif ty == 0x21:
            yield ("name", (lpstr(pl) or [""])[0])
        elif ty == 0x23:
            yield ("part", (lpstr(pl) or [""])[0])
        elif ty in (0x02, 0x12):
            yield ("vin", (lpstr(pl) or [""])[0])
        elif ty in (0x51, 0x52):
            f = frame_of(pl)
            if f == "text":
                continue
            if f is None:
                yield ("none", t)
                continue
            dlc, cid, data = f
            yield ("tx" if ty == 0x51 else "rx", t, proto, cid, bytes(data))


def scan_modules(path):
    """Group a scan trace by target. Returns (vin, targets) where targets[key] holds protocol, ids, name, part, pairs."""
    vin = ""
    targets = collections.OrderedDict()
    tgt = None
    last_ok = None
    pending = None
    for ev in walk(path):
        k = ev[0]
        if k == "vin":
            vin = ev[1]
        elif k == "name":
            if last_ok:
                targets[last_ok].setdefault("names", [])
                if ev[1] not in targets[last_ok]["names"]:
                    targets[last_ok]["names"].append(ev[1])
        elif k == "part":
            if last_ok:
                targets[last_ok]["part"] = ev[1]
        elif k == "none":
            pending = None
        elif k in ("tx", "rx"):
            _, t, proto, cid, data = ev
            if proto in ("TP20", "TP16"):
                if k == "tx" and is_setup(cid, data) and data[1] == 0xC0:
                    tgt = ("tp20", data[0])
                    e = targets.setdefault(tgt, {"proto": "tp20", "logical": data[0], "pairs": []})
                    e["setup_request"] = hx(data)
                    continue
                if tgt is None or tgt[0] != "tp20":
                    continue
                e = targets[tgt]
                if k == "rx" and is_setup(cid, data) and data[1] == 0xD0:
                    e["setup_reply_id"] = f"{cid:03X}"
                    e["setup_reply"] = hx(data)
                    e["tester_rx"] = f"{data[2] | (data[3] & 0x0F) << 8:03X}"
                    e["tester_tx"] = f"{data[4] | (data[5] & 0x0F) << 8:03X}"
                    continue
                if data[:1] == b"\xA0" and k == "tx":
                    e["params_request"] = hx(data)
                    continue
                if data[:1] == b"\xA1" and k == "rx":
                    e["params_reply"] = hx(data)
                    continue
                msgs = tp20_messages(data)
                p = msgs[0] if msgs else None
                if k == "rx" and msgs and len(msgs) > 1:
                    p = msgs  # a chain
            elif proto == "STUDS":
                if k == "tx":
                    tgt = ("uds", cid)
                    targets.setdefault(tgt, {"proto": "uds", "tx": f"{cid:03X}", "pairs": []})
                e = targets.get(tgt) if tgt else None
                if e is None or e["proto"] != "uds":
                    continue
                if k == "rx":
                    e["rx"] = f"{cid:03X}"
                p = isotp_payload(data)
            else:
                continue
            if not p:
                continue
            chain = p if isinstance(p, list) else [bytes(p)]
            if k == "tx":
                pending = bytes(chain[0])
            elif pending is not None:
                first = chain[0]
                if first[:1] == b"\x7F" and first[2:3] == b"\x78" and len(chain) == 1:
                    continue  # response pending, the real answer follows
                e["pairs"].append((pending, chain))
                if first[:1] != b"\x7F":
                    last_ok = tgt
                pending = None
    return vin, targets


def strip_addr(name):
    m = re.match(r"^([0-9A-F]{2}) (.*)$", name)
    return (m.group(1), m.group(2)) if m else ("", name)


def cc_engine_sessions(path, logical=0x01):
    """Every TP2.0 channel to [logical] in one trace, in order, with timing and the ECU's first-frame header byte."""
    sessions = []
    cur = None
    pending = None
    for ev in walk(path):
        if ev[0] not in ("tx", "rx"):
            continue
        _, t, proto, cid, data = ev
        if proto not in ("TP20", "TP16"):
            continue
        if ev[0] == "tx" and is_setup(cid, data) and data[1] == 0xC0:
            cur = {"t_open": t, "setup_request": hx(data), "exchanges": []} if data[0] == logical else None
            if cur is not None:
                sessions.append(cur)
            pending = None
            continue
        if cur is None:
            continue
        if ev[0] == "rx" and is_setup(cid, data):
            cur["setup_reply_id"] = f"{cid:03X}"
            cur["setup_reply"] = hx(data)
            continue
        if data[:1] == b"\xA0":
            cur["params_request"] = hx(data)
            continue
        if data[:1] == b"\xA1" and ev[0] == "rx":
            cur.setdefault("params_reply", hx(data))
            continue
        if data[:1] == b"\xA8":
            cur["closed_" + ev[0]] = t
            continue
        msgs = tp20_messages(data)
        if not msgs:
            continue
        if ev[0] == "tx":
            pending = (t, bytes(msgs[0]))
        elif pending:
            cur["exchanges"].append([pending[0], hx(redact(pending[1])), chain_hex(msgs), data[0], round(t - pending[0], 1)])
            pending = None
    return sessions


def main():
    src = sys.argv[1]
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "packages", "obd_core", "test", "fixtures")
    os.makedirs(out, exist_ok=True)
    logs = {f: os.path.join(src, f) for f in sorted(os.listdir(src)) if f.endswith(".bin") and os.path.getsize(os.path.join(src, f)) > 256 and f != "LOGIDEXSAVE.bin"}
    # refuse SecurityAccess traces, collect VINs
    for f, p in logs.items():
        for ev in walk(p):
            if ev[0] == "vin" and ev[1] and ev[1].encode() not in VINS:
                VINS[ev[1].encode()] = f"VINREDACTED{len(VINS) + 1:06d}".encode()
            if ev[0] == "tx" and not is_setup(ev[3], ev[4]):
                pl = tp20_payload(ev[4]) if ev[2] in ("TP20", "TP16") else isotp_payload(ev[4]) if ev[2] == "STUDS" else None
                if pl and pl[0] == 0x27:
                    raise SystemExit(f"{f}: SecurityAccess (0x27) in the trace - not used for fixtures")
    cars = {"WAULFAFR": "Audi A5 8T 2014 (US)", "WVWBP7AN": "VW CC 2014 (US, PQ46)"}

    def car_of(vin):
        return next((v for k, v in cars.items() if vin.startswith(k)), "unknown car")

    # one scan trace per car (the A5 Auto Scan, the CC full scan)
    scans = [f for f in logs if "_SCN_" in f and f.startswith("AUDI")] + [f for f in logs if "_TBC_" in f]
    module_map = {"about": "Modules that answered iCarsoft scans of the owner's two cars (VCI DataLog traces, 2026). "
                           "Built by tools/icarsoft_fixtures.py; VINs removed.", "cars": []}
    tp20 = {"about": "TP2.0 channel setup, parameters and KWP2000 / UDS request->reply pairs per module, from the same traces. "
                     "Immobiliser replies are not kept.", "cars": []}
    for f in scans:
        vin, targets = scan_modules(logs[f])
        car = car_of(vin)
        mods = []
        tmods = []
        for key, e in targets.items():
            if not e.get("names") or not e["pairs"]:
                continue
            for nm in e["names"]:
                addr, name = strip_addr(nm)
                row = {"address": addr, "name": name, "protocol": e["proto"], "part": e.get("part", "")}
                if e["proto"] == "uds":
                    row.update(tx=e["tx"], rx=e.get("rx", ""))
                else:
                    row.update(logical=f"{e['logical']:02X}", tester_tx=e.get("tester_tx", ""), tester_rx=e.get("tester_rx", ""))
                mods.append(row)
            if e["proto"] == "tp20":
                addr, name = strip_addr(e["names"][0])
                immo = addr == "25"
                seen = set()
                pairs = []
                if not immo:
                    for q, r in e["pairs"]:
                        k = (q, tuple(r))
                        if k not in seen:
                            seen.add(k)
                            pairs.append([hx(redact(q)), chain_hex(r)])
                tmods.append({"address": addr, "name": name, "logical": f"{e['logical']:02X}", "part": e.get("part", ""),
                              "setup_request": e.get("setup_request", ""), "setup_reply_id": e.get("setup_reply_id", ""),
                              "setup_reply": e.get("setup_reply", ""), "params_request": e.get("params_request", ""),
                              "params_reply": e.get("params_reply", ""), "tester_tx": e.get("tester_tx", ""),
                              "tester_rx": e.get("tester_rx", ""),
                              **({"pairs_omitted": "immobiliser"} if immo else {"pairs": pairs})})
        module_map["cars"].append({"car": car, "source": f, "modules": sorted(mods, key=lambda m: m["address"])})
        tp20["cars"].append({"car": car, "source": f, "modules": sorted(tmods, key=lambda m: m["address"])})
    eng = {"about": "Every TP2.0 channel the iCarsoft VCI opened to the CC engine (06J906027GP, MED17.5, logical 0x01) "
                    "in one View Data session: ident, group list, ~3,900 measuring-block reads (live engine), fault list. "
                    "exchanges = [t_ms request, request, reply, ECU first-frame header byte, reply time ms]. VIN removed.",
           "car": "VW CC 2014 (US, PQ46)", "source": "VW_SCN_V3430_EN_LOG0006.bin",
           "sessions": cc_engine_sessions(logs["VW_SCN_V3430_EN_LOG0006.bin"])}
    blobs = {"vag_module_map.json": json.dumps(module_map, indent=1),
             "vag_tp20_modules.json": json.dumps(tp20, indent=1)}
    for name, text in blobs.items():
        for real in VINS:
            assert real.decode() not in text, f"VIN left in {name}"
        open(os.path.join(out, name), "w", encoding="utf-8", newline="\n").write(text + "\n")
    etext = json.dumps(eng, separators=(",", ":"))
    for real in VINS:
        assert real.decode() not in etext
        assert hx(real) not in etext
    with gzip.GzipFile(os.path.join(out, "vag_tp20_cc_engine.json.gz"), "wb", mtime=0) as fh:
        fh.write(etext.encode())
    n = sum(len(s["exchanges"]) for s in eng["sessions"])
    print(f"module map: {sum(len(c['modules']) for c in module_map['cars'])} modules; "
          f"tp20 modules: {sum(len(c['modules']) for c in tp20['cars'])}; engine: {len(eng['sessions'])} channels, {n} exchanges")


if __name__ == "__main__":
    main()
