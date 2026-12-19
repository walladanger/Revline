# Prompt for a local agent: trace a line drawing of every car

Copy everything below the line into a coding agent running on your own computer
(Claude Code, Codex or similar) from a clone of `walladanger/Revline`. It can run
for hours. It only writes into `tools/car_trace/out/` and your catalogue file.
It publishes nothing until you say so.

---

You are working in a clone of the Revline repository. Read `AGENTS.md` first and
follow it. The task is **PROD-060.6** (car picture on the garage card). Work on the
branch `feat/prod-060.6-car-photo-banner`, or on a new branch from it.

## Goal

Make a line drawing of every car model that has a true likeness of that model.
Each model gets two drawings:

- a side view: `<slug>.svg`
- a front three-quarter view: `<slug>-34.svg`

Each drawing is traced from a real, freely licensed photo. The tools already
exist:

- `tools/car_trace/trace.py` finds photos on Wikimedia Commons, removes the
  background (rembg), checks the view, and traces the car into an SVG. It also
  writes the photo credit to `<slug>.json`. Read the whole script before you
  start.
- `app/lib/data/cars/car_catalogue.dart` is the list of models. Each row has
  make, model, body style, length, height and wheelbase in mm, plus optional
  from and to years.
- `app/lib/data/cars/car_shape.dart` holds `CarSpec.slug`, which must stay the
  same as `car_slug()` in `trace.py`.

## Steps

1. **Set up.**
   `python3 -m venv .venv && .venv/bin/pip install -r tools/car_trace/requirements.txt`.
   The first run downloads the 176 MB background-removal model to `~/.rembg`.

2. **Grow the catalogue to every model.** The current file has about 220 rows,
   which only covers the major sellers. Add the missing models, one row per
   model generation, for every make sold in the US, UK, EU, Canada and
   Australia from 1996 (the OBD-II start) to now.
   - Get the list of makes and models from the NHTSA vPIC API
     (`https://vpic.nhtsa.dot.gov/api/vehicles/GetModelsForMakeYear/make/{make}/modelyear/{year}?format=json`)
     and from Wikidata. Wikidata generations are instances of "automobile
     model" (Q3231690), with dimensions in P2043 (length), P2048 (height) and
     P3039 (wheelbase).
   - Take length, height and wheelbase from the manufacturer's published spec
     sheet or from Wikidata. If you can't find a number from a source, leave
     the row out. Never guess or estimate one.
   - Split a model into generations only where its shape changed. Use `from`
     and `to` years for this.
   - Keep the file format exactly as it is (`CarSpec(...)` rows). Do not change
     any Dart code.
   - Then run `cd app && flutter test test/car_shape_test.dart test/traced_drawings_test.dart`.
     It must pass.

3. **Trace.** Run both views over the whole catalogue. Resume where you left
   off: skip any slug that already has its `.svg` in `out/`.
   ```
   .venv/bin/python tools/car_trace/trace.py --out tools/car_trace/out
   .venv/bin/python tools/car_trace/trace.py --out tools/car_trace/out --view 34
   ```
   Keep the 0.5 s pause between downloads, and keep the `User-Agent` set to the
   script's own value. Wikimedia blocks clients that hammer it. If you get
   HTTP 429, wait and retry with backoff.

4. **Check every drawing.** Render each SVG to a PNG (for example with
   `cairosvg`), look at it, and delete any that fail these checks:
   - It is the wrong model or generation. Compare it with the Commons page
     linked in its `.json` file.
   - It is not the requested view. A side view must be a clean profile facing
     left. A `-34` view must show the front and one side.
   - Part of the car is missing, other objects (people, other cars, signs) are
     traced in, or the drawing is mostly noise.

   For each deleted drawing, try the next candidate photo. Add a
   `--skip-title` option to `trace.py` if you need one. If 8 candidates fail,
   record the slug as missing. Do not loosen the licence filter.

5. **Licensing rules.** These can't be relaxed.
   - Only use photos licensed CC0, public domain, CC BY or CC BY-SA, which
     `trace.py` already filters for.
   - Never use photos from manufacturer websites, press kits, dealer sites or
     stock agencies, even when they look free. They are copyrighted.
   - Every drawing keeps its `.json` credit file with the author, licence and
     source page.

6. **Report.** Write `tools/car_trace/out/REPORT.md` with:
   - the number of models
   - how many side views and three-quarter views were traced
   - the missing slugs
   - total size, raw and gzipped
   - 20 sample PNGs placed side by side

   Commit only the catalogue change and any `trace.py` fixes, on the branch,
   with the AGENTS.md task record updated. **Do not commit `out/`.**

7. **Publish only when the owner says so.** Upload with
   `gh release upload car-drawings tools/car_trace/out/*.svg tools/car_trace/out/*.json --clobber`.
   Create the release first if it doesn't exist (see
   `.github/workflows/car-drawings.yml`). The app downloads each drawing from
   that release by slug.

## Done means

- Every catalogue row has either a checked side view or is listed as missing.
- Most rows also have a three-quarter view.
- The report exists, the tests pass, and the branch is pushed.
