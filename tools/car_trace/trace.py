#!/usr/bin/env python3
"""Trace a real side-view photo of each catalogue model into an SVG line drawing.

For every row of app/lib/data/cars/car_catalogue.dart:
  1. search Wikimedia Commons for freely licensed photos of the model,
  2. cut the car out of its background (rembg, U^2-Net),
  3. keep only true side views (cut-out about 2-3.6 times wider than tall),
  4. turn the car to face left, then trace its outline and inner edges
     (panel gaps, windows, wheels, lights) into simplified line paths.

Output, per model: <slug>.svg and <slug>.json (photo credit, licence, source
page), plus index.json. With --view 34 it traces a front three-quarter photo
instead, into <slug>-34.svg / <slug>-34.json / index-34.json. The drawings are adaptations of the photos, so each
keeps its photo's licence and needs its credit shown. They are published as
release files, never bundled with the app or committed to the repository.

Usage: python trace.py --out out/ [--only "Audi A5"] [--limit N] [--photo FILE --slug SLUG]
"""
from __future__ import annotations

import argparse
import io
import json
import re
import sys
import time
from dataclasses import dataclass
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
CATALOGUE = ROOT / "app/lib/data/cars/car_catalogue.dart"
API = "https://commons.wikimedia.org/w/api.php"
UA = "RevlineCarTrace/1.0 (https://github.com/walladanger/Revline; car line drawings)"
FREE = re.compile(r"^(cc[- ]by(-sa)?([- ]\d(\.\d)?)?|cc0|public domain|pd.*)$", re.I)

# Width of the traced drawing; paths are written in these units.
W = 1000


@dataclass
class Row:
    make: str
    model: str
    style: str
    year_from: int | None

    @property
    def slug(self) -> str:
        return car_slug(self.make, self.model, self.year_from)


def _s(t: str) -> str:
    return re.sub(r"^-+|-+$", "", re.sub(r"[^a-z0-9]+", "-", t.lower()))


def car_slug(make: str, model: str, year_from: int | None) -> str:
    """Same as CarSpec.slug in car_shape.dart."""
    parts = [_s(make), _s(model)]
    if year_from:
        parts.append(str(year_from))
    return "_".join(parts)


def read_catalogue() -> list[Row]:
    rows = []
    pat = re.compile(r"CarSpec\('([^']+)', '([^']+)', BodyStyle\.(\w+), \d+, \d+, \d+(?:, from: (\d+))?")
    for m in pat.finditer(CATALOGUE.read_text()):
        rows.append(Row(m[1], m[2], m[3], int(m[4]) if m[4] else None))
    return rows


# ── finding a photo ──


def search(session, row: Row, view: str = "side") -> list[dict]:
    """Freely licensed Commons photos of the model, best side-view candidates first."""
    q = f'"{row.make}" "{row.model}"'
    if row.year_from:
        q += f" {row.year_from}"
    params = {
        "action": "query", "format": "json", "generator": "search", "gsrnamespace": 6,
        "gsrsearch": f"{q} filetype:bitmap", "gsrlimit": 40,
        "prop": "imageinfo", "iiprop": "url|size|mime|extmetadata", "iiurlwidth": 1400,
    }
    r = session.get(API, params=params, timeout=30)
    r.raise_for_status()
    pages = (r.json().get("query") or {}).get("pages") or {}
    out = []
    for p in pages.values():
        ii = (p.get("imageinfo") or [{}])[0]
        meta = ii.get("extmetadata") or {}
        lic = (meta.get("LicenseShortName") or {}).get("value", "")
        if not FREE.match(lic.strip()) or ii.get("mime") not in ("image/jpeg", "image/png"):
            continue
        w, h = ii.get("width", 0), ii.get("height", 0)
        if w < 800 or h == 0:
            continue
        title = p.get("title", "")
        t = title.lower()
        score = 0
        if view == "side" and any(k in t for k in ("side", "profile", "seitenansicht", "lateral")):
            score += 3
        if view == "34":
            if any(k in t for k in ("front", "vorne", "frontansicht", "3/4", "three-quarter")):
                score += 3
            if any(k in t for k in ("rear", "heck", "back", "side view", "profile")):
                score -= 4
        if row.model.lower().split()[0] in t:
            score += 2
        if any(k in t for k in ("interior", "engine", "dashboard", "badge", "logo", "wheel", "rear view", "heck")):
            score -= 5
        score += min(w / h, 2.5) if view == "side" else 0
        out.append({
            "title": title, "thumb": ii.get("thumburl") or ii.get("url"), "page": ii.get("descriptionurl"),
            "license": lic, "licenseUrl": (meta.get("LicenseUrl") or {}).get("value", ""),
            "author": re.sub(r"<[^>]+>", "", (meta.get("Artist") or {}).get("value", "")).strip() or "Unknown",
            "score": score,
        })
    return sorted(out, key=lambda c: -c["score"])


# ── cutting out and tracing ──

_rembg = None


def cut_out(img: Image.Image) -> np.ndarray:
    """RGBA with the background removed."""
    global _rembg
    if _rembg is None:
        from rembg import new_session, remove  # noqa: PLC0415

        _rembg = (new_session("u2net"), remove)
    sess, remove = _rembg
    return np.array(remove(img.convert("RGB"), session=sess).convert("RGBA"))


def side_view(rgba: np.ndarray, view: str = "side") -> tuple[np.ndarray, np.ndarray] | None:
    """The car cropped to its outline, as (gray, mask): a side view turned to
    face left, or a front three-quarter view as shot. None when the cut-out
    doesn't look like the view asked for."""
    mask = (rgba[:, :, 3] > 128).astype(np.uint8) * 255
    n, labels, stats, _ = cv2.connectedComponentsWithStats(mask)
    if n < 2:
        return None
    big = 1 + int(np.argmax(stats[1:, cv2.CC_STAT_AREA]))
    mask = np.where(labels == big, 255, 0).astype(np.uint8)
    x, y, w, h = cv2.boundingRect(mask)
    lo, hi = (2.0, 3.8) if view == "side" else (1.25, 2.0)
    if h == 0 or not lo <= w / h <= hi:
        return None  # not this view
    fill = cv2.countNonZero(mask[y:y + h, x:x + w]) / float(w * h)
    if fill < 0.55:
        return None  # badly cut out
    gray = cv2.cvtColor(rgba[y:y + h, x:x + w, :3], cv2.COLOR_RGB2GRAY)
    mask = mask[y:y + h, x:x + w]
    # Face left: the nose is lower than the tail near each end.
    cols = lambda a, b: int(np.mean([np.count_nonzero(mask[:, c]) for c in range(a, b)]))  # noqa: E731
    k = max(2, w // 16)
    if view == "side" and cols(0, k) > cols(w - k, w):
        gray, mask = gray[:, ::-1].copy(), mask[:, ::-1].copy()
    s = W / w
    size = (W, max(1, round(h * s)))
    return cv2.resize(gray, size, interpolation=cv2.INTER_AREA), cv2.resize(mask, size, interpolation=cv2.INTER_NEAREST)


def trace(gray: np.ndarray, mask: np.ndarray) -> list[list[tuple[int, int]]]:
    """Polylines: the outline first, then the strongest inner edges."""
    lines = []
    outer, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    o = max(outer, key=cv2.contourArea)
    o = cv2.approxPolyDP(o, 1.6, True)
    lines.append([tuple(map(int, p[0])) for p in o] + [tuple(map(int, o[0][0]))])
    inner = cv2.erode(mask, np.ones((9, 9), np.uint8))
    g = cv2.bilateralFilter(gray, 7, 40, 7)
    v = float(np.median(g[inner > 0])) if np.any(inner) else 128.0
    edges = cv2.Canny(g, int(max(0, 0.66 * v)), int(min(255, 1.33 * v)))
    edges[inner == 0] = 0
    edges = cv2.morphologyEx(edges, cv2.MORPH_CLOSE, np.ones((3, 3), np.uint8))
    cs, _ = cv2.findContours(edges, cv2.RETR_LIST, cv2.CHAIN_APPROX_NONE)
    cs = [c for c in cs if cv2.arcLength(c, False) > 60]
    cs.sort(key=lambda c: -cv2.arcLength(c, False))
    budget = 2400  # points: keeps a drawing about 10-20 KB
    for c in cs[:160]:
        a = cv2.approxPolyDP(c, 1.8, False)
        pts = [tuple(map(int, p[0])) for p in a]
        if len(pts) < 2:
            continue
        budget -= len(pts)
        if budget < 0:
            break
        lines.append(pts)
    return lines


def to_svg(lines, h: int) -> str:
    d = []
    for ln in lines:
        d.append("M" + " L".join(f"{x} {y}" for x, y in ln))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {h}" fill="none" stroke="#000" '
            f'stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="{" ".join(d)}"/></svg>')


def drawing_from(img: Image.Image, view: str = "side"):
    sv = side_view(cut_out(img), view)
    if sv is None:
        return None
    gray, mask = sv
    return to_svg(trace(gray, mask), mask.shape[0])


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--only", help='e.g. "Audi A5": rows whose "make model" contains this')
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--photo", type=Path, help="trace one local photo (testing)")
    ap.add_argument("--slug", default="sample")
    ap.add_argument("--view", choices=("side", "34"), default="side",
                    help="side view (<slug>.svg) or front three-quarter view (<slug>-34.svg)")
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)

    if a.photo:
        svg = drawing_from(Image.open(a.photo), a.view)
        if svg is None:
            print("not a clean side view", file=sys.stderr)
            return 1
        (a.out / f"{a.slug}.svg").write_text(svg)
        return 0

    import requests  # noqa: PLC0415

    s = requests.Session()
    s.headers["User-Agent"] = UA
    rows = read_catalogue()
    if a.only:
        rows = [r for r in rows if a.only.lower() in f"{r.make} {r.model}".lower()]
    if a.limit:
        rows = rows[: a.limit]
    suffix = "" if a.view == "side" else "-34"
    index, missing = {}, []
    for row in rows:
        done = False
        try:
            cands = search(s, row, a.view)
        except Exception as e:  # noqa: BLE001
            print(f"{row.slug}: search failed: {e}", file=sys.stderr)
            cands = []
        for c in cands[:8]:
            try:
                r = s.get(c["thumb"], timeout=60)
                r.raise_for_status()
                svg = drawing_from(Image.open(io.BytesIO(r.content)), a.view)
            except Exception as e:  # noqa: BLE001
                print(f"{row.slug}: {c['title']}: {e}", file=sys.stderr)
                continue
            finally:
                time.sleep(0.5)  # be gentle with Commons
            if svg is None:
                continue
            credit = {k: c[k] for k in ("title", "page", "author", "license", "licenseUrl")}
            (a.out / f"{row.slug}{suffix}.svg").write_text(svg)
            (a.out / f"{row.slug}{suffix}.json").write_text(json.dumps(credit, ensure_ascii=False))
            index[row.slug + suffix] = credit
            print(f"{row.slug}: {c['title']} ({c['license']})")
            done = True
            break
        if not done:
            missing.append(row.slug)
            print(f"{row.slug}: no clean side view found", file=sys.stderr)
    (a.out / f"index{suffix}.json").write_text(json.dumps({"drawings": index, "missing": missing}, indent=1, ensure_ascii=False))
    print(f"{len(index)} traced, {len(missing)} missing")
    return 0


if __name__ == "__main__":
    sys.exit(main())
