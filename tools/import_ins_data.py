#!/usr/bin/env python3
"""Import It Never Snows units, scenarios and charts into the SCS project.

The source database is authoritative and read-only. This script only
normalises it into the schemas the Godot project already uses for Rostov:

  data/works/ins/units.json        -> {"units": [...]}
  data/works/ins/scenario_5_1.json -> one file per scenario
  data/works/ins/tec.json          -> {"terrains": {...}}
  data/works/ins/crt.json          -> {"columns": [...], "rows": [...]}

It deliberately does not invent a map. Setup entries whose exact hex is not
known (``within`` radius, off-map, unparsed text, unresolved unit fragment)
are kept in ``pendingSetup`` instead of being placed on an anchor hex.

Source: E:\\Project_SCS\\It_Never_Snows\\数据库
"""

from __future__ import annotations

import json
import re
import argparse
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path(r"E:\Project_SCS\It_Never_Snows\数据库")
UNITS_SRC = SOURCE / "单位" / "units.json"
SCENARIOS_SRC = SOURCE / "剧本" / "INS_Scenarios.json"
TEC_SRC = SOURCE / "图表" / "INS_TEC_v3.json"
TABLES_SRC = SOURCE / "专规" / "INS_Tables.json"
OOA_SRC = SOURCE / "专规" / "INS_OoA.json"
OUT_DIR = ROOT / "data" / "works" / "ins"

WORK_ID = "it-never-snows"
SERIES_VERSION = "1.8"
RULES_VERSION = "1.1"

# 原文排印缺右括号的初设行：INS_Rules_v1.1 第 9 页（5.4 / 5.5 盟军 Set Up）
#   A47.14: 1 CW AL Bde (...), CW Glider Pilot Rgt (...), 1 CW Abn Div (1 CW Rec Co (-1 step)
# 书里末尾少一个 ")"，解析器把 "-1 step" 当成独立残片，1 CW Rec Co（INS-0605）
# 因此从未上图。这里按原文补回这一枚，并丢掉那条 fragment 记录。
SETUP_TYPO_FIXES = {
    "5.4": [{"rawPrefix": "A47.14:", "unitId": "INS-0605", "hex": "A47.14",
             "side": "allied", "formation": "1 CW Abn Div", "stepLoss": True}],
    "5.5": [{"rawPrefix": "A47.14:", "unitId": "INS-0605", "hex": "A47.14",
             "side": "allied", "formation": "1 CW Abn Div", "stepLoss": True}],
}

# 增援印表里的两类抽取错（不是规则错）：
#  1. 5.12 德军第 4 回合的格子里，107 Pz Bde 清单后面紧跟一句特规
#     "Air Strikes: Roll as per 1.11 and divide by 2 (rounded down)…"，
#     抽取把 "rounded down" 当单位、模糊匹配到了 I/180 Art 180 Div（INS-0115）。
#     这句已经单独落在 `airStrikeRule` 字段里，增援表里不该再有它。
#  2. 同一行的 "1/Greve, 2/Greve. 3/Greve LW FJ Co"：句号后面还有一枚 3/Greve，
#     抽取把 "2/Greve. 3/Greve LW FJ Co" 合成一条，于是 3/Greve（INS-0109）从没到场。
REINFORCEMENT_TABLE_FIXES = {
    "5.12": {
        "drop_ref_raws": ["rounded down"],
        "split_refs": [
            {
                "raw": "2/Greve. 3/Greve LW FJ Co",
                "into": [
                    {"raw": "2/Greve", "ref": "INS-0108", "name": "2/Greve 107 PzBgd"},
                    {"raw": "3/Greve LW FJ Co", "ref": "INS-0109", "name": "3/Greve 107 PzBgd"},
                ],
            }
        ],
        # 源库的 5.12 增援表只收到 XXX Corps 的 OoA 行，印表第 12 页的三批空降
        # （T1 E60.31/E59.30/E58.31、T2 与 T4 的 E59.30）整段缺失。缺行会让
        # airdrop 的兜底把 101 师的滑翔批全部按首回合投放，比印表早 1–3 回合。
        # 这里按原文补回，算子按 units.json 的 101 师编成逐枚点名。
        "add_rows": {
            "allies": [
                {
                    "turn": 1, "entry_area": "E59.30",
                    "units_raw": "101 Abn Div (C/326 Eng Co)",
                    "groups": [{"formation": "101 Abn Div", "units": ["C/326 Eng Co"],
                                "refs": [("C/326 Eng Co", "INS-0415")]}],
                },
                {
                    "turn": 1, "entry_area": "E58.31",
                    "units_raw": "506 Abn Rgt (all)",
                    "groups": [{"formation": "506 Abn Rgt",
                                "units": ["A/1", "B/1", "C/1", "D/2", "E/2", "F/2", "G/3", "H/3", "I/3"],
                                "refs": [("A/1", "INS-0440"), ("B/1", "INS-0441"), ("C/1", "INS-0442"),
                                         ("D/2", "INS-0443"), ("E/2", "INS-0444"), ("F/2", "INS-0445"),
                                         ("G/3", "INS-0446"), ("H/3", "INS-0447"), ("I/3", "INS-0448")]}],
                },
                {
                    "turn": 2, "entry_area": "E59.30",
                    "units_raw": "101 Abn Div (A/326, B/326 Eng Co, 377 Arty Bn)",
                    "groups": [{"formation": "101 Abn Div",
                                "units": ["A/326", "B/326 Eng Co", "377 Arty Bn"],
                                "refs": [("A/326", "INS-0413"), ("B/326 Eng Co", "INS-0414"),
                                         ("377 Arty Bn", "INS-0420")]}],
                },
                {
                    "turn": 2, "entry_area": "E59.30",
                    "units_raw": "327 Glider Rgt (AT AT Co, E/2, F/2, G/2 Glider Co, H/2 Mortar Co)",
                    "groups": [{"formation": "327 Glider Rgt",
                                "units": ["AT AT Co", "E/2", "F/2", "G/2 Glider Co", "H/2 Mortar Co"],
                                "refs": [("AT AT Co", "INS-0449"), ("E/2", "INS-0454"), ("F/2", "INS-0455"),
                                         ("G/2 Glider Co", "INS-0456"), ("H/2 Mortar Co", "INS-0457")]}],
                },
                {
                    "turn": 2, "entry_area": "E59.30",
                    "units_raw": "401 Glider Rgt (A/1, B/1, C/1 Glider Co, D/1 Mortar Co)",
                    "groups": [{"formation": "401 Glider Rgt",
                                "units": ["A/1", "B/1", "C/1 Glider Co", "D/1 Mortar Co"],
                                "refs": [("A/1", "INS-0458"), ("B/1", "INS-0459"),
                                         ("C/1 Glider Co", "INS-0460"), ("D/1 Mortar Co", "INS-0461")]}],
                },
                {
                    "turn": 4, "entry_area": "E59.30",
                    "units_raw": "101 Abn Div (A/81, B/81, C/81 AT Co, 321, 907 Arty Bn)",
                    "groups": [{"formation": "101 Abn Div",
                                "units": ["A/81", "B/81", "C/81 AT Co", "321", "907 Arty Bn"],
                                "refs": [("A/81", "INS-0416"), ("B/81", "INS-0417"),
                                         ("C/81 AT Co", "INS-0418"), ("321", "INS-0419"),
                                         ("907 Arty Bn", "INS-0421")]}],
                },
                {
                    "turn": 4, "entry_area": "E59.30",
                    "units_raw": "327 Glider Rgt (A/1, B/1, C/1 Glider Co, D/1 Mortar Co)",
                    "groups": [{"formation": "327 Glider Rgt",
                                "units": ["A/1", "B/1", "C/1 Glider Co", "D/1 Mortar Co"],
                                "refs": [("A/1", "INS-0450"), ("B/1", "INS-0451"),
                                         ("C/1 Glider Co", "INS-0452"), ("D/1 Mortar Co", "INS-0453")]}],
                },
            ]
        },
    }
}

# 补行要带算子名，main() 先把 units.json 建成 id -> name 表。
UNIT_NAMES = {}


def add_rows(table: dict, fix: dict) -> None:
    """把印表上有、源库没抽到的增援行补进去；同 (回合, 原文) 的行已经存在就不重复。"""
    for side, specs in (fix.get("add_rows") or {}).items():
        bucket = table.get(side)
        if not isinstance(bucket, list):
            bucket = []
            table[side] = bucket
        have = {(as_int(r.get("turn"), 0), str(r.get("units_raw", "")))
                for r in bucket if isinstance(r, dict)}
        for spec in specs:
            key = (as_int(spec["turn"], 0), str(spec["units_raw"]))
            if key in have:
                continue
            groups = []
            for grp in spec["groups"]:
                refs = [{"raw": raw, "status": "ok", "ref": uid,
                         "name": UNIT_NAMES.get(uid, uid)} for raw, uid in grp["refs"]]
                groups.append({"formation": grp["formation"],
                               "units": list(grp["units"]), "unit_refs": refs})
            bucket.append({"turn": key[0], "entry_area": spec["entry_area"],
                           "units_raw": spec["units_raw"], "groups": groups,
                           "status": None, "off_map": False})
        bucket.sort(key=lambda r: as_int(r.get("turn"), 0))


def normalise_reinforcement_table(sid: str, table: dict) -> dict:
    """按 REINFORCEMENT_TABLE_FIXES 修增援印表：删非算子行、拆被句号粘住的算子、补回漏行。"""
    fix = REINFORCEMENT_TABLE_FIXES.get(str(sid))
    if not fix or not isinstance(table, dict):
        return table
    add_rows(table, fix)
    drop = {str(x).lower() for x in fix.get("drop_ref_raws", [])}
    split = {str(x["raw"]): x["into"] for x in fix.get("split_refs", [])}
    for key, rows in table.items():
        if not isinstance(rows, list):
            continue
        for row in rows:
            if not isinstance(row, dict):
                continue
            for group in row.get("groups") or []:
                if not isinstance(group, dict):
                    continue
                refs = group.get("unit_refs")
                if not isinstance(refs, list):
                    continue
                out = []
                for ref in refs:
                    raw = str(ref.get("raw", "")) if isinstance(ref, dict) else ""
                    if raw.lower() in drop:
                        continue
                    if raw in split:
                        for item in split[raw]:
                            out.append({"raw": item["raw"], "status": "ok",
                                        "ref": item["ref"], "name": item["name"]})
                        continue
                    out.append(ref)
                group["unit_refs"] = out
            # 组里删空了就整组删掉，别在窗口里留空行。
            row["groups"] = [g for g in (row.get("groups") or [])
                             if isinstance(g, dict) and any(
                                 isinstance(r, dict) for r in (g.get("unit_refs") or []))]
    return table


SIDE_MAP = {"axis": "german", "allied": "allied"}
CLASS_MAP = {
    "infantry": "infantry",
    "armor": "armor",
    "recce": "recon",
    "artillery": "artillery",
    "at": "at",
    "aa": "aa",
    "engineer": "engineer",
    "naval": "naval",
    "pilot": "pilot",
    "combat": "combat",
}


def read_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8-sig") as fh:
        return json.load(fh)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_json(path: Path, value) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(value, fh, ensure_ascii=False, indent=1)
        fh.write("\n")


def as_int(value, default: int = 0) -> int:
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, int):
        return value
    if isinstance(value, float):
        return int(value)
    if isinstance(value, str):
        text = value.strip()
        if re.fullmatch(r"-?\d+", text):
            return int(text)
    return default


def as_bool(value, default: bool = False) -> bool:
    """源库布尔字段的宽松读取：true/false、'true'/'false'、1/0、yes/no。"""
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return bool(value)
    if isinstance(value, str):
        text = value.strip().lower()
        if text in ("true", "yes", "y", "1"):
            return True
        if text in ("false", "no", "n", "0", ""):
            return False
    return default


def side_id(raw: str) -> str:
    return SIDE_MAP.get(str(raw), str(raw))


def class_id(raw: str) -> str:
    return CLASS_MAP.get(str(raw), str(raw))


def movement_value(front: dict) -> tuple[int, str]:
    raw = front.get("movement")
    if isinstance(raw, int):
        return raw, str(raw)
    if isinstance(raw, float) and raw.is_integer():
        return int(raw), str(int(raw))
    text = "" if raw is None else str(raw).strip()
    return as_int(text, 0), text


def normalise_unit(piece: dict) -> dict:
    front = piece.get("front") if isinstance(piece.get("front"), dict) else {}
    back = piece.get("back") if isinstance(piece.get("back"), dict) else {}
    ranged = bool(piece.get("ranged", False))
    movement, movement_raw = movement_value(front)
    barrage = front.get("barrage")
    if ranged and barrage is None:
        barrage = front.get("attack")
    # For ranged units the first printed number is the Barrage Rating, not an
    # attack strength. Keeping it as Attack would let artillery attack in
    # ground combat, which INS-1.9 forbids.
    attack = 0 if ranged else as_int(front.get("attack"), 0)
    formation = piece.get("division") or piece.get("group") or ""
    out = {
        "id": str(piece.get("id", "")),
        "name": str(piece.get("name", "")),
        "entry": str(piece.get("entry", piece.get("name", ""))),
        "side": side_id(str(piece.get("side", ""))),
        "nation": str(piece.get("nation", "")),
        "nation_zh": str(piece.get("nation_zh", "")),
        "type": str(piece.get("type", "")),
        "type_zh": str(piece.get("type_zh", "")),
        "class": class_id(str(piece.get("type", ""))),
        "formation": str(formation),
        "group": str(piece.get("group", "")),
        "division": piece.get("division"),
        "attack": attack,
        "defense": as_int(front.get("defense"), 0),
        "movement": movement,
        "movement_raw": movement_raw,
        "movement_na": movement_raw.strip().lower() == "na",
        "barrage": None if barrage is None else as_int(barrage, 0),
        "range": None if piece.get("range") is None else as_int(piece.get("range"), 0),
        "steps": max(1, as_int(piece.get("steps"), 1)),
        "exploit": bool(piece.get("exploit", False)),
        "motorized": False,
        "recon": str(piece.get("type", "")) == "recce",
        "artillery": ranged,
        "heavy_artillery": bool(piece.get("heavy_artillery", False)),
        "art_class": piece.get("art_class"),
        "ammo_required": piece.get("ammo_required"),
        "ammo_pool": piece.get("ammo_pool"),
        "image": str(piece.get("image", "")),
        "back_image": str(back.get("image") or ""),
        "capabilities": piece.get("capabilities", []),
        "airborne_mode": piece.get("airborne_mode"),
        "airborne_mode_zh": piece.get("airborne_mode_zh"),
        "source": "ins-units",
    }
    # 1.16 的装甲椭圆：源库写了这个布尔字段才带出来。没写就不产出，
    # 免得 686 枚全落一个 false（运行时靠 unit_traits.json 的名单兜底）。
    if "armor_oval" in piece:
        out["armor_oval"] = as_bool(piece.get("armor_oval"))
    return out


def parse_mp(text: str) -> dict:
    raw = str(text or "").strip()
    low = raw.lower()
    out = {"raw": raw, "kind": "flat", "value": 0}
    if not raw:
        return out
    if low.startswith("ot"):
        out["kind"] = "other_terrain"
        return out
    if raw.startswith("P") or raw.startswith("p"):
        out["kind"] = "prohibited"
        if "dukw" in low:
            out["dukw_value"] = as_int(re.search(r"\+(\d+)", raw).group(1), 0) if re.search(r"\+(\d+)", raw) else 0
        return out
    if raw.startswith("+"):
        out["kind"] = "add"
        out["value"] = as_int(re.search(r"\+(\d+)", raw).group(1), 0) if re.search(r"\+(\d+)", raw) else 0
        if "dukw" in low:
            m = re.search(r"\+(\d+)\s*with\s*\{DUKW\}", raw, re.I)
            if m:
                out["dukw_value"] = int(m.group(1))
        return out
    if "if ma" in low or "ma>=" in low or "ma<" in low:
        out["kind"] = "special"
        values = [int(x) for x in re.findall(r"\b(\d+)\s+if", raw)]
        if values:
            out["value"] = values[0]
        high = re.search(r"(\d+)\s+if\s+MA\s*>=\s*8", raw, re.I)
        if high:
            out["high_ma_value"] = int(high.group(1))
        out["note"] = "Polder uses printed MA (2 if MA<8 or DUKW; 5 if MA>=8 and no DUKW)"
        return out
    if raw in ("½", "1/2", "1/2 "):
        out["kind"] = "fraction"
        out["value"] = 0.5
        return out
    m = re.match(r"(\d+(?:\.\d+)?)", raw)
    if m:
        value = float(m.group(1))
        out["value"] = int(value) if value.is_integer() else value
        return out
    out["kind"] = "raw"
    return out


def parse_combat(text: str) -> dict:
    raw = str(text or "").strip()
    low = raw.lower()
    out = {"raw": raw, "shift": 0, "attacker_half": False, "prohibited": False, "alternate": False}
    if not raw or raw in ("-", "NE", "ot"):
        return out
    if "alternate" in low:
        out["alternate"] = True
    if "left" in low:
        m = re.search(r"left\s*(?:shift)?\s*(\d+)", low)
        out["shift"] = -int(m.group(1)) if m else -1
    elif "right" in low:
        m = re.search(r"right\s*(?:shift)?\s*(\d+)", low)
        out["shift"] = int(m.group(1)) if m else 1
    if "x ½" in raw or "x1/2" in low or "a x" in low:
        out["attacker_half"] = True
    if raw.startswith("P") or "prohibited" in low:
        out["prohibited"] = True
    return out


def parse_barrage(text: str) -> dict:
    raw = str(text or "").strip()
    out = {"raw": raw, "mod": 0}
    if not raw or raw == "-" or raw.lower() == "ot":
        return out
    m = re.search(r"([+-])\s*(\d+)", raw)
    if m:
        out["mod"] = int(m.group(2)) * (-1 if m.group(1) == "-" else 1)
    return out


def parse_overrun(value) -> dict:
    raw = "" if value is None else str(value).strip()
    low = raw.lower()
    if low == "ot":
        state = -1
    elif low in ("yes", "true", "1") or "yes" in low:
        state = 1
    else:
        state = 0
    return {"raw": raw, "state": state, "allowed": state == 1}


def parse_air_drop(value) -> dict:
    raw = "" if value is None else str(value).strip()
    low = raw.lower()
    if low == "ot":
        return {"raw": raw, "level": -1}
    m = re.match(r"(\d+)", raw)
    return {"raw": raw, "level": int(m.group(1)) if m else 0}


def normalise_tec(src: dict) -> dict:
    terrains = {}
    for row in src.get("rows", []):
        name = str(row.get("terrain", "")).strip()
        if not name:
            continue
        rec = {
            "terrain": name,
            "mp": parse_mp(row.get("mp_cost", "")),
            "combat": parse_combat(row.get("combat", "")),
            "barrage": parse_barrage(row.get("barrage", "")),
            "overrun": parse_overrun(row.get("overrun", "")),
            "air_drop": parse_air_drop(row.get("air_drop", "")),
            "notes": row.get("notes", []),
        }
        terrains[name] = rec
    return {
        "meta": dict(src.get("meta", {})),
        "columns": src.get("columns", []),
        "columns_zh": src.get("columns_zh", []),
        "legend": src.get("legend", []),
        "notes": src.get("notes", []),
        "terrains": terrains,
    }


def normalise_crt(tables: dict, tec: dict) -> dict:
    table = tables.get("app8_combat_table", {})
    columns = ["die"] + [str(c) for c in table.get("columns", [])]
    rows = []
    for row in table.get("rows", []):
        rec = {"die": as_int(row.get("dice"), 0)}
        results = row.get("results", {})
        if isinstance(results, dict):
            for col in columns[1:]:
                rec[col] = str(results.get(col, "-"))
        rows.append(rec)
    meta = {
        "title": "Combat Table",
        "title_zh": "战斗表",
        "version": "INS v1.1",
        "source_pdf": "INS_Rules_v1.1.pdf",
        "source_page": table.get("source_page", 20),
        "schema": "ins-crt/1",
        "extract_note": "APP8；保留原结果串（A#/D#/r#/d#），地形 Alternate Result 由专规另行判定",
    }
    return {
        "meta": meta,
        "columns": columns,
        "rows": rows,
        "resultGrammar": "A#/D#/r#/d#",
        "legend": table.get("legend", {}),
        "terrainEffects": tec.get("terrains", {}),
    }


def scenario_initiative(scenario: dict) -> str:
    text = str(scenario.get("text", ""))
    m = re.search(r"First Player:\s*([^\n]+)", text, re.I)
    if m:
        line = m.group(1).lower()
        if "german" in line:
            return "german"
        if "allied" in line:
            return "allied"
    return "allied"


def setup_entries(scenario: dict, side: str) -> list[dict]:
    entries = scenario.get("setup", {}).get(side, [])
    return entries if isinstance(entries, list) else []


def normalise_offmap_pool(pool) -> dict:
    """把数据库的 off_map_artillery_pool 收敛成引擎要用的形状。

    只留引擎真正会用到的字段：id/name/side/source/turn/group。射程、火力、弹药
    都在单位库里按同一枚 ref 查，不在这里复制，免得两处数据打架。
    """
    if not isinstance(pool, dict):
        return {"count": 0, "counters": []}
    counters = []
    for raw in pool.get("counters", []) or []:
        if not isinstance(raw, dict):
            continue
        ref = str(raw.get("ref", "")).strip()
        if not ref:
            continue
        counters.append({
            "id": ref,
            "name": str(raw.get("name", "")),
            "side": str(raw.get("side", "")),
            "source": str(raw.get("source", "setup")),
            "turn": as_int(raw.get("turn"), 0),
            "group": str(raw.get("group", "")),
        })
    return {"count": len(counters), "counters": counters, "note": str(pool.get("note", ""))}


def normalise_scenario(scenario: dict) -> dict:
    units = []
    pending = []
    seen = set()
    duplicates = []
    all_refs = {}
    # Flag repeats even when one copy sits in a pending "within radius" entry;
    # silently overwriting a unit id would hide a real setup conflict.
    for side in ("allied", "german"):
        for entry in setup_entries(scenario, side):
            for group in entry.get("groups", []):
                for ref in group.get("unit_refs", []):
                    if str(ref.get("status", "")) != "ok":
                        continue
                    uid = str(ref.get("ref", ""))
                    if not uid:
                        continue
                    if uid in all_refs:
                        duplicates.append({
                            "unitId": uid,
                            "side": side,
                            "firstRaw": all_refs[uid],
                            "repeatRaw": str(entry.get("raw", "")),
                        })
                    else:
                        all_refs[uid] = str(entry.get("raw", ""))
    for side in ("allied", "german"):
        for index, entry in enumerate(setup_entries(scenario, side)):
            raw = str(entry.get("raw", ""))
            if not entry.get("parsed"):
                pending.append({
                    "side": side, "raw": raw,
                    "reason": entry.get("reason", "unparsed"),
                })
                continue
            if entry.get("off_map"):
                pending.append({
                    "side": side, "raw": raw, "reason": "off_map",
                    "ruleRef": entry.get("rule_ref"),
                    "groups": entry.get("groups", []),
                })
                continue
            if entry.get("within"):
                pending.append({
                    "side": side, "raw": raw, "reason": "within_radius",
                    "anchorHex": (entry.get("hexes") or [None])[0],
                    "within": entry.get("within"),
                    "groups": entry.get("groups", []),
                })
                continue
            hexes = entry.get("hexes") or []
            if len(hexes) != 1:
                pending.append({
                    "side": side, "raw": raw, "reason": "ambiguous_hexes",
                    "hexes": hexes,
                    "groups": entry.get("groups", []),
                })
                continue
            hx = str(hexes[0])
            placed_any = False
            for group in entry.get("groups", []):
                formation = str(group.get("formation", ""))
                for ref in group.get("unit_refs", []):
                    status = str(ref.get("status", ""))
                    uid = str(ref.get("ref", ""))
                    if status != "ok" or not uid:
                        pending.append({
                            "side": side, "raw": raw, "reason": "unresolved_unit_ref",
                            "unitRef": ref, "anchorHex": hx,
                        })
                        continue
                    if uid in seen:
                        continue
                    seen.add(uid)
                    units.append({
                        "unitId": uid,
                        "hex": hx,
                        "side": side,
                        "formation": formation,
                        # 原文 "(-1 step)" 是开局就带一步损失，固定格也要落。
                        "stepLoss": bool(ref.get("step_minus_1", False)),
                        "dg": False,
                    })
                    placed_any = True
            if not placed_any and not entry.get("groups"):
                pending.append({
                    "side": side, "raw": raw, "reason": "no_unit_groups",
                    "anchorHex": hx,
                })

    text = scenario.get("text", "")
    victory = scenario.get("victory", [])
    if isinstance(victory, str):
        victory = [victory]
    for fix in SETUP_TYPO_FIXES.get(str(scenario.get("no", "")), []):
        if any(str(u.get("unitId", "")) == str(fix["unitId"]) for u in units):
            continue
        units.append({
            "unitId": str(fix["unitId"]),
            "hex": str(fix["hex"]),
            "side": str(fix["side"]),
            "formation": str(fix["formation"]),
            "stepLoss": bool(fix.get("stepLoss", False)),
            "dg": False,
        })
        seen.add(str(fix["unitId"]))
        pending = [
            p for p in pending
            if not (str(p.get("reason", "")) == "unresolved_unit_ref"
                    and str(p.get("raw", "")).startswith(str(fix["rawPrefix"])))
        ]
    out = {
        "schemaVersion": 1,
        "scenarioId": str(scenario.get("no", "")),
        "sourceScenarioId": str(scenario.get("id", "")),
        "workId": WORK_ID,
        "name": str(scenario.get("name", "")),
        "nameZh": str(scenario.get("name_zh") or ""),
        "status": "data-only-map-pending",
        "seriesVersion": SERIES_VERSION,
        "rulesVersion": RULES_VERSION,
        "firstTurn": as_int(scenario.get("first_turn"), 1),
        "lastTurn": as_int(scenario.get("last_turn"), 17),
        "weather": "clear",
        "initiative": scenario_initiative(scenario),
        "airStrikes": {"allied": 0, "german": 0},
        "airStrikeRule": scenario.get("air_strikes", []),
        "units": units,
        "pendingSetup": pending,
        "duplicateSetupRefs": duplicates,
        "reinforcements": scenario.get("reinforcements", []),
        "reinforcementTable": normalise_reinforcement_table(
            str(scenario.get("no", "")), scenario.get("reinforcement_table", {})),
        "victory": victory,
        "specialRules": scenario.get("special_rules", []),
        "supply": scenario.get("supply", []),
        "offMapArtillery": scenario.get("off_map_artillery", []),
        # INS-2.5 的离图炮兵池：Map E “0” 行/后续 Off-Map 增援。剧本里给的是说明文字，
        # 真正的炮台清单在 off_map_artillery_pool.counters，之前只带了文字，池被丢掉了。
        "offMapArtilleryPool": normalise_offmap_pool(scenario.get("off_map_artillery_pool")),
        "artilleryPoints": scenario.get("artillery_points", {}),
        "bridgeMarkers": scenario.get("bridge_markers", []),
        "playingArea": scenario.get("playing_area"),
        "source": {
            "pdf": scenario.get("source_pdf", ""),
            "pageFirst": scenario.get("page_first", 0),
            "pageLast": scenario.get("page_last", 0),
            "parseStatus": scenario.get("parse_status", {}),
        },
        "text": text,
    }
    return out


## 导入器只做数据搬运：下面这些键以源库生成结果为准，其余键
## （ammo / supply / victory / status / nameZh / reinforcements / exit / playAreaSheets …
## 以及以后新增的专规字段）只要运行时剧本里已有内容，就保留旧值。
GENERATED_KEYS = {
    "schemaVersion", "scenarioId", "sourceScenarioId", "workId", "name",
    "firstTurn", "lastTurn", "airStrikeRule", "units", "pendingSetup",
    "duplicateSetupRefs", "reinforcementTable", "specialRules",
    "offMapArtillery", "offMapArtilleryPool", "artilleryPoints",
    "bridgeMarkers", "playingArea", "source", "text",
}


def _has_value(value) -> bool:
    if value is None:
        return False
    if isinstance(value, (str, list, dict)):
        return len(value) > 0
    return True


def merge_keep_hand(generated: dict, existing: dict, generated_keys: set) -> tuple[dict, list[str]]:
    """按运行时键序合并：生成键以源库为准，其余键有内容就保留（写进日志）。"""
    merged = {}
    kept = []
    for key in list(existing) + [k for k in generated if k not in existing]:
        if key in generated_keys:
            if key in generated:
                merged[key] = generated[key]
            continue
        if key in existing and _has_value(existing[key]):
            merged[key] = existing[key]
            kept.append(key)
        elif key in generated:
            merged[key] = generated[key]
    return merged, kept


def merge_unit(generated: dict, existing: dict) -> dict:
    """单位按同样口径合并：主导入器不产出的字段（back_* / dukw_* 等）沿用运行时旧值。

    背值与黄鸭面由 `import_ins_back_values.py` / `import_ins_dukw_faces.py` 单独打补丁，
    主导入器重跑时不能把它们抹掉。
    """
    merged = {}
    keys = list(existing) + [k for k in generated if k not in existing]
    for key in keys:
        if key in generated:
            merged[key] = generated[key]
        elif key in existing:
            merged[key] = existing[key]
    return merged


def main() -> None:
    parser = argparse.ArgumentParser(description="INS 数据导入")
    parser.add_argument("--units-only", action="store_true",
                        help="只重写 units.json，不动剧本/表/work.json（单位字段微调时用）")
    parser.add_argument("--from-scratch", action="store_true",
                        help="丢掉运行时剧本里人工确认过的字段，整份按源库重建（慎用）")
    parser.add_argument("--data-version", default="",
                        help="work.json 的 dataVersion；不给就保留现值")
    args = parser.parse_args()
    units_src = read_json(UNITS_SRC)
    scenarios_src = read_json(SCENARIOS_SRC)
    tec_src = read_json(TEC_SRC)
    tables_src = read_json(TABLES_SRC)
    ooa_src = read_json(OOA_SRC)

    units = [normalise_unit(p) for p in units_src.get("pieces", [])]
    UNIT_NAMES.clear()
    UNIT_NAMES.update({u["id"]: u["name"] for u in units})
    units_path = OUT_DIR / "units.json"
    if not args.from_scratch and units_path.exists():
        old_units = {str(u.get("id", "")): u
                     for u in read_json(units_path).get("units", [])}
        units = [merge_unit(u, old_units[u["id"]]) if u["id"] in old_units else u
                 for u in units]
    units_out = {
        "schemaVersion": 1,
        "workId": WORK_ID,
        "meta": {
            "title": units_src.get("meta", {}).get("title", "It Never Snows units"),
            "count": len(units),
            "source_sha256": sha256(UNITS_SRC),
            "source": str(UNITS_SRC),
            "note": "ranged units store the first printed number as barrage, not attack",
        },
        "units": units,
    }
    write_json(units_path, units_out)
    if args.units_only:
        print(f"wrote {units_path} units={len(units)} (units-only)")
        return

    tec = normalise_tec(tec_src)
    write_json(OUT_DIR / "tec.json", tec)
    crt = normalise_crt(tables_src, tec)
    write_json(OUT_DIR / "crt.json", crt)

    ooa = {
        "schemaVersion": 1,
        "workId": WORK_ID,
        "meta": dict(ooa_src.get("meta", {})),
        "german": ooa_src.get("german", []),
        "allied": ooa_src.get("allied", []),
        "countMismatch": ooa_src.get("count_mismatch", []),
        "sourceSha256": sha256(OOA_SRC),
    }
    ooa_path = OUT_DIR / "ooa.json"
    preserved_log = []
    if not args.from_scratch and ooa_path.exists():
        # OOA 里的 usage（哪几本剧本用排列图）是人工确认的，导入器不生成。
        ooa, kept = merge_keep_hand(ooa, read_json(ooa_path), set(ooa))
        if kept:
            preserved_log.append("ooa: " + ",".join(kept))
    write_json(ooa_path, ooa)

    scenario_ids = []
    total_units = 0
    for scenario in scenarios_src.get("scenarios", []):
        data = normalise_scenario(scenario)
        sid = data["scenarioId"]
        if not sid:
            continue
        path = OUT_DIR / f"scenario_{sid.replace('.', '_')}.json"
        if not args.from_scratch and path.exists():
            data, kept = merge_keep_hand(data, read_json(path), GENERATED_KEYS)
            if kept:
                preserved_log.append(f"{sid}: " + ",".join(kept))
        scenario_ids.append(sid)
        total_units += len(data["units"])
        write_json(path, data)

    work = read_json(OUT_DIR / "work.json")
    # 导入器只做数据搬运：已通过验收的状态（*-complete）不被重新降级
    status = str(work.get("status", ""))
    if not status.endswith("-complete"):
        status = "data-partial-map-missing"
    update = {
        "status": status,
        "scenarios": scenario_ids,
        "unitCount": len(units),
        "scenarioCount": len(scenario_ids),
        "ooaGermanRows": len(ooa["german"]),
        "ooaAlliedRows": len(ooa["allied"]),
    }
    # dataVersion 是人工维护的数据日期戳：不给参数就保留现值，别拿脚本里的常量盖掉。
    if args.data_version:
        update["dataVersion"] = args.data_version
    if not status.endswith("-complete"):
        update["notes"] = "单位、5.1–5.12 剧本、TEC/CRT 已导入；地图与精确初设坐标未到位，暂不可开局。"
    work.update(update)
    write_json(OUT_DIR / "work.json", work)

    for line in preserved_log:
        print("kept hand fields  " + line)

    print(f"wrote {OUT_DIR / 'units.json'} units={len(units)}")
    print(f"wrote {OUT_DIR / 'tec.json'} terrains={len(tec['terrains'])}")
    print(f"wrote {OUT_DIR / 'crt.json'} rows={len(crt['rows'])}")
    print(f"wrote {OUT_DIR / 'ooa.json'} german={len(ooa['german'])} allied={len(ooa['allied'])}")
    print(f"wrote {len(scenario_ids)} scenario files, exact units={total_units}")
    print("scenarios=" + ",".join(scenario_ids))


if __name__ == "__main__":
    main()
