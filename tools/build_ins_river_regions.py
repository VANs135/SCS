#!/usr/bin/env python3
"""Derive the Maas / Waal bank partition for It Never Snows.

The printed map does not store the two big rivers as hexside `river` features:
they are drawn as bands of water hexes, and `map.json` marks each band with
`sea_line` shorelines. So the partition is derived from those shorelines:

  1. a hex with >= 2 `sea_line` sides is water;
  2. flood fill the remaining hexes over hex adjacency -> the map falls into a
     handful of land regions, one per inter-river pocket;
  3. non-full-water hexes that the >=2 heuristic swallowed but which still carry
     land are recovered as land pockets and get their own bank from the chord.
     The two printed river-mouth hexes that read as open water (A.13.35, D.50.1)
     stay water and belong to neither bank;
  4. each region is wholly on one bank of each river, so a single cross-product
     test against the user-supplied river runs assigns the whole region.

River runs (hexes where each river crosses the edge of a map sheet):

  Maas  C.51.35 -> D.50.1
  Waal  A.12.35 -> B.39.0

`+x` in stitched-map coordinates is north (Entry Area A sits on the south edge
at the far -x side), so `cross < 0` means "north of that river".

Output: data/works/ins/river_regions.json (only the north bank of each river;
every other hex, water included, reads as the south bank). Printed full-hex
bridges are north of the river they span; for the other rivers they follow
their own position against that river's course line.

The Lower Rhine (Nederrijn) cuts across a single land region, so its chord
cannot split banks. Its `north_of_rhine` set is flooded from a north-bank
anchor (`A.45.14`, Oosterbeek) across hex adjacency without crossing any
`river_nb` shoreline link; full-water hexes are enclosed by those links and
stay out. Printed full-hex Rhine bridges follow the bridge ruling above.
"""

from __future__ import annotations

import json
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAP = ROOT / "data" / "works" / "ins" / "map.json"
OUT = ROOT / "data" / "works" / "ins" / "river_regions.json"

DIRS = ["N", "NE", "SE", "S", "SW", "NW"]

# Printed river-mouth hexes: the map draws open water here, so they are not a
# bank even though they have fewer than six sea_line sides.
WATER_MOUTHS = {"A.13.35", "D.50.1"}

RIVER_RUNS = {
    "maas": ("C.51.35", "D.50.1"),
    "waal": ("A.12.35", "B.39.0"),
    # Nederrijn / Lower Rhine: runs A.24.35 -> B.38.18, where it joins the Waal.
    "rhine": ("A.24.35", "B.38.18"),
}

# Oosterbeek, known to sit on the north bank of the Lower Rhine.
RHINE_NORTH_ANCHOR = "A.45.14"


def shoreline_sides(hex_def: dict) -> int:
    sides = hex_def.get("hexsides") or {}
    return sum(1 for d in DIRS if "sea_line" in str(sides.get(d, "")))


def is_full_water_hex(hex_def: dict) -> bool:
    """Same full-water predicate as `InsProfile.is_full_hex_water_hex`."""
    sides = hex_def.get("hexsides") or {}
    if len(sides) < 5:
        return False
    neighbours = hex_def.get("nb") or []
    for i, d in enumerate(DIRS):
        if d in sides:
            continue
        if i < len(neighbours) and str(neighbours[i]) != "":
            return False
    return all("sea_line" in str(v).lower() for v in sides.values())


def main() -> None:
    data = json.loads(MAP.read_text(encoding="utf-8"))
    hexes: dict = data["hexes"]

    # The river bands are drawn as open water hexes with several sea_line sides.
    # `>=2` is the band heuristic; it also swallows land pockets such as A.20.3,
    # A.22.1 and A.49.6, which have 2–5 sea sides but still carry land (roads,
    # city, or emplaced units). Recover those pockets; only the two printed
    # river mouths stay water. Each pocket then takes its bank from the chord.
    water = {hx for hx, h in hexes.items() if shoreline_sides(h) >= 2}
    land = set(hexes) - water
    land_pockets = {
        hx for hx in water
        if hx not in WATER_MOUTHS
        and not is_full_water_hex(hexes[hx])
        and "full hex bridge" not in " ".join(hexes[hx].get("terrains") or []).lower()
    }

    adj: dict = defaultdict(list)
    for hx in land:
        neighbours = hexes[hx].get("nb") or []
        for i in range(len(DIRS)):
            if i < len(neighbours) and neighbours[i] in land:
                adj[hx].append(neighbours[i])

    seen: set = set()
    regions: list = []
    for hx in hexes:
        if hx in seen or hx in water:
            continue
        seen.add(hx)
        stack = [hx]
        region = []
        while stack:
            cur = stack.pop()
            region.append(cur)
            for nxt in adj[cur]:
                if nxt not in seen:
                    seen.add(nxt)
                    stack.append(nxt)
        regions.append(region)
    regions.sort(key=len, reverse=True)

    bank: dict = {}
    for name, (start, end) in RIVER_RUNS.items():
        origin = hexes[start]
        dx = hexes[end]["cx"] - origin["cx"]
        dy = hexes[end]["cy"] - origin["cy"]
        bank[name] = {}
        for i, region in enumerate(regions):
            north = south = 0
            for hx in region:
                h = hexes[hx]
                cross = dx * (h["cy"] - origin["cy"]) - dy * (h["cx"] - origin["cx"])
                if cross < 0:
                    north += 1
                else:
                    south += 1
            bank[name][i] = "north" if north > south else "south"

    north_maas = sorted(hx for i, r in enumerate(regions)
                        if bank["maas"][i] == "north" for hx in r)
    north_waal = sorted(hx for i, r in enumerate(regions)
                        if bank["waal"][i] == "north" for hx in r)

    # Recover the land pockets omitted by the band heuristic. Their size is far
    # below a river band, so the river chord gives an unambiguous bank.
    for hx in land_pockets:
        h = hexes[hx]
        for name, (start, end) in RIVER_RUNS.items():
            if name not in ("maas", "waal"):
                continue
            a, b = hexes[start], hexes[end]
            cross = (b["cx"] - a["cx"]) * (h["cy"] - a["cy"]) \
                - (b["cy"] - a["cy"]) * (h["cx"] - a["cx"])
            if cross < 0:
                (north_maas if name == "maas" else north_waal).append(hx)

    # Printed full-hex bridges sit inside the water band, so the water filter drops
    # them from every bank set. Owner ruling (2026-12-08): a bridge hex counts as
    # the NORTH bank of the river it actually spans, and for the other rivers it
    # follows its own position relative to their course lines. So a Maas bridge is
    # north of the Maas but stays south of the Waal, and Arnhem's Rhine bridges
    # stay north of both (they are north of the Waal by position, not by span).
    bridge_hexes = [hx for hx, h in hexes.items()
                    if hx in water and "full hex bridge" in " ".join(h.get("terrains") or []).lower()]
    bridge_river: dict = {}
    for hx in bridge_hexes:
        h = hexes[hx]
        dists = {}
        for name, (start, end) in RIVER_RUNS.items():
            a, b = hexes[start], hexes[end]
            dx, dy = b["cx"] - a["cx"], b["cy"] - a["cy"]
            span = dx * dx + dy * dy
            t = ((h["cx"] - a["cx"]) * dx + (h["cy"] - a["cy"]) * dy) / span if span else 0.0
            t = max(0.0, min(1.0, t))
            qx, qy = a["cx"] + t * dx, a["cy"] + t * dy
            dists[name] = ((h["cx"] - qx) ** 2 + (h["cy"] - qy) ** 2) ** 0.5
        near = min(dists, key=dists.get)
        second = sorted(dists.values())[1]
        # A bridge five hexes away from any run means the runs no longer describe
        # this stretch of map; fail loudly instead of guessing a bank.
        if near != 0.0 and dists[near] > 0.8 * second:
            raise SystemExit("bridge %s too far from a unique river: %s" % (hx, dists))
        bridge_river[hx] = near

    banks = {"maas": north_maas, "waal": north_waal}
    for hx in bridge_hexes:
        h = hexes[hx]
        crossed = bridge_river[hx]
        for name, (start, end) in RIVER_RUNS.items():
            if name not in banks:
                continue
            if name == crossed:
                north = True
            else:
                a, b = hexes[start], hexes[end]
                cross = (b["cx"] - a["cx"]) * (h["cy"] - a["cy"]) - (b["cy"] - a["cy"]) * (h["cx"] - a["cx"])
                north = cross < 0
            if north and hx not in banks[name]:
                banks[name].append(hx)
    for lst in banks.values():
        lst.sort()

    # Lower Rhine (Nederrijn) crosses one land region, so take its north bank
    # from the actual shoreline edges instead of the chord. `river_nb` lists
    # neighbours across sea_line / river links; do not step across one.
    rhine_north = {RHINE_NORTH_ANCHOR}
    stack = [RHINE_NORTH_ANCHOR]
    while stack:
        cur = stack.pop()
        cur_blocked = set(hexes[cur].get("river_nb") or [])
        for nxt in hexes[cur].get("nb") or []:
            if nxt in rhine_north or nxt not in hexes:
                continue
            if nxt in cur_blocked or cur in (hexes[nxt].get("river_nb") or []):
                continue
            rhine_north.add(nxt)
            stack.append(nxt)
    for hx, crossed in bridge_river.items():
        if crossed == "rhine":
            rhine_north.add(hx)
    north_rhine = sorted(rhine_north)

    payload = {
        "schemaVersion": 1,
        "workId": "it-never-snows",
        "derived": "2026-12-08",
        "endpoints": {k: list(v) for k, v in RIVER_RUNS.items()},
        "method": ("map.json 中带 >=2 条 sea_line 边的格先判为河面，其余按六向邻接分块得陆区；"
                   "以端点连线判每片陆区落在河的哪一侧，整区归属。"
                   "被河面判据误吞、但并非全水格的陆地块，再按自身格心对河线的位置补归北岸；"
                   "全水格默认两边都不属；印制的全格桥格按『它实际所跨那条河的北岸』归岸，"
                   "对其余河仍按格心相对河线的位置判。"
                   "下莱茵河横穿单一陆区，改用格边河岸线精确划分：从已知北岸 A.45.14 出发，"
                   "不跨越 river_nb（sea_line/river 格边）泛洪，全水格被河岸线封闭自然排除，"
                   "全格莱茵河桥格按桥格裁决补入北岸。"),
        "note": ("北=拼接全图 +x 方向（Entry Area A 在南缘 = -x）。north_of_waal 为瓦尔河以北，"
                 "north_of_maas 为马斯河以北（INS-2.2 的『北岸全算界内』）。"
                 "north_of_rhine 为下莱茵河以北（INS-5.5 判胜、INS-5.9 次要胜利用）。"
                 "全水格两边都不属，全格桥格只算它所跨那条河的北岸（马斯河桥 "
                 "C.60.5/C.61.17、瓦尔河桥 B.22.34/B.23.33、莱茵河桥 A.44.11/A.48.5/A.49.7）。"
                 "下莱茵河走向（A.24.35→B.38.18 与瓦尔河汇合）仍记录在 "
                 "`rhine_course`；APP9(c) 判岸按格边（river/sea_line/bridge）逐对判，已精确。"),
        "bridge_rivers": bridge_river,
        "rhine_course": list(RIVER_RUNS["rhine"]),
        "region_count": len(regions),
        "land_pockets": len(land_pockets),
        "north_of_maas": north_maas,
        "north_of_waal": north_waal,
        "north_of_rhine": north_rhine,
    }
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
    print("regions", len(regions), "water", len(water), "land_pockets", len(land_pockets))
    print("north_of_maas", len(north_maas), "north_of_waal", len(north_waal),
          "north_of_rhine", len(north_rhine))
    print("->", OUT)


if __name__ == "__main__":
    main()
