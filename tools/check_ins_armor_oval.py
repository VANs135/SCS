#!/usr/bin/env python3
"""INS 1.16 装甲椭圆对照：源库 units.json 与运行时 units.json 的旗标是否一致。

用法：
    python tools/check_ins_armor_oval.py
    python tools/check_ins_armor_oval.py --after-import   # 顺带比对运行时 units.json

判定口径来自 INS_Rules_v1.1 1.16：只有单位符号里画了装甲椭圆的单位不能过
“No Tanks” 桥。2026-12-14 源库已逐枚标好（79 枚 true，缺省 = 没有椭圆），
运行时直接吃这个旗标；``data/works/ins/unit_traits.json`` 的 14 枚侦察名单
退化成旧数据包的兜底，只要求它是源库旗标的子集。

退出码：0 一致，1 有差异。
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path(r"E:\Project_SCS\It_Never_Snows\数据库")
UNITS_SRC = SOURCE / "单位" / "units.json"
OUT_DIR = ROOT / "data" / "works" / "ins"
TRAITS = OUT_DIR / "unit_traits.json"
UNITS_OUT = OUT_DIR / "units.json"


def load(path: Path):
    with path.open(encoding="utf-8") as fh:
        return json.load(fh)


def as_bool(value) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return bool(value)
    if isinstance(value, str):
        return value.strip().lower() in ("true", "yes", "y", "1")
    return False


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--after-import", action="store_true",
                    help="同时检查 data/works/ins/units.json 是否已带出旗标")
    args = ap.parse_args()

    pieces = load(UNITS_SRC).get("pieces", [])
    src = sorted(str(p.get("id")) for p in pieces if as_bool(p.get("armor_oval", False)))
    src_set = set(src)
    traits = sorted(str(u) for u in load(TRAITS).get("armor_oval", []))

    print(f"源库 units.json       : {len(pieces)} 枚，armor_oval=true {len(src)} 枚")
    print(f"unit_traits.json 名单 : {len(traits)} 枚（旧数据兜底）")

    ok = True
    extra_traits = [u for u in traits if u not in src_set]
    if extra_traits:
        print(f"  名单有、源库没旗标  : {', '.join(extra_traits)}")
        ok = False

    # 只是提示：class=armor 但印面没椭圆的单位（107 Pz Bgd、Pz Crew 等）。
    no_oval_armor = sorted(str(p.get("id")) for p in pieces
                           if str(p.get("type", "")).lower() == "armor"
                           and not as_bool(p.get("armor_oval", False)))
    if no_oval_armor:
        print(f"  class=armor 但无椭圆 : {len(no_oval_armor)} 枚（按符号放行轻桥）")

    if args.after_import:
        units = load(UNITS_OUT).get("units", [])
        runtime = sorted(str(u.get("id")) for u in units if as_bool(u.get("armor_oval", False)))
        print(f"运行时 units.json     : {len(units)} 枚，armor_oval=true {len(runtime)} 枚")
        if runtime != src:
            missing = [u for u in src if u not in set(runtime)]
            extra = [u for u in runtime if u not in src_set]
            if missing:
                print(f"  运行时缺旗标        : {', '.join(missing)}")
            if extra:
                print(f"  运行时多旗标        : {', '.join(extra)}")
            print("  运行时旗标与源库不一致：请重跑 tools/import_ins_data.py --units-only")
            ok = False

    print("ARMOR OVAL OK" if ok else "ARMOR OVAL MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())