"""把源库单位数据里「背面」的印值补进 data/works/ins/units.json。

SCS 的算子背面就是减损后的那一面：掉一步之后，攻/防/炮击/射程/移动都用背面印值，
不只是换张图。我们的 units.json 只存了正面，导致减损只换皮不改数。

源库（`It_Never_Snows/数据库/单位/units_*.json`）的每条单位都有 `front` / `back`
两个对象，值直接从算子图上读；这里把 back 的 attack/defense/barrage/range/movement
转存成 `back_attack` / `back_defense` / `back_barrage` / `back_range` / `back_movement`
五个扁平字段（与正面相同的值不写，省得数据里重复）。

只补这几个键，不动其它字段；幂等，可重复跑。
"""

from __future__ import annotations

import json
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
UNITS = ROOT / "data" / "works" / "ins" / "units.json"
SRC = Path(r"E:\Project_SCS\It_Never_Snows\数据库\单位")

SRC_FILES = ("units_artillery.json", "units_armor.json", "units_guns.json",
             "units_infantry.json", "units_support.json", "units_airborne.json")
FIELDS = ("attack", "defense", "barrage", "range", "movement")


def load_src() -> dict:
    out = {}
    for name in SRC_FILES:
        path = SRC / name
        if not path.exists():
            print("missing", path)
            continue
        data = json.loads(path.read_text(encoding="utf-8"))
        rows = data["units"] if isinstance(data, dict) else data
        for u in rows:
            if not isinstance(u, dict) or not u.get("id"):
                continue
            # units_airborne.json 里同一批单位是空壳（front/back 都是 null），
            # 真正读过图面数值的在 artillery/armor/guns/infantry/support 里。
            if not isinstance(u.get("front"), dict):
                continue
            out[u["id"]] = u
    return out


def main() -> None:
    src = load_src()
    raw = UNITS.read_text(encoding="utf-8")
    data = json.loads(raw, object_pairs_hook=OrderedDict)
    rows = data["units"]
    added = kept = no_back = 0

    for u in rows:
        defn = src.get(u.get("id", ""))
        if not defn:
            no_back += 1
            continue
        back = defn.get("back") or {}
        front = defn.get("front") or {}
        if not isinstance(back, dict) or not back.get("image"):
            # 一血单位没有真背面（源库记成 blank_national）
            for k in FIELDS:
                u.pop(f"back_{k}", None)
            no_back += 1
            continue
        written = False
        for k in FIELDS:
            bv = back.get(k)
            fv = front.get(k)
            if bv is None:
                u.pop(f"back_{k}", None)
                continue
            if fv is not None and int(bv) == int(fv):
                u.pop(f"back_{k}", None)
                continue
            u[f"back_{k}"] = int(bv)
            written = True
        if written:
            added += 1
        else:
            kept += 1

    out = json.dumps(data, ensure_ascii=False, indent=1) + "\n"
    if out != raw:
        UNITS.write_text(out, encoding="utf-8", newline="\n")
    print(f"写入了背面数值的单位 {added}，正背同值 {kept}，无一血 {no_back}")


if __name__ == "__main__":
    main()
