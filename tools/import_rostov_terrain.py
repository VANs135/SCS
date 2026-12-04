#!/usr/bin/env python3
"""Import Rostov terrain DB v2 into the Godot work data.

Source of truth:
  E:/Project_SCS/Rostov_41/图片素材/map/_数据库/map_hexes.json
  E:/Project_SCS/Rostov_41/图片素材/map/_数据库/map_edges_v2.json

The source database uses unpadded row ids ("38.4") while the Godot map uses
zero-padded row ids ("38.04").  This script keeps the Godot format and copies
the terrain plus the authoritative edge traffic into data/works/rostov/map.json.

`river_class` is authoritative for major/minor classification.  The database's
edge_terrain field is synchronised to it first, so a major Don edge cannot be
read as a minor river by a downstream consumer.
"""
from __future__ import annotations

import argparse
import json
import shutil
from collections import Counter
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = Path(r"E:\Project_SCS\Rostov_41\图片素材\map\_数据库")
OUT = ROOT / "data" / "works" / "rostov"

DIR_BY_CODE = {
    1: "N",
    2: "NE",
    3: "SE",
    4: "S",
    5: "SW",
    6: "NW",
}


def load_json(path: Path) -> dict:
    with path.open(encoding="utf-8-sig") as fh:
        return json.load(fh)


def write_json(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(value, ensure_ascii=False, indent=1) + "\n",
        encoding="utf-8",
    )


def godot_key(hex_id: str) -> str:
    col, row = hex_id.split(".")
    return f"{int(col)}.{int(row):02d}"


def edge_is_sea(rec: dict) -> bool:
    return "sea" in str(rec.get("edge_terrain", "")).lower()


def edge_tags(rec: dict) -> list[str]:
    tags: list[str] = []
    river = str(rec.get("river_class", "")).lower()
    if river == "major":
        tags.append("major_river")
    elif river == "minor":
        tags.append("minor_river")
    if edge_is_sea(rec):
        tags.append("sea_hexside")
    road = str(rec.get("road_class", "")).lower()
    if road in ("road", "track"):
        tags.append(road)
    if bool(rec.get("rail_present", False)):
        tags.append("railroad")
    if bool(rec.get("bridge", False)):
        tags.append("bridge")
    return tags


def edge_code(rec: dict) -> str:
    code: list[str] = []
    river = str(rec.get("river_class", "")).lower()
    if river == "major":
        code.append("M")
    elif river == "minor":
        code.append("m")
    if edge_is_sea(rec):
        code.append("S")
    road = str(rec.get("road_class", "")).lower()
    if road == "road":
        code.append("R")
    elif road == "track":
        code.append("T")
    if bool(rec.get("rail_present", False)):
        code.append("L")
    if bool(rec.get("bridge", False)):
        code.append("B")
    return "".join(code) or "."


def traffic_record(rec: dict) -> dict:
    return {
        "code": edge_code(rec),
        "river": rec.get("river_class"),
        "sea_hexside": edge_is_sea(rec),
        "road": bool(rec.get("road_class")),
        "road_class": rec.get("road_class"),
        "rail": bool(rec.get("rail_present", False)),
        "bridge": bool(rec.get("bridge", False)),
        "width_px": rec.get("river_w"),
        "coverage": rec.get("water_cov"),
        "edge_terrain": rec.get("edge_terrain"),
    }


def normalize_edges(hex_doc: dict, edge_doc: dict) -> tuple[int, int]:
    """Make edge_terrain agree with river_class and rebuild edge_traffic.

    The 13 Don crossings were hand-classified as major, but the old
    edge_terrain still said minor.  The user's rule is simple: if river_class
    says major, it is major.  Keep that rule explicit and repeatable.
    """
    edges = edge_doc["items"]
    edge_by = {(r["hex_id"], int(r["edge"])): r for r in edges}

    class_fixes = 0
    for rec in edges:
        river = str(rec.get("river_class", "")).lower()
        terrain = str(rec.get("edge_terrain", ""))
        if river == "major" and terrain == "minor_river":
            rec["edge_terrain"] = "major_river"
            class_fixes += 1
        elif river == "minor" and terrain == "major_river":
            rec["edge_terrain"] = "minor_river"
            class_fixes += 1

    traffic_fixes = 0
    for h in hex_doc["items"]:
        rebuilt = {}
        for code in range(1, 7):
            rec = edge_by.get((h["hex_id"], code))
            rebuilt[str(code)] = traffic_record(rec) if rec else {"code": "."}
        if h.get("edge_traffic") != rebuilt:
            traffic_fixes += 1
        h["edge_traffic"] = rebuilt
    return class_fixes, traffic_fixes


def counts_for(items: list[dict]) -> tuple[dict, dict, dict]:
    playable = [h for h in items if h.get("playable")]
    primary = Counter(str(h.get("terrain", "Open")) for h in playable)
    settlements = Counter(str(h.get("city_level")) for h in playable if h.get("city_level"))
    all_primary = Counter(str(h.get("terrain", "Open")) for h in items)
    return dict(primary), dict(settlements), dict(all_primary)


def build_map_data(hex_doc: dict, edge_doc: dict, existing: dict | None = None) -> dict:
    edge_by = {(r["hex_id"], int(r["edge"])): r for r in edge_doc["items"]}
    existing = existing or {}
    meta = dict(existing.get("meta", {}))
    primary, settlements, all_primary = counts_for(hex_doc["items"])

    hexes: dict[str, dict] = {}
    for h in hex_doc["items"]:
        hid = h["hex_id"]
        out = {
            "col": int(h["col"]),
            "row": int(h["row"]),
            "cx": round(float(h["center_px"][0]), 2),
            "cy": round(float(h["center_px"][1]), 2),
            "on_map": bool(h.get("on_map", True)),
            "status": "play" if bool(h.get("playable")) else "deco",
            "playable": bool(h.get("playable")),
            "state": h.get("state"),
            "terrain": h.get("terrain", "Open"),
            "terrains": list(h.get("terrains_present") or [h.get("terrain", "Open")]),
            "movement_terrain": h.get("movement_terrain", h.get("terrain", "Open")),
            "terrain_source": "terrain_db_v2",
            "terrain_status": h.get("terrain_status"),
            "terrain_confidence": 1.0,
            "terrain_confidence_label": h.get("confidence"),
            "terrain_basis": h.get("terrain_basis"),
            "hexsides": {},
            "edge_traffic": {},
            "features": [],
        }
        for field in (
            "city_hex",
            "city_level",
            "city_name",
            "city_role",
            "city_vp",
            "city_level_status",
            "city_confidence",
            "supply_source",
            "entry_letter",
            "printed_facility",
            "deco_box",
        ):
            if field in h:
                out[field] = h[field]

        for code in range(1, 7):
            direction = DIR_BY_CODE[code]
            rec = edge_by.get((hid, code))
            if rec is None:
                out["edge_traffic"][direction] = {"code": "."}
                continue
            out["edge_traffic"][direction] = traffic_record(rec)
            tags = edge_tags(rec)
            if tags:
                out["hexsides"][direction] = "+".join(tags)

        hexes[godot_key(hid)] = out

    edge_items = edge_doc["items"]
    meta.update(
        {
            "terrain_source": "terrain_db_v2",
            "terrain_status": hex_doc.get("meta", {}).get("status", ""),
            "hex_count": len(hex_doc["items"]),
            "playable_count": sum(1 for h in hex_doc["items"] if h.get("playable")),
            "deco_count": sum(1 for h in hex_doc["items"] if not h.get("playable")),
            "terrain_counts": primary,
            "terrain_counts_all": all_primary,
            "terrain_settlements": settlements,
            "terrain_db": {
                "source": "Rostov_41/图片素材/map/_数据库/map_hexes.json",
                "edges": "Rostov_41/图片素材/map/_数据库/map_edges_v2.json",
                "source_status": hex_doc.get("meta", {}).get("status", ""),
                "edge_count": len(edge_items),
                "river_count": sum(1 for r in edge_items if r.get("river_class")),
                "major_river_count": sum(1 for r in edge_items if r.get("river_class") == "major"),
                "minor_river_count": sum(1 for r in edge_items if r.get("river_class") == "minor"),
                "sea_hexside_count": sum(1 for r in edge_items if edge_is_sea(r)),
                "road_count": sum(1 for r in edge_items if r.get("road_class")),
                "rail_count": sum(1 for r in edge_items if r.get("rail_present")),
                "bridge_count": sum(1 for r in edge_items if r.get("bridge")),
            },
        }
    )
    return {"meta": meta, "hexes": hexes}


def ensure_sea_terrain() -> bool:
    """Sea is an engine marker, not a printed TEC row."""
    path = OUT / "tec.json"
    tec = load_json(path)
    terrains = tec.setdefault("terrains", {})
    if "Sea" in terrains:
        return False
    terrains["Sea"] = {
        "terrain": "Sea",
        "mp": {"raw": "P", "kind": "prohibited", "value": 0},
        "mp_mud": {"raw": "P", "kind": "prohibited", "value": 0},
        "combat": "-",
        "barrage": "-",
        "overrun": False,
        "notes": ["engine marker for whole-hex Sea; no printed TEC row"],
    }
    write_json(path, tec)
    return True


def update_work(hex_doc: dict) -> None:
    path = OUT / "work.json"
    work = load_json(path)
    work["terrainSource"] = "terrain_db_v2"
    work["terrainDBStatus"] = hex_doc.get("meta", {}).get("status", "")
    work["mapHexCount"] = len(hex_doc["items"])
    work["mapPlayableCount"] = sum(1 for h in hex_doc["items"] if h.get("playable"))
    work["mapDecoCount"] = sum(1 for h in hex_doc["items"] if not h.get("playable"))
    write_json(path, work)


def load_source_docs(source_dir: Path) -> tuple[dict, dict]:
    return (
        load_json(source_dir / "map_hexes.json"),
        load_json(source_dir / "map_edges_v2.json"),
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--no-source-write", action="store_true")
    args = parser.parse_args()

    hex_doc, edge_doc = load_source_docs(args.source)
    class_fixes, traffic_fixes = normalize_edges(hex_doc, edge_doc)
    print(f"source edge class fixes: {class_fixes}, edge_traffic rebuilds: {traffic_fixes}")

    if not args.no_source_write and (class_fixes or traffic_fixes):
        stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        backup = args.source / f"_backup_{stamp}"
        backup.mkdir(parents=True, exist_ok=True)
        for name in ("map_hexes.json", "map_edges_v2.json"):
            shutil.copy2(args.source / name, backup / name)
        write_json(args.source / "map_edges_v2.json", edge_doc)
        write_json(args.source / "map_hexes.json", hex_doc)
        print(f"source updated; backup: {backup}")

    existing_path = OUT / "map.json"
    existing = load_json(existing_path) if existing_path.exists() else {}
    map_doc = build_map_data(hex_doc, edge_doc, existing)
    write_json(existing_path, map_doc)

    sea_added = ensure_sea_terrain()
    update_work(hex_doc)

    print(f"map hexes: {len(map_doc['hexes'])}")
    print(f"playable: {map_doc['meta']['playable_count']}")
    print(f"deco: {map_doc['meta']['deco_count']}")
    print(f"terrain: {map_doc['meta']['terrain_counts']}")
    print(f"settlements: {map_doc['meta']['terrain_settlements']}")
    print(f"edges: {map_doc['meta']['terrain_db']['edge_count']}")
    print(f"Sea TEC row added: {sea_added}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
