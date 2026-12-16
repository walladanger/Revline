import datetime as dt
import gzip
import json
import tempfile
import unittest
from pathlib import Path

from obdb_to_pack import build_pack, matches_year, write_pack, year_fields

SAMPLE = Path(__file__).parent / "testdata" / "obdb_sample"


class ObdbToPackTest(unittest.TestCase):
    def build(self, year):
        return build_pack([SAMPLE], year, "test-pack", "Test", "VAG", dt.date(2026, 12, 14))

    def test_year_filter_follows_obdb(self):
        self.assertTrue(matches_year(None, 2014))
        self.assertTrue(matches_year({"from": 2010, "to": 2015}, 2014))
        self.assertFalse(matches_year({"from": 2010, "to": 2015}, 2016))
        self.assertFalse(matches_year({"to": 2009, "from": 2016}, 2014))
        self.assertTrue(matches_year({"to": 2009, "from": 2016}, 2017))
        self.assertTrue(matches_year({"years": [2014]}, 2014))

    def test_rows_and_skips(self):
        pack, skipped = self.build(2014)
        live = pack["uds"]["live"]
        self.assertEqual([r["id"] for r in live], ["SAMPLE_OIL_T", "SAMPLE_CABIN_T", "SAMPLE_AC_ON", "SAMPLE_GEAR"])
        self.assertEqual(skipped["duplicate"], 1)
        self.assertEqual(skipped["year"], 1)
        self.assertEqual(skipped["other_service"], 1)
        self.assertEqual(skipped["not_11bit"], 1)
        self.assertEqual(skipped["extended_address"], 1)
        _, later = self.build(2017)
        self.assertEqual(later["year"], 1, "the 2010-2015 command drops out instead")

    def test_row_format(self):
        live = {r["id"]: r for r in self.build(2014)[0]["uds"]["live"]}
        oil = live["SAMPLE_OIL_T"]
        self.assertEqual(oil["tx"], "7E0")
        self.assertEqual(oil["rx"], "7E8")
        self.assertEqual(oil["did"], "ABCD")
        self.assertEqual(oil["unit"], "°C")
        self.assertEqual(oil["group"], "Engine")
        self.assertEqual((oil["len"], oil["div"], oil["add"]), (16, 10, -273.1))
        cabin = live["SAMPLE_CABIN_T"]
        self.assertTrue(cabin["signed"])
        self.assertEqual((cabin["min"], cabin["max"]), (-64, 63.5))
        ac = live["SAMPLE_AC_ON"]
        self.assertEqual((ac["bix"], ac["len"]), (15, 1))
        self.assertEqual(ac["map"], {"0": "Off", "1": "On"})
        self.assertEqual(live["SAMPLE_GEAR"]["map"], {"1": "Reverse", "3": "First gear"})
        self.assertNotIn("min", live["SAMPLE_GEAR"], "enumerations have no max, so no clamp")

    def test_wmi_lets_the_app_match_the_car(self):
        pack, _ = build_pack([SAMPLE], 2014, "p", "T", "VAG", dt.date(2026, 12, 14), ["wau", "WUA"])
        self.assertEqual(pack["meta"]["wmi"], ["WAU", "WUA"])

    def test_one_pack_for_two_cars_tags_rows_that_differ(self):
        with tempfile.TemporaryDirectory() as tmp:
            other = Path(tmp) / "Other-Car"
            sets = other / "signalsets" / "v3"
            sets.mkdir(parents=True)
            data = json.loads((SAMPLE / "signalsets" / "v3" / "default.json").read_text(encoding="utf-8"))
            data["commands"][0]["signals"][0]["fmt"]["div"] = 100  # same DID, different scaling
            for cmd in data["commands"][2:]:
                for sig in cmd["signals"]:
                    sig["id"] = sig["id"].replace("SAMPLE_", "OTHER_")  # OBDb ids name the model
            (sets / "default.json").write_text(json.dumps(data), encoding="utf-8")
            pack, _ = build_pack([(SAMPLE, ["WAU"]), (other, ["wvw"])], 2014, "p", "T", "VAG", dt.date(2026, 12, 14))
        live = pack["uds"]["live"]
        self.assertEqual(pack["meta"]["wmi"], ["WAU", "WVW"])
        oil = [r for r in live if r["id"] == "SAMPLE_OIL_T"]
        self.assertEqual(sorted((r["div"], r["wmi"]) for r in oil), [(10, ["WAU"]), (100, ["WVW"])])
        shared = [r for r in live if r["id"] != "SAMPLE_OIL_T"]
        self.assertTrue(all(r["id"].startswith("SAMPLE_") for r in shared), "the first car's id is kept")
        self.assertEqual(len(shared), 3, "identical rows are kept once")
        self.assertTrue(all("wmi" not in r for r in shared), "rows every car has need no tag")

    def test_every_year_keeps_obdb_year_filters(self):
        self.assertEqual(year_fields({"from": 2010, "to": 2015}), {"years": [2010, 2015]})
        self.assertEqual(year_fields({"from": 2016, "to": 2009}), {"years": [2016, 2009], "yearGap": True})
        self.assertEqual(year_fields({"years": [2015, 2014]}), {"yearList": [2014, 2015]})
        pack, skipped = build_pack([SAMPLE], None, "p", "T", "VAG", dt.date(2026, 12, 14))
        self.assertEqual(skipped["year"], 0)
        cabin = [r for r in pack["uds"]["live"] if r["id"] == "SAMPLE_CABIN_T"]
        self.assertEqual(cabin[0]["years"], [2010, 2015])

    def test_make_wide_pack_tags_rows_by_model_code(self):
        with tempfile.TemporaryDirectory() as tmp:
            def variant(name, div):
                data = json.loads((SAMPLE / "signalsets" / "v3" / "default.json").read_text(encoding="utf-8"))
                data["commands"][0]["signals"][0]["fmt"]["div"] = div
                sets = Path(tmp) / name / "signalsets" / "v3"
                sets.mkdir(parents=True)
                (sets / "default.json").write_text(json.dumps(data), encoding="utf-8")
                return Path(tmp) / name
            a5, a4, cc = variant("Audi-A5", 10), variant("Audi-A4", 10), variant("Volkswagen-CC", 100)
            audi = variant("Audi", 1000)
            pack, _ = build_pack([audi, a5, a4, cc], 2014, "p", "T", "VAG", dt.date(2026, 12, 14),
                                 models={"_makes": {"Audi": ["WAU"], "Volkswagen": ["WVW"]},
                                         "Audi-A5": ["8t", "8F"], "Audi-A4": ["8K"], "Volkswagen-CC": ["3C"]})
        live = pack["uds"]["live"]
        self.assertEqual(pack["meta"]["wmi"], ["WAU", "WVW"])
        oil = sorted((r["div"], r["wmi"], r.get("models"), r.get("notModels")) for r in live if r["did"] == "ABCD")
        self.assertEqual(oil, [
            (10, ["WAU"], ["8F", "8K", "8T"], None),    # A5 and A4 rows are the same, kept once
            (100, ["WVW"], ["3C"], None),               # the CC's own scaling
            (1000, ["WAU"], None, ["8F", "8K", "8T"]),  # make fallback, hidden on known models
        ])

    def test_dot_pack_files_are_gzipped_json(self):
        pack, _ = self.build(2014)
        with tempfile.TemporaryDirectory() as d:
            write_pack(pack, Path(d) / "x.pack")
            self.assertEqual(json.loads(gzip.decompress((Path(d) / "x.pack").read_bytes())), pack)
            write_pack(pack, Path(d) / "x.json")
            self.assertEqual(json.loads((Path(d) / "x.json").read_text(encoding="utf-8")), pack)

    def test_meta_carries_the_licence(self):
        meta = self.build(2014)[0]["meta"]
        self.assertEqual(meta["format"], "revline-pack")
        self.assertEqual(meta["version"], "2026.12.14")
        self.assertEqual(meta["counts"], {"live": 4})
        self.assertIn("CC BY-SA 4.0", meta["notice"])
        self.assertIn("OBDb/obdb_sample", meta["notice"])


if __name__ == "__main__":
    unittest.main()
