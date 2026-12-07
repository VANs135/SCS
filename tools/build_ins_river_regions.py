#!/usr/bin/env python3
"""Derive the Maas / Waal bank partition for It Never Snows.

The printed map does not store the two big rivers as hexside `river` features:
they are drawn as bands of water hexes, and `map.json` marks each band with
`sea_line` shorelines. So the partition is derived from those shorelines:

  1. a hex with >= 2 `sea_line` sides is water;
  2. flood fill the remaining hexes over hex adjacency -> the map falls into a
     handful of land regions, one per inter-river pocket;
  3. each region is wholly on one bank of each river, so a single cross-product
     test against the user-supplied river runs assigns the whole region.

River runs (hexes where each river crosses the edge of a map sheet):

  Maas  C.51.35 -> D.50.1
  Waal  A.12.35 -> B.39.0

`+x` in stitched-map coordinates is north (Entry Area A sits on the south edge
at the far -x side), so `cross < 0` means "north of that river".

Output: data/works/ins/river_regions.json (only the north bank of each river;
every other hex, water included, reads as the south bank).
"""

from __future__ import annotations

import json
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAP = ROOT / "data" / "works" / "ins" / "map.json"
OUT = ROOT / "data" / "works" / "ins" / "river_regions.json"

DIRS = ["N", "NE", "SE", "S", "SW", "NW"]

RIVER_RUNS = {
    "maas": ("C.51.35", "D.50.1"),
    "waal": ("A.12.35", "B.39.0"),
}


def shoreline_sides(hex_def: dict) -> int:
    sides = hex_def.get("hexsides") or {}
    return sum(1 for d in DIRS if "sea_line" in str(sides.get(d, "")))


def main() -> None:
    data = json.loads(MAP.read_text(encoding="utf-8"))
    hexes: dict = data["hexes"]

    water = {hx for hx, h in hexes.items() if shoreline_sides(h) >= 2}
    land = set(hexes) - water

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

    payload = {
        "schemaVersion": 1,
        "workId": "it-never-snows",
        "derived": "2026-12-07",
        "endpoints": {k: list(v) for k, v in RIVER_RUNS.items()},
        "method": ("map.json 中带 >=2 条 sea_line 边的格判为水面，其余按六向邻接分块得陆区；"
                   "以端点连线判每片陆区落在河的哪一侧，整区归属（无陆区横跨河道）。"),
        "note": ("北=拼接全图 +x 方向（Entry Area A 在南缘 = -x）。north_of_waal 为瓦尔河以北，"
                 "north_of_maas 为马斯河以北（INS-2.2 的『北岸全算界内』）。水面格两边都不属。"),
        "region_count": len(regions),
        "north_of_maas": north_maas,
        "north_of_waal": north_waal,
    }
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
    print("regions", len(regions), "water", len(water))
    print("north_of_maas", len(north_maas), "north_of_waal", len(north_waal))
    print("->", OUT)


if __name__ == "__main__":
    main()
