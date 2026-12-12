"""Build every Rostov '41 scenario file from the source scenario database.

Source of truth:
  E:\\Project_SCS\\Rostov_41\\数据库\\剧本\\ROS_Scenarios.json
  E:\\Project_SCS\\Rostov_41\\图片素材\\map\\_数据库\\map_hexes.json (entry_letter anchors)

Outputs (data/works/rostov/):
  scenario_2_1.json .. scenario_2_4.json
  entry_areas.json            entry area A-H -> playable hex list
  work.json                   scenarios list rewritten
  data/catalog/works.json     menu mirror kept in sync

Rules encoded here, not in the engine:
  * 2.2 reuses 2.1's setup and reinforcements ("Use the Set Ups and
    Reinforcements in Scenario 2.1"), so it inherits them and only keeps the
    batches that can still arrive inside turns 1-4.
  * 2.3/2.4 use 2.1's victory conditions ("Same as Scenario 2.1").
  * 2.3 reuses 2.1's reinforcements for turns 7+; units already printed in the
    2.3 setup are dropped so no counter arrives twice.
  * The dead pile (hex null) stays in the setup; GameState counts it as an
    off-map loss for VP.
"""

from __future__ import annotations

import json
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = Path(r"E:\Project_SCS\Rostov_41")
DB = SRC / "数据库"
MAP_DB = SRC / "图片素材" / "map" / "_数据库"
OUT = ROOT / "data" / "works" / "rostov"

ROSTOV_HEXES = ["45.08", "45.09", "46.08", "46.09", "47.09"]

SIDE = {"german": "axis", "axis": "axis", "soviet": "soviet"}

NAME_ZH = {
    "2.1": "弗里茨在顿河",
    "2.2": "弗里茨在米乌斯河",
    "2.3": "弗里茨夺取罗斯托夫",
    "2.4": "苏军反击",
}

LEVEL_ZH = {
    "Soviet Decisive Victory": "苏军决定性胜利",
    "Soviet Major Victory": "苏军重大胜利",
    "Soviet Minor Victory": "苏军小胜",
    "Draw": "平局",
    "German Minor victory": "德军小胜",
    "German Major Victory": "德军重大胜利",
    "German Decisive victory": "德军决定性胜利",
}


def load_json(path: Path):
    with path.open(encoding="utf-8-sig") as f:
        return json.load(f)


def write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")


# ------------------------------------------------------------------ hex math
def cube(col: int, row: int) -> tuple[int, int]:
    # Same conversion as scripts/core/hexgrid.gd (flat-top odd-q, rows north).
    return col, -row - int(col / 2)


def hex_distance(a: str, b: str) -> int:
    ca, ra = (int(x) for x in a.split("."))
    cb, rb = (int(x) for x in b.split("."))
    aq, ar = cube(ca, ra)
    bq, br = cube(cb, rb)
    dq, dr = aq - bq, ar - br
    return int((abs(dq) + abs(dr) + abs(dq + dr)) / 2)


# ------------------------------------------------------------------ setup
def norm_setup(scen: dict, hexes: dict) -> tuple[list, list]:
    out = []
    missing_hex = []
    for side in ("axis", "soviet"):
        for entry in scen["setup"].get(side, []):
            hx = entry.get("hex") or ""
            if hx and hx not in hexes:
                missing_hex.append(hx)
            for u in entry["units"]:
                cid = u.get("counter_id")
                if not cid:
                    continue
                out.append(OrderedDict([
                    ("unitId", cid),
                    ("hex", hx),
                    ("side", side),
                    ("formation", entry.get("formation") or ""),
                    ("stepLoss", bool(u.get("step_loss"))),
                    ("dg", False),
                ]))
    return out, missing_hex


# ------------------------------------------------------------------ reinforcements
def norm_reinforcements(batches: list, first_turn: int, last_turn: int,
                        placed_ids: set, units: dict) -> tuple[list, list]:
    out = []
    missing = []
    for b in batches:
        turn = int(b.get("turn", 1))
        if turn < first_turn or turn > last_turn:
            continue
        side = SIDE.get(str(b.get("side", "")), str(b.get("side", "")))
        keep = []
        for u in b["units"]:
            cid = u.get("counter_id")
            if not cid:
                continue
            if cid in placed_ids:
                continue
            if cid not in units:
                missing.append(cid)
                continue
            keep.append(OrderedDict([("unitId", cid), ("stepLoss", bool(u.get("step_loss")))]))
        if not keep:
            continue
        out.append(OrderedDict([
            ("turn", turn),
            ("side", side),
            ("areas", list(b.get("entry_area") or [])),
            ("formation", b.get("formation") or ""),
            ("units", keep),
        ]))
    return out, missing


# ------------------------------------------------------------------ victory
def victory_21(v: dict) -> dict:
    locations = []
    entries = []
    for loc in v["locations"]:
        name = str(loc.get("name", ""))
        kind = str(loc.get("kind", "control"))
        if kind == "entry":
            entries.append(OrderedDict([
                ("name", "进入罗斯托夫"),
                ("hexes", ROSTOV_HEXES),
                ("vp", int(loc.get("vp", 0))),
                ("enterVp", int(loc.get("vp", 0))),
                ("entryOnly", True),
            ]))
            continue
        hx = loc.get("hexes") or (ROSTOV_HEXES if name == "Rostov" else [])
        locations.append(OrderedDict([
            ("name", name),
            ("hexes", list(hx)),
            ("vp", int(loc.get("vp", 0))),
            ("enterVp", int(loc.get("vp_if_occupied") or 0)),
        ]))
    locations.extend(entries)
    bands = []
    for level in v["levels"]:
        mx = level.get("max")
        bands.append(OrderedDict([
            ("max", 999 if mx is None else int(mx)),
            ("text", LEVEL_ZH.get(str(level.get("level", "")), str(level.get("level", "")))),
        ]))
    return OrderedDict([("locations", locations), ("thresholds", bands),
                        ("rulesText", list(v.get("rules_text") or []))])


def victory_22(v: dict) -> dict:
    locations = []
    entries = []
    for loc in v["locations"]:
        name = str(loc.get("name", ""))
        if str(loc.get("kind", "control")) == "entry":
            entries.append(OrderedDict([
                ("name", "进入罗斯托夫"),
                ("hexes", ROSTOV_HEXES),
                ("vp", int(loc.get("vp", 0))),
                ("enterVp", int(loc.get("vp", 0))),
                ("entryOnly", True),
            ]))
            continue
        locations.append(OrderedDict([
            ("name", name),
            ("hexes", list(loc.get("hexes") or [])),
            ("vp", int(loc.get("vp", 0))),
            ("enterVp", 0),
        ]))
    locations.extend(entries)
    th = v["thresholds"]
    bands = [
        OrderedDict([("max", int(th.get("soviet_max", 4))), ("text", "苏军胜利")]),
        OrderedDict([("max", 999), ("text", "德军胜利")]),
    ]
    return OrderedDict([("locations", locations), ("thresholds", bands),
                        ("rulesText", list(v.get("rules_text") or []))])


# ------------------------------------------------------------------ entry areas
def build_entry_areas(map_data: dict) -> dict:
    hexes = map_data["hexes"]
    anchors: dict[str, list[str]] = {}
    for key, h in hexes.items():
        letter = h.get("entry_letter")
        if letter:
            anchors.setdefault(str(letter), []).append(key)
    areas = OrderedDict()
    for letter in sorted(anchors):
        # 5.0：增援放进“指定入场区域内的六角格”。印图只在字母圆标所在格
        # 标一个字母，没有外扩邻域；同字母多枚圆标（F/G/H）才是同区多格。
        # 5.0c 的 10 格/5 格外溢只在入场格被封锁时才由内核处理，不能预先
        # 把邻域并进入场区，否则非入场格会开入场窗、并获得炮击/空袭豁免。
        pool = [k for k in anchors[letter] if hexes.get(k, {}).get("playable")]
        pool.sort(key=lambda k: (int(k.split(".")[0]), int(k.split(".")[1])))
        side = "axis" if letter in ("A", "B", "C") else "soviet"
        areas[letter] = OrderedDict([
            ("side", side),
            ("anchors", sorted(anchors[letter], key=lambda k: (int(k.split(".")[0]), int(k.split(".")[1])))),
            ("hexes", pool),
        ])
    return OrderedDict([
        ("schemaVersion", 1),
        ("note", "入场区按印刷字母锚点（map.json entry_letter，13 枚视觉读标）取格，"
                 "同一字母多锚点取并集，仅保留 playable 格。锚点即入场格，不再向外扩邻域；"
                 "5.0c 的封锁外溢由内核按 10 格/5 格判定。换图或发现锚点偏移时重跑 tools/build_scenarios.py。"),
        ("areas", areas),
    ])


# ------------------------------------------------------------------ main
def build_one(scen: dict, by_no: dict, units: dict, hexes: dict) -> dict:
    no = str(scen["no"])
    # 2.2 says "Use the Set Ups ... in Scenario 2.1" and ships an empty setup.
    has_setup = bool(scen["setup"].get("axis") or scen["setup"].get("soviet"))
    setup = scen if has_setup else by_no["2.1"]
    units_out, missing_hex = norm_setup(setup, hexes)
    placed = {u["unitId"] for u in units_out}

    first = int(scen.get("first_turn", 1))
    last = int(scen.get("last_turn", 14))
    reinf_src = scen["reinforcements"]
    if not reinf_src and str(scen.get("reinforcements_mode", "")).startswith("inherit:"):
        ref = str(scen["reinforcements_mode"]).split(":", 1)[1]
        reinf_src = by_no[ref]["reinforcements"]
    reinf_out, missing_units = norm_reinforcements(reinf_src, first, last, placed, units)

    vic = scen["victory"]
    if str(no) == "2.2":
        victory = victory_22(vic)
    else:
        if "ref" in vic:
            victory = victory_21(by_no[str(vic["ref"])]["victory"])
        else:
            victory = victory_21(vic)

    init_side = SIDE.get(str(scen["initiative"]["side"]), str(scen["initiative"]["side"]))
    air = int(scen["initiative"].get("air_strikes") or 0)
    other = "soviet" if init_side == "axis" else "axis"
    weather_raw = str(scen.get("weather") or "").lower()
    weather = "freeze" if "freeze" in weather_raw else "clear"

    out = OrderedDict([
        ("schemaVersion", 1),
        ("scenarioId", no),
        ("workId", "rostov-41"),
        ("name", str(scen["name"])),
        ("nameZh", NAME_ZH.get(no, "")),
        ("status", "trial"),
        ("seriesVersion", "1.8"),
        ("firstTurn", first),
        ("lastTurn", last),
        ("weather", weather),
        ("initiative", init_side),
        ("airStrikes", OrderedDict([(init_side, air), (other, 0)])),
        ("units", units_out),
        ("reinforcements", reinf_out),
        ("victory", victory),
    ])
    return out, missing_hex, missing_units


def main() -> None:
    map_data = load_json(OUT / "map.json")
    hexes = map_data["hexes"]
    units_doc = load_json(OUT / "units.json")
    units = {u["id"]: u for u in units_doc["units"]}
    scenarios = load_json(DB / "剧本" / "ROS_Scenarios.json")["scenarios"]
    by_no = {str(s["no"]): s for s in scenarios}

    write_json(OUT / "entry_areas.json", build_entry_areas(map_data))

    report = []
    menu = []
    for no in ["2.1", "2.2", "2.3", "2.4"]:
        built, missing_hex, missing_units = build_one(by_no[no], by_no, units, hexes)
        path = OUT / ("scenario_%s.json" % no.replace(".", "_"))
        write_json(path, built)
        axis = sum(1 for u in built["units"] if u["side"] == "axis")
        sov = sum(1 for u in built["units"] if u["side"] == "soviet")
        reinf = sum(len(b["units"]) for b in built["reinforcements"])
        report.append(
            "  %s %-24s T%d-%d %-6s init=%-6s air=%-2d units=%d (%d/%d) reinf=%d batches=%d"
            % (no, built["name"], built["firstTurn"], built["lastTurn"], built["weather"],
               built["initiative"], built["airStrikes"][built["initiative"]],
               len(built["units"]), axis, sov, reinf, len(built["reinforcements"])))
        if missing_hex:
            report.append("     WARN hex not in map: %s" % ", ".join(sorted(set(missing_hex))))
        if missing_units:
            report.append("     WARN counter not in units.json: %s" % ", ".join(sorted(set(missing_units))))
        menu.append(OrderedDict([
            ("id", no), ("name", built["name"]), ("nameZh", built["nameZh"]),
            ("turns", [built["firstTurn"], built["lastTurn"]]), ("status", "trial"),
        ]))

    work = load_json(OUT / "work.json")
    work["scenarios"] = ["2.1", "2.2", "2.3", "2.4"]
    work["dataVersion"] = "2026-12-05"
    write_json(OUT / "work.json", work)

    catalog_path = ROOT / "data" / "catalog" / "works.json"
    catalog = load_json(catalog_path)
    for w in catalog["works"]:
        if w["workId"] == "rostov-41":
            w["scenarios"] = menu
    write_json(catalog_path, catalog)

    areas = load_json(OUT / "entry_areas.json")["areas"]
    print("entry areas:")
    for letter, a in areas.items():
        print("  %s %-6s %2d hexes  %s" % (letter, a["side"], len(a["hexes"]), " ".join(a["hexes"])))
    print("scenarios:")
    print("\n".join(report))


if __name__ == "__main__":
    main()
