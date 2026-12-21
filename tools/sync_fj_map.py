"""Validate the FJ editor export and rebuild only the game's offline map files."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT.parent / "Fallschirmjäger/图片素材/map/_数据库/_terr"
GAME = ROOT / "data/works/fj"
INPUTS = ("map_hexes", "map_edges", "map_ferries", "map_panels", "map_facilities")
DIRECTIONS = ("N", "NE", "SE", "S", "SW", "NW")
WATER = {0: "", 1: "river", 2: "major_river", 3: "canal", 4: "river"}
ROAD = {0: "", 1: "road_highway", 2: "road"}
STUB_FIELDS = ("edge_key", "hex_a", "dir", "w", "rd", "rl", "br", "pb", "fw")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def coord(h):
    col, row = h.split(".")
    return int(col), int(row)


def key(col, row):
    return f"{col}.{row:02d}"


def normalized(h):
    return key(*coord(h))


def neighbors(c, r):
    upper = r + 1 - c % 2
    return [key(c, r + 1), key(c + 1, upper), key(c + 1, upper - 1),
            key(c, r - 1), key(c - 1, upper - 1), key(c - 1, upper)]


def game_data(name):
    return json.loads((GAME / f"{name}.json").read_bytes())


def read_source(folder):
    return {name: (folder / f"{name}.json").read_bytes() for name in INPUTS}


DRY_RED_EDGES = {
    # 2026-12-16 用户目检：这两条红边压在市区blocks/码头岸线上，实际没有河，
    # 所以不能给舰艇当航道（29.21、32.19 仍是干陆地格）。红边保留 prohibited，
    # 只摘掉水系标志。
    frozenset(("29.21", "30.20")),
    frozenset(("31.19", "32.19")),
}


def edge_tokens(e):
    require(e["br"] in (0, 1) and e["fy"] == 0 and
            all(e[k] in (0, 1) for k in ("pb", "rl", "fw")), e["edge_key"])
    # FJ-1.1b：红色格边之所以存在，是因为那一边有大江或海；§3.3a 只让舰艇进入整水
    # 或含 Sea / Major River 边的格，所以红边同时带 major_river 才算进水网。
    # 地面判定仍由 prohibited 优先（tables.edge_terrain 先判 prohibited），不受影响。
    water = WATER[e["w"]]
    if e["pb"] and not water and frozenset((e["hex_a"], e["hex_b"])) not in DRY_RED_EDGES:
        water = WATER[2]
    tokens = ["prohibited" if e["pb"] else "", "bridge" if e["br"] else "",
              "railroad" if e["rl"] else "", ROAD[e["rd"]],
              "field_works" if e["fw"] else "", water]
    return "+".join(filter(None, tokens))


def link_edges(hexes, edges):
    seen, coast, land, stubs = set(), set(), set(), []
    for e in edges:
        a, d = normalized(e["hex_a"]), e["d"] - 1
        require(0 <= d < 6 and e["dir"] == DIRECTIONS[d], e["edge_key"])
        b = hexes[a]["nb"][d]
        inside = b in hexes
        require(inside == e["in_map"] and inside != e["off_map_stub"], e["edge_key"])
        tokens = edge_tokens(e)
        if inside:
            require(b == normalized(e["hex_b"]), e["edge_key"])
            ends = [(a, d), (b, (d + 3) % 6)]
        else:
            require(not e["hex_b"], e["edge_key"])
            ends = [(a, d)]
            stubs.append({k: e[k] for k in STUB_FIELDS})
        for hx, side in ends:
            require((hx, side) not in seen, f"Duplicate side {hx} {side}")
            seen.add((hx, side))
            if inside and tokens:
                hexes[hx]["hexsides"][DIRECTIONS[side]] = tokens
            if e["w"] == 2:
                coast.add(hx)
            if e["rd"] or e["rl"] or e["br"]:
                land.add(hx)
    require(len(seen) == len(hexes) * 6, "Incomplete hexside coverage")
    return coast, land, stubs


def ferry_banks(hexes, ferries):
    routes, banks = set(), set()
    for f in ferries:
        pair = frozenset(normalized(f[k]) for k in ("hex_a", "hex_b"))
        require(len(pair) == 2 and pair <= hexes.keys() and pair not in routes, str(f))
        # River ferries cost the printed amount. The TEC fixes other ferries at +1.
        require(type(f["mp"]) is int and f["mp"] > 0 and
                (f["kind"] == "river" or (f["kind"] == "other" and f["mp"] == 1)), str(f))
        routes.add(pair)
        banks.update(pair)
    return banks


def apply_water(hx, cell, source, coast, land):
    # Explicit editor flags take precedence, including false/false for dry land.
    # Legacy exports use Open for both dry land and unclassified water.
    bridge = cell.get("full_hex_bridge", False)
    if "water" in source or "partial_water" in source:
        require(all(source.get(k, False) in (False, True) for k in ("water", "partial_water")),
                f"Invalid water flags at {hx}")
        whole = bool(source.get("water", False))
        partial = bool(source.get("partial_water", False))
        require(not (whole and partial), f"Conflicting water flags at {hx}")
    else:
        basis = source.get("terrain_basis") or ""
        water = basis.startswith("water_hex")
        measured = source.get("terrain_status") == "measured"
        bank = source["terrains_present"] != ["Open"] or cell["airfield"] or cell.get("fort")
        if measured and not bridge:
            bank = bank or hx in land
        whole = water and not bank
        partial = not whole and (hx in coast or water or bridge)
    if whole:
        cell["water"] = True
        if not bridge:
            cell["terrain"], cell["terrains"] = "Water", ["Water"]
    elif partial:
        cell["partial_water"] = True


def build(raw, current, entries):
    data = {name: json.loads(blob) for name, blob in raw.items()}
    for name in ("map_hexes", "map_edges", "map_ferries", "map_facilities"):
        require(data[name]["count"] == len(data[name]["items"]), f"Bad {name} count")
    meta = current["meta"].copy()
    for k in ("printedFerries", "printedFerrySource"):
        meta.pop(k, None)
    areas = entries["areas"]
    for area in areas.values():
        area["hexes"] = []
    hexes, source, supplies = {}, {}, []
    for row in data["map_hexes"]["items"]:
        if not row["on_map"]:
            continue
        c, r = row["col"], row["row"]
        h = key(c, r)
        require(h == normalized(row["hex_id"]) and h not in hexes, h)
        source[h] = row
        tags = list(row["terrains_present"])
        require(row["terrain"] in tags and set(tags) <=
                {"Open", "Orchard", "Woods", "Dunes", "City", "Village", "Marsh"}, h)
        x, y = row["center_px"]
        cell = {"col": c, "row": r, "cx": x, "cy": y, "terrain": row["terrain"],
                "terrains": tags, "on_map": True, "nb": neighbors(c, r), "hexsides": {},
                "city_level": row["city_level"], "village_no_woods": "Village" in tags and "Woods" not in tags,
                "airfield": bool(row["airfield"])}
        for field in ("city_name", "airfield_name"):
            value = row.get(field)
            if value is None:
                continue
            require(isinstance(value, str) and value != "" and value == value.strip(),
                    f"Invalid {field} at {h}")
            cell[field] = value
        if row["full_hex_bridge"]:
            cell["full_hex_bridge"] = True
            tags.append("Full-Hex Bridge")
        if "Fort" in row["printed_facility"]:
            cell["fort"] = True
        if row.get("supply_source"):
            require(row["supply_source"] == "Orange Supply", h)
            cell["supply_source"] = "allied"
            supplies.append(h)
        if row.get("entry_letter"):
            require(row["entry_letter"] in areas, f"Unknown entry area at {h}")
            areas[row["entry_letter"]]["hexes"].append(h)
        hexes[h] = cell
    fort_labels = {}
    for row in data["map_facilities"]["items"]:
        if row.get("feature") != "Fort":
            continue
        h = normalized(row["hex_id"])
        label = row.get("label")
        require(h not in fort_labels, f"Duplicate Fort facility at {h}")
        if label is not None:
            require(isinstance(label, str) and label != "" and label == label.strip(),
                    f"Invalid fort label at {h}")
        fort_labels[h] = label
    for h, label in fort_labels.items():
        require(h in hexes and hexes[h].get("fort"), f"Fort facility mismatch at {h}")
        if label is not None:
            hexes[h]["fort_name"] = label
    for area in areas.values():
        area["hexes"].sort(key=coord)
    coast, land, stubs = link_edges(hexes, data["map_edges"]["items"])
    banks = ferry_banks(hexes, data["map_ferries"]["items"])
    land.update(banks)
    for h, cell in hexes.items():
        apply_water(h, cell, source[h], coast, land)
    meta.update(source="FJ editor: map_hexes.json / map_edges.json / map_ferries.json",
                cols=max(x["col"] for x in hexes.values()), rows=max(x["row"] for x in hexes.values()),
                hex_count=len(hexes), entryAreas=areas, supplySources={"allied": sorted(supplies), "axis": []})
    return {"map": {"meta": meta, "hexes": hexes}, "entry_areas": entries,
            "map_edge_details": {"borderEdges": stubs},
            "map_ferries": data["map_ferries"], "map_panels": data["map_panels"]}


def verify(bundle, raw):
    hexes = bundle["map"]["hexes"]
    meta = bundle["map"]["meta"]
    require(meta["entryAreas"] == bundle["entry_areas"]["areas"], "Entry area mismatch")
    for row in json.loads(raw["map_hexes"])["items"]:
        if not row["on_map"]:
            continue
        h = normalized(row["hex_id"])
        for field in ("city_name", "airfield_name"):
            require(hexes[h].get(field) == row.get(field), f"{field} mismatch at {h}")
    fort_labels = {normalized(row["hex_id"]): row.get("label")
                   for row in json.loads(raw["map_facilities"])["items"]
                   if row.get("feature") == "Fort"}
    for h, cell in hexes.items():
        require(cell.get("fort_name") == fort_labels.get(h), f"fort_name mismatch at {h}")
    for e in json.loads(raw["map_edges"])["items"]:
        h, d = normalized(e["hex_a"]), e["d"] - 1
        other = hexes[h]["nb"][d]
        value = hexes[h]["hexsides"].get(e["dir"], "")
        if e["off_map_stub"]:
            require(not value and other not in hexes, e["edge_key"])
            continue
        back = (d + 3) % 6
        opposite = hexes[other]
        require(opposite["nb"][back] == h and
                opposite["hexsides"].get(DIRECTIONS[back], "") == value == edge_tokens(e), e["edge_key"])


def describe(bundle, current, raw, details):
    cells = bundle["map"]["hexes"]
    old = current["hexes"]
    edges = [e for e in json.loads(raw["map_edges"])["items"] if e["in_map"]]
    changed = sum(old.get(normalized(e["hex_a"]), {}).get("hexsides", {}).get(e["dir"], "")
                  != edge_tokens(e) for e in edges)
    print(f"{len(cells)} cells, {len(edges)} internal edges ({changed} changed), "
          f"{len(bundle['map_edge_details']['borderEdges'])} border edges, "
          f"{len(bundle['map_ferries']['items'])} ferries")
    print("Entry areas:", {a: len(v["hexes"]) for a, v in bundle["entry_areas"]["areas"].items()})
    print("Water:", sum(bool(v.get("water")) for v in cells.values()),
          "partial:", sum(bool(v.get("partial_water")) for v in cells.values()))
    print("Water status changes:", [h for h, v in cells.items()
          if old.get(h, {}).get("water") != v.get("water")])
    if not details:
        return
    for e in edges:
        hx = normalized(e["hex_a"])
        before = old.get(hx, {}).get("hexsides", {}).get(e["dir"], "")
        after = edge_tokens(e)
        if before != after:
            print("Edge", e["edge_key"], before or "-", "->", after or "-")
    for h in sorted(old.keys() | cells.keys(), key=coord):
        a, b = old.get(h, {}), cells.get(h, {})
        for field in sorted((a.keys() | b.keys()) - {"nb", "hexsides"}):
            if a.get(field) != b.get(field):
                print("Cell", h, field, a.get(field), "->", b.get(field))
    for letter, area in bundle["entry_areas"]["areas"].items():
        previous = current["meta"]["entryAreas"].get(letter, {}).get("hexes", [])
        if previous != area["hexes"]:
            print("Entry", letter, previous, "->", area["hexes"])

    def routes(data):
        return {(*sorted((normalized(f["hex_a"]), normalized(f["hex_b"])), key=coord),
                 f["kind"], f["mp"]) for f in data["items"]}
    before, after = routes(game_data("map_ferries")), routes(bundle["map_ferries"])
    for route in sorted(before ^ after):
        print("Ferry", "+" if route in after else "-", *route)


def run(mode, folder, details):
    raw = read_source(folder)
    current = game_data("map")
    bundle = build(raw, current, game_data("entry_areas"))
    verify(bundle, raw)
    describe(bundle, current, raw, details)
    changed = [name for name in bundle if not (GAME / f"{name}.json").exists()
               or game_data(name) != bundle[name]]
    print("Out of date:", ", ".join(changed) or "none")
    if mode == "sync" and changed:
        scratch = ROOT / "_工作文件"
        scratch.mkdir(exist_ok=True)
        with TemporaryDirectory(dir=scratch) as temp:
            stage = Path(temp)
            for name in changed:
                payload = raw[name] if name in raw else (
                    json.dumps(bundle[name], ensure_ascii=False, indent=2) + "\n").encode()
                (stage / f"{name}.json").write_bytes(payload)
            staged = {n: json.loads((stage / f"{n}.json").read_bytes())
                      if n in changed else game_data(n) for n in bundle}
            require(staged == bundle, "Staged files differ")
            verify(staged, raw)
            require(raw == read_source(folder), "Source changed during sync. Run again.")
            for name in changed:
                (stage / f"{name}.json").replace(GAME / f"{name}.json")
        require(all(game_data(n) == bundle[n] for n in bundle), "Sync verification failed")
        print("Synced and verified.")
    require(raw == read_source(folder), "Source changed during verification. Run again.")
    if mode == "verify":
        for name, blob in raw.items():
            print(name, sha256(blob).hexdigest())
        return int(bool(changed))
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("check", "sync", "verify"), nargs="?", default="check")
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--details", action="store_true", help="List cell, edge, entry and ferry differences")
    args = parser.parse_args()
    raise SystemExit(run(args.mode, args.source, args.details))
