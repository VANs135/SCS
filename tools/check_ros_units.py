#!/usr/bin/env python3
"""罗斯托夫单位表与源库逐枚对照（只读）。

口径：``data/works/rostov/units.json`` 的 162 枚里有 141 枚的 ``name`` 来自
ROS-SC-2.4 的 setup 条目 ``full`` 字段，21 枚来自 ``数据库\\_工作文件\\counters_final.json``。
本脚本按 ``counter_id`` 把两边对回源库原文，检查：id 集合一致、name 一致、
type / class 与源库 ``type``（或剧本 ``branch_inferred``）一致。

用法：
    python tools/check_ros_units.py

退出码：0 一致，1 有差异。
"""

from __future__ import annotations

import json
from pathlib import Path

SRC = Path(r"E:\Project_SCS\Rostov_41\数据库")
COUNTERS = SRC / "_工作文件" / "counters_final.json"
SCENARIOS = SRC / "剧本" / "ROS_Scenarios.json"
UNITS_OUT = Path(__file__).resolve().parents[1] / "data" / "works" / "rostov" / "units.json"
SCENARIO_ID = "ROS-SC-2.4"


def load(path: Path):
    with path.open(encoding="utf-8") as fh:
        return json.load(fh)


def main() -> int:
    counters = {f"C{c['src_index']:03d}": c for c in load(COUNTERS)}
    scenario = next(x for x in load(SCENARIOS)["scenarios"] if x["id"] == SCENARIO_ID)
    runtime = load(UNITS_OUT)["units"]

    setup: dict[str, dict] = {}
    for side in ("axis", "soviet"):
        for entry in scenario["setup"].get(side, []):
            for unit in entry["units"]:
                cid = unit.get("counter_id")
                if cid:
                    setup[cid] = unit

    bad_name: list[tuple] = []
    bad_type: list[tuple] = []
    orphan: list[str] = []
    for unit in runtime:
        uid = unit["id"]
        if uid in setup:
            src = setup[uid]
            want = str(src.get("full") or "")
            branch = str(src.get("branch_inferred") or "")
            if want and str(unit.get("name")) != want:
                bad_name.append((uid, unit.get("name"), want))
            if branch and str(unit.get("type")) != branch and str(unit.get("class")) != branch:
                bad_type.append((uid, unit.get("type"), branch))
        elif uid in counters:
            src = counters[uid]
            want = str(src.get("name_raw") or src.get("desig") or "")
            if want and str(unit.get("name")) not in (want, str(src.get("desig") or "")):
                bad_name.append((uid, unit.get("name"), want))
            want_type = str(src.get("type") or "")
            if want_type and str(unit.get("type")) != want_type:
                bad_type.append((uid, unit.get("type"), want_type))
        else:
            orphan.append(uid)

    runtime_ids = {u["id"] for u in runtime}
    lost = [k for k in setup if k not in runtime_ids]
    missing = [k for k in counters if k not in runtime_ids and k not in lost]

    print(f"源库计数器 {len(counters)} 枚 / 剧本点名 {len(setup)} 枚 / 运行时 {len(runtime)} 枚")
    print(f"name 不一致 {len(bad_name)}、type 不一致 {len(bad_type)}、"
          f"运行时多出 {len(orphan)}、剧本缺 {len(lost)}、计数器表缺 {len(missing)}")
    for row in bad_name[:20]:
        print(f"  name {row}")
    for row in bad_type[:20]:
        print(f"  type {row}")
    if orphan:
        print(f"  多出：{orphan}")
    if lost:
        print(f"  剧本缺：{lost}")
    if missing:
        print(f"  计数器表缺：{missing}")

    ok = not (bad_name or bad_type or orphan or lost or missing)
    print("ROSTOV UNITS OK" if ok else "ROSTOV UNITS MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())