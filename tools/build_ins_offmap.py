"""把数据库里的离图炮兵池（INS-2.5）补进项目剧本文件。

只做一件事：读源数据库 `off_map_artillery_pool.counters`，按剧本号写进
`data/works/ins/scenario_<no>.json` 的 `offMapArtilleryPool`。其余字段一律不动，
所以这个脚本可以反复跑：跑一次、再跑一次，结果一样。

用法：py -3 tools/build_ins_offmap.py
"""

from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path(r"E:\Project_SCS\It_Never_Snows\数据库")
SCENARIOS_SRC = SOURCE / "剧本" / "INS_Scenarios.json"
OUT_DIR = ROOT / "data" / "works" / "ins"


def read_json(path: Path) -> dict:
    with path.open(encoding="utf-8") as f:
        return json.load(f)


def write_json(path: Path, value) -> None:
    # 与 import_ins_data.py 保持一致：indent=1、LF、结尾一个换行，改动才不会整文件重排。
    with path.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(value, fh, ensure_ascii=False, indent=1)
        fh.write("\n")


def pool_of(scenario: dict) -> dict:
    pool = scenario.get("off_map_artillery_pool")
    if not isinstance(pool, dict):
        return {"count": 0, "counters": [], "note": ""}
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
            "turn": int(raw.get("turn") or 0),
            "group": str(raw.get("group", "")),
        })
    return {"count": len(counters), "counters": counters, "note": str(pool.get("note", ""))}


def main() -> None:
    scenarios = read_json(SCENARIOS_SRC)["scenarios"]
    for scenario in scenarios:
        no = str(scenario.get("no", "")).strip()
        if not no:
            continue
        path = OUT_DIR / f"scenario_{no.replace('.', '_')}.json"
        if not path.exists():
            print(f"skip {no}: {path.name} 不存在")
            continue
        data = read_json(path)
        data["offMapArtilleryPool"] = pool_of(scenario)
        write_json(path, data)
        count = data["offMapArtilleryPool"]["count"]
        print(f"wrote {path.name} counters={count}", flush=True)


if __name__ == "__main__":
    main()
