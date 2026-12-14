#!/usr/bin/env python3
"""INS 1.16 装甲椭圆对照：源库 units.json 的 armor_oval 与运行时名单是否一致。

用法：
    python tools/check_ins_armor_oval.py
    python tools/check_ins_armor_oval.py --after-import   # 顺带比对运行时 units.json 的旗标

判定口径来自 INS_Rules_v1.1 1.16：只有单位符号里画了装甲椭圆的单位不能过
“No Tanks” 桥。源库逐枚写 ``"armor_oval": true`` 后，本脚本应报 0 差异；
在那之前运行时仍靠 ``data/works/ins/unit_traits.json`` 的名单兜底，
行为不变（见 v1.1 1.16 与 profile._is_armor）。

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
    traits = sorted(str(u) for u in load(TRAITS).get("armor_oval", []))

    print(f"源库 units.json       : {len(pieces)} 枚，armor_oval=true {len(src)} 枚")
    print(f"unit_traits.json 名单 : {len(traits)} 枚")

    missing = [u for u in traits if u not in src]
    extra = [u for u in src if u not in traits]
    if missing:
        print(f"  源库缺旗标（名单有）: {', '.join(missing)}")
    if extra:
        print(f"  源库多旗标（名单无）: {', '.join(extra)}")
    ok = not missing and not extra

    if args.after_import:
        units = load(UNITS_OUT).get("units", [])
        runtime = sorted(str(u.get("id")) for u in units if as_bool(u.get("armor_oval", False)))
        print(f"运行时 units.json     : {len(units)} 枚，armor_oval=true {len(runtime)} 枚")
        if runtime != src:
            print("  运行时旗标与源库不一致：请重跑 tools/import_ins_data.py")
            ok = False

    print("ARMOR OVAL OK" if ok else "ARMOR OVAL MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())