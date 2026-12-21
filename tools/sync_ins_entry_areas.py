# -*- coding: utf-8 -*-
"""把地图编辑器源库的 entry_hexes.json 同步成运行期 entry_areas.json。

源库：E:\\Project_SCS\\It_Never_Snows\\图片素材\\map\\_数据库\\entry_hexes.json
运行期：E:\\Project_SCS\\SCS\\data\\works\\ins\\entry_areas.json

地图编辑器只改源库，不会自动写运行数据；改完入场格后跑一次本脚本。
"""
from __future__ import annotations

import json
from pathlib import Path

SRC = Path(r"E:\Project_SCS\It_Never_Snows\图片素材\map\_数据库\entry_hexes.json")
OUT = Path(r"E:\Project_SCS\SCS\data\works\ins\entry_areas.json")

SIDE_ZH = {"allied": "盟军", "german": "德军"}


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def dump(path: Path, data) -> None:
    path.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


def main() -> None:
    src = load(SRC)
    order = [str(x) for x in src.get("letters", [])]
    sides = {str(k): str(v) for k, v in (src.get("sides", {}) or {}).items()}

    grouped: dict[str, list[dict]] = {letter: [] for letter in order}
    for item in src.get("items", []):
        letter = str(item.get("letter", "")).strip().upper()
        if letter not in grouped:
            continue
        hx = str(item.get("hex_id", "")).strip()
        if not hx:
            continue
        grouped[letter].append({
            "hex": hx,
            "center": item.get("center_px"),
        })

    areas: dict[str, dict] = {}
    for letter in order:
        rows = grouped.get(letter, [])
        hexes = [str(r["hex"]) for r in rows]
        markers = []
        for r in rows:
            px = r.get("center")
            if isinstance(px, list) and len(px) == 2:
                markers.append({
                    "hex": str(r["hex"]),
                    "marker": [round(float(px[0]), 1), round(float(px[1]), 1)],
                })
        areas[letter] = {
            "side": sides.get(letter, "german" if letter != "A" else "allied"),
            "hexes": hexes,
            "markers": markers,
        }

    out = {
        "schemaVersion": 1,
        "workId": "it-never-snows",
        "source": "图片素材/map/_数据库/entry_hexes.json（地图编辑器「进场」页签）",
        "note": ("A–L 入场区：A 盟军（南缘），B–L 德军（西/北/东缘）。"
                 "由地图编辑器 entry_hexes.json 同步；同一字母可有多格。"),
        "order": order,
        "areas": areas,
    }
    dump(OUT, out)
    total = sum(len(v["hexes"]) for v in areas.values())
    print(f"synced {total} entry hexes across {len(areas)} areas -> {OUT}")


if __name__ == "__main__":
    main()
