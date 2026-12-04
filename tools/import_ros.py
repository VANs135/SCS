"""Import Rostov '41 data from the source database into the Godot project.

Source of truth:
  E:\\Project_SCS\\Rostov_41\\数据库
  E:\\Project_SCS\\Rostov_41\\图片素材

Outputs:
  data/works/rostov/{tec,crt,units,map,work}.json
  data/works/rostov/scenario_2_4.json
  data/catalog/works.json
  data/series/scs-1.8.json
  assets/map/rostov.png
  assets/counters/*.png

The terrain pass is deliberately labelled `auto-v0`: base terrain is
classified from the map palette and urban pixel density, while hexside
rivers are a first-pass blue-line detector. Every hex carries
`terrain_source` so a later manual review can replace it.
"""

from __future__ import annotations

import csv
import json
import math
import shutil
from collections import Counter
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SRC = Path(r"E:\Project_SCS\Rostov_41")
DB = SRC / "数据库"
MAP_DIR = SRC / "图片素材" / "map"
CAL = MAP_DIR / "_标定"
IMG_DIR = SRC / "图片素材" / "images" / "单位"

OUT = ROOT / "data" / "works" / "rostov"
ASSETS_MAP = ROOT / "assets" / "map"
ASSETS_CT = ROOT / "assets" / "counters"


def load_json(path: Path):
    with path.open(encoding="utf-8-sig") as f:
        return json.load(f)


def write_json(path: Path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)


# ---------------------------------------------------------------- charts
def normalize_number(text: str):
    """Return a small structured cost from a TEC cell.

    Keeps the printed text; the engine reads `kind`/`value`.
    """
    raw = str(text).strip()
    if raw in ("-", ""):
        return {"raw": raw, "kind": "none", "value": 0}
    if raw.upper() == "P":
        return {"raw": raw, "kind": "prohibited", "value": 0}
    if raw in ("ot",):
        return {"raw": raw, "kind": "other_terrain", "value": 0}
    if raw.startswith("+"):
        try:
            return {"raw": raw, "kind": "add", "value": int(raw[1:].split()[0])}
        except ValueError:
            return {"raw": raw, "kind": "add", "value": 0}
    if "/" in raw:
        try:
            a, b = raw.split("/", 1)
            return {"raw": raw, "kind": "fraction", "value": float(a) / float(b)}
        except (ValueError, ZeroDivisionError):
            return {"raw": raw, "kind": "raw", "value": 0}
    try:
        return {"raw": raw, "kind": "flat", "value": float(raw.split()[0])}
    except ValueError:
        return {"raw": raw, "kind": "raw", "value": 0}


def build_tec():
    src = load_json(DB / "图表" / "ROS_TEC.json")
    rows = {}
    for row in src["rows"]:
        overrun = str(row["overrun"]).strip().lower()
        rows[row["terrain"]] = {
            "terrain": row["terrain"],
            "mp": normalize_number(row["mp_cost"]),
            "mp_mud": normalize_number(row["mp_cost_mud"]),
            "combat": row["combat"],
            "barrage": row["barrage"],
            # Preserve the printed "ot" (use the other terrain) instead of
            # collapsing it to false.
            "overrun": True if overrun == "yes" else ("ot" if overrun == "ot" else False),
            "notes": row.get("notes", []),
        }
    return {
        "meta": src["meta"],
        "terrains": rows,
    }


def build_crt():
    src = load_json(DB / "图表" / "ROS_CombatTable.json")
    return {
        "meta": src["meta"],
        "columns": src["columns"],
        "rows": src["rows"],
        "resultGrammar": "A#/D#/r#/d#",
    }


# ---------------------------------------------------------------- units
def parse_stats(stats: str):
    if not stats:
        return None
    parts = [p.strip() for p in str(stats).replace("–", "-").split("-")]
    if len(parts) != 3:
        return None
    try:
        return [int(p) for p in parts]
    except ValueError:
        return None


def infer_class(name: str, typ: str):
    s = f"{name} {typ}".lower()
    if "rocket" in s or "arty" in s or "artillery" in s:
        return "artillery"
    if "arm cav" in s or "armor" in s or "pz bn" in s or "arm bde" in s or "arm bn" in s:
        return "armor"
    if "recon" in s or "motorcycle" in s or "arm cav" in s:
        return "recon"
    if "cav" in s:
        return "cavalry"
    if "at bn" in s or "anti-tank" in s or "at rgt" in s:
        return "anti_tank"
    if "mg " in s:
        return "machine_gun"
    if "pio" in s:
        return "engineer"
    if "mtn" in s:
        return "mountain"
    if "inf" in s or "rifle" in s:
        return "infantry"
    return "infantry"


def build_units(scenario):
    counters = load_json(DB / "_工作文件" / "counters_final.json")
    units = {}
    for c in counters:
        cid = f"C{c['src_index']:03d}"
        stats = parse_stats(c.get("stats"))
        name = c.get("name_raw") or c.get("desig") or cid
        typ = c.get("type") or ""
        cls = infer_class(name, typ)
        is_art = cls == "artillery"
        attack = 0 if is_art else (stats[0] if stats else 0)
        defense = stats[1] if stats else 0
        movement = stats[2] if stats else 0
        barrage = stats[0] if (is_art and stats) else None
        units[cid] = {
            "id": cid,
            "name": name,
            "entry": name,
            "side": "axis" if c.get("side") == "axis" else "soviet",
            "formation": c.get("formation") or "",
            "type": typ or cls,
            "class": cls,
            "attack": attack,
            "defense": defense,
            "movement": movement,
            "barrage": barrage,
            "range": c.get("range"),
            "steps": 2 if c.get("back") else 1,
            "step_stats": c.get("back"),
            "exploit": cls in ("armor", "recon", "cavalry"),
            "motorized": cls in ("armor", "recon", "cavalry") or (movement >= 8 and not is_art),
            "recon": cls == "recon",
            "artillery": is_art,
            "image": c.get("front_img"),
            "back_image": c.get("back_img"),
            "source": "counter",
        }

    # Scenario units carry richer, rule-checked metadata. Override.
    for side in ("axis", "soviet"):
        for entry in scenario["setup"].get(side, []):
            for u in entry["units"]:
                cid = u.get("counter_id")
                if not cid or cid not in units:
                    continue
                stats = parse_stats(u.get("stats"))
                first = u.get("first_value_meaning", "attack")
                is_art = first == "barrage"
                rec = units[cid]
                rec.update({
                    "name": u.get("full") or rec["name"],
                    "entry": u.get("full") or rec["entry"],
                    "formation": entry.get("formation") or rec["formation"],
                    "class": "artillery" if is_art else (u.get("branch_inferred") or rec["class"]),
                    "attack": 0 if is_art else (stats[0] if stats else rec["attack"]),
                    "defense": stats[1] if stats else rec["defense"],
                    "movement": stats[2] if stats else rec["movement"],
                    "barrage": stats[0] if (is_art and stats) else None,
                    "range": u.get("range"),
                    "steps": u.get("step") or rec["steps"],
                    "step_stats": u.get("stats_back"),
                    "exploit": not is_art and (u.get("branch_inferred") in ("armor", "recon", "cavalry")
                                                or rec["exploit"]),
                    "motorized": bool(u.get("motorized", rec["motorized"])),
                    "recon": bool(u.get("recon_inferred", rec["recon"])),
                    "artillery": is_art,
                    "source": "scenario",
                })
    return {"units": list(units.values())}


# ---------------------------------------------------------------- scenario
VICTORY = {
    "locations": [
        {"name": "Rostov", "hexes": ["45.08", "45.09", "46.08", "46.09", "47.09"], "vp": 15, "enterVp": 5, "enterOnlyVp": 3},
        {"name": "Bataysk", "hexes": ["46.06", "47.07"], "vp": 5, "enterVp": 2},
        {"name": "Novocherkassk", "hexes": ["54.13"], "vp": 5, "enterVp": 2},
        {"name": "Taganrog", "hexes": ["29.08", "29.09", "30.08"], "vp": 3, "enterVp": 0},
        {"name": "Stalino", "hexes": ["7.29", "7.30"], "vp": 3, "enterVp": 0},
        {"name": "Malochistyakovo", "hexes": ["24.29"], "vp": 2, "enterVp": 0},
        {"name": "Kuybyschevo", "hexes": ["29.24"], "vp": 2, "enterVp": 0},
        {"name": "Uspenskaya", "hexes": ["25.22"], "vp": 2, "enterVp": 0},
        {"name": "Bolshekrepinskaya", "hexes": ["39.18"], "vp": 2, "enterVp": 0},
        {"name": "Krasny Luch", "hexes": ["30.32"], "vp": 2, "enterVp": 0},
        {"name": "Shakhty", "hexes": ["56.21", "57.21"], "vp": 5, "enterVp": 2},
        {"name": "Novoshakhtinsk", "hexes": ["51.22"], "vp": 2, "enterVp": 0},
        {"name": "Sverdlovsk", "hexes": ["44.31"], "vp": 2, "enterVp": 0},
    ],
    "thresholds": [
        {"max": 2, "text": "苏军决定性胜利"},
        {"max": 6, "text": "苏军重大胜利"},
        {"max": 10, "text": "苏军小胜"},
        {"max": 13, "text": "平局"},
        {"max": 17, "text": "德军小胜"},
        {"max": 21, "text": "德军重大胜利"},
        {"max": 999, "text": "德军决定性胜利"},
    ],
}


def build_scenario(scenarios):
    s = next(x for x in scenarios if x["id"] == "ROS-SC-2.4")
    placed = []
    for side in ("axis", "soviet"):
        for entry in s["setup"].get(side, []):
            for u in entry["units"]:
                placed.append({
                    "unitId": u.get("counter_id"),
                    "hex": entry["hex"],
                    "side": side,
                    "formation": entry.get("formation") or "",
                    "stepLoss": bool(u.get("step_loss")),
                    "dg": False,
                })
    return {
        "schemaVersion": 1,
        "scenarioId": "2.4",
        "workId": "rostov-41",
        "name": "Soviet Counterpunch",
        "nameZh": "苏军反击",
        "status": "trial",
        "seriesVersion": "1.8",
        "firstTurn": 11,
        "lastTurn": 14,
        "weather": "freeze",
        "initiative": "soviet",
        "airStrikes": {"soviet": 1, "axis": 0},
        "units": placed,
        "reinforcements": [],
        "victory": VICTORY,
    }


# ---------------------------------------------------------------- map
TERRAIN_REF = {
    "Open": [(221, 221, 191)],
    "Hills": [(196, 159, 93)],
    "City": [(216, 199, 148)],
    "Village": [(199, 196, 171)],
    "Swamp": [(75, 155, 166), (151, 187, 171)],
}
ROAD = (189, 165, 99)
RAIL = (133, 24, 34)


def close_to(arr, color, tol):
    return (
        (np.abs(arr[:, :, 0].astype(np.int16) - color[0]) <= tol)
        & (np.abs(arr[:, :, 1].astype(np.int16) - color[1]) <= tol)
        & (np.abs(arr[:, :, 2].astype(np.int16) - color[2]) <= tol)
    )


def hex_mask(size, R, inset):
    half = size // 2
    y, x = np.mgrid[-half:half + 1, -half:half + 1]
    r = R - inset
    h = r * math.sqrt(3) / 2
    return (np.abs(x) / r + np.abs(y) / (2 * h) <= 1.0) & (np.abs(y) <= h)


def crop_padded(img, cx, cy, half):
    w, h = img.size
    x0, y0 = int(round(cx)) - half, int(round(cy)) - half
    canvas = Image.new("RGB", (half * 2 + 1, half * 2 + 1), (221, 221, 191))
    src = img.crop((x0, y0, x0 + half * 2 + 1, y0 + half * 2 + 1))
    canvas.paste(src, (max(0, -x0), max(0, -y0)))
    return np.asarray(canvas)


def classify_terrain(arr, mask):
    pixels = arr[mask]
    if pixels.size == 0:
        return "Open", 0.0
    n = pixels.shape[0]
    frac = {}
    for name, colors in TERRAIN_REF.items():
        f = 0
        for c in colors:
            f += int(np.count_nonzero(
                (np.abs(pixels[:, 0].astype(np.int16) - c[0]) <= 16)
                & (np.abs(pixels[:, 1].astype(np.int16) - c[1]) <= 16)
                & (np.abs(pixels[:, 2].astype(np.int16) - c[2]) <= 16)
            ))
        frac[name] = f / n
    dark = np.count_nonzero(
        (pixels.max(axis=1) < 95) & ((pixels.max(axis=1) - pixels.min(axis=1)) < 32)
    ) / n
    road = np.count_nonzero(
        (np.abs(pixels[:, 0].astype(np.int16) - ROAD[0]) <= 14)
        & (np.abs(pixels[:, 1].astype(np.int16) - ROAD[1]) <= 14)
        & (np.abs(pixels[:, 2].astype(np.int16) - ROAD[2]) <= 14)
    ) / n

    if frac["Hills"] > 0.30:
        return "Hills", frac["Hills"]
    if frac["Swamp"] > 0.22:
        return "Swamp", frac["Swamp"]
    if frac["City"] > 0.06 and dark > 0.05:
        return "City", frac["City"]
    if dark > 0.030:
        return "Village", dark
    if frac["City"] > 0.30:
        return "City", frac["City"]
    return "Open", frac["Open"]


def edge_river(img, cx, cy, R):
    angles = [0, 60, 120, 180, 240, 300]
    verts = [
        (cx + R * math.cos(math.radians(a)), cy + R * math.sin(math.radians(a)))
        for a in angles
    ]
    # Flat-top edges: NE (0-1), N (1-2), NW (2-3), SW (3-4), S (4-5), SE (5-0).
    edges = {"NE": (0, 1), "N": (1, 2), "NW": (2, 3), "SW": (3, 4), "S": (4, 5), "SE": (5, 0)}
    w, h = img.size
    px = img.load()
    out = {}
    for name, (i, j) in edges.items():
        x1, y1 = verts[i]
        x2, y2 = verts[j]
        dx, dy = x2 - x1, y2 - y1
        length = math.hypot(dx, dy) or 1
        nx, ny = -dy / length, dx / length
        blue = darkblue = total = 0
        for t in [k / 24 for k in range(4, 21)]:
            bx, by = x1 + dx * t, y1 + dy * t
            for off in (-5, -2, 0, 2, 5):
                x = int(round(bx + nx * off))
                y = int(round(by + ny * off))
                if not (0 <= x < w and 0 <= y < h):
                    continue
                r, g, b = px[x, y]
                total += 1
                if b > 120 and b > r + 30 and g > 70:
                    blue += 1
                    if r < 70 and g < 130 and b < 170:
                        darkblue += 1
        if total and blue / total > 0.10:
            out[name] = "major_river" if (darkblue / total) > 0.05 else "minor_river"
    return out


def neighbor_of(col, row, direction):
    odd = col % 2 == 1
    if direction == "N":
        return col, row + 1
    if direction == "S":
        return col, row - 1
    if direction == "NE":
        return col + 1, row if odd else row + 1
    if direction == "NW":
        return col - 1, row if odd else row + 1
    if direction == "SE":
        return col + 1, row - 1 if odd else row
    if direction == "SW":
        return col - 1, row - 1 if odd else row
    return None


OPPOSITE = {"N": "S", "S": "N", "NE": "SW", "SW": "NE", "NW": "SE", "SE": "NW"}


def symmetrize_rivers(hexes):
    """A river on one side of a hex must exist on the shared side of the neighbour."""
    for key, h in list(hexes.items()):
        for direction, kind in list(h["hexsides"].items()):
            nb = neighbor_of(h["col"], h["row"], direction)
            if not nb:
                continue
            nkey = f"{nb[0]}.{nb[1]:02d}"
            other = hexes.get(nkey)
            if not other:
                continue
            opposite = OPPOSITE[direction]
            if opposite not in other["hexsides"]:
                other["hexsides"][opposite] = kind


def build_map():
    fit = load_json(CAL / "grid_fit.json")
    img = Image.open(MAP_DIR / "Rostov-Map.png").convert("RGB")
    R = float(fit["size_R"])
    mask = hex_mask(121, R, 8.0)
    hexes = {}
    counts = Counter()
    with (CAL / "hex_index.csv").open(encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            if row["on_map"] != "1":
                continue
            col, r = int(row["col"]), int(row["row"])
            cx, cy = float(row["cx"]), float(row["cy"])
            arr = crop_padded(img, cx, cy, 60)
            terrain, conf = classify_terrain(arr, mask)
            counts[terrain] += 1
            key = f"{col}.{r:02d}"
            hexes[key] = {
                "col": col,
                "row": r,
                "cx": round(cx, 2),
                "cy": round(cy, 2),
                "on_map": True,
                "status": row["status"],
                "terrain": terrain,
                "terrain_source": "auto-v0",
                "terrain_confidence": round(float(conf), 3),
                "hexsides": edge_river(img, cx, cy, R),
                "features": [],
            }
    symmetrize_rivers(hexes)
    return {
        "meta": {
            "workId": "rostov-41",
            "orientation": "flat-top odd-q",
            "size_R": R,
            "dx": fit["dx"],
            "dy": fit["dy"],
            "origin": fit["origin"],
            "cols": fit["cols"],
            "rows": fit["rows"],
            "image": "res://assets/map/rostov.png",
            "image_wh": fit["image_wh"],
            "terrain_source": "auto-v0",
            "terrain_counts": dict(counts),
        },
        "hexes": hexes,
    }


def main():
    scenario_list = load_json(DB / "剧本" / "ROS_Scenarios.json")["scenarios"]
    scenario = next(x for x in scenario_list if x["id"] == "ROS-SC-2.4")

    OUT.mkdir(parents=True, exist_ok=True)
    ASSETS_MAP.mkdir(parents=True, exist_ok=True)
    ASSETS_CT.mkdir(parents=True, exist_ok=True)

    write_json(OUT / "tec.json", build_tec())
    write_json(OUT / "crt.json", build_crt())
    write_json(OUT / "units.json", build_units(scenario))
    write_json(OUT / "scenario_2_4.json", build_scenario(scenario_list))
    write_json(OUT / "map.json", build_map())
    write_json(ROOT / "data" / "series" / "scs-1.8.json", {
        "version": "1.8",
        "zoc_mp_cost": 2,
        "overrun_mp_cost": 2,
        "stacking_default": 3,
        "rounding": "half_up",
        "resultKinds": ["A", "D", "r", "d"],
        "phases": {
            "standard": ["reinforcement", "movement", "barrage", "combat",
                          "exploitation", "supply", "cleanup"],
            "german_extra_barrage": "pre-movement barrage only; each artillery once per turn",
        },
        "zoc": {
            "requires_printed_attack_at_least": 1,
            "blocks_supply": True,
            "retreat_loss_per_zoc_hex": 1,
            "overrun_prohibited_if_start_in_zoc": True,
        },
        "effects": {
            "dg": {"attack": 0.5, "defense": 0.5, "movement": 0.5,
                   "barrage": 0.5, "zoc": False, "exploit": False},
            "oos": {"attack": 0.5, "defense": 0.5, "movement": 0.5,
                    "barrage": False, "zoc": False, "exploit": False},
        },
    })
    write_json(OUT / "work.json", {
        "workId": "rostov-41",
        "name": "Rostov '41",
        "nameZh": "罗斯托夫 41",
        "series": "SCS",
        "seriesVersion": "1.8",
        "dataVersion": "2026-12-04",
        "status": "trial",
        "scenarios": ["2.4"],
        "terrainSource": "auto-v0",
    })
    write_json(ROOT / "data" / "catalog" / "works.json", {
        "works": [{
            "workId": "rostov-41",
            "name": "Rostov '41",
            "nameZh": "罗斯托夫 41",
            "seriesVersion": "1.8",
            "scenarios": [{
                "id": "2.4",
                "name": "Soviet Counterpunch",
                "nameZh": "苏军反击",
                "turns": [11, 14],
                "status": "trial",
            }],
        }]
    })

    shutil.copy2(MAP_DIR / "Rostov-Map.png", ASSETS_MAP / "rostov.png")
    copied = 0
    for p in IMG_DIR.glob("*.png"):
        shutil.copy2(p, ASSETS_CT / p.name)
        copied += 1

    print("units", len(load_json(OUT / "units.json")["units"]))
    print("hexes", len(load_json(OUT / "map.json")["hexes"]))
    print("counters copied", copied)
    print("terrain", load_json(OUT / "map.json")["meta"]["terrain_counts"])


if __name__ == "__main__":
    main()
