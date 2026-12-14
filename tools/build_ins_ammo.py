"""把 1.8b 的炮兵弹药库存口径写进 data/works/ins/scenario_5_*.json。

规则 1.8b 只给结构（德军一池、盟军每个空降编成一池、XXX 军无限、每次炮击耗 1 点），
**起始库存和每回合补弹是按剧本 5.x 原文给的**，早前程序里写成了常量（德军 30、
空降师各 8），与多数剧本不符。这里把源库 `units_ammo.json` 的 `scenario_stocks`
（逐条从剧本原文结构化）转成剧本 json 里的 `ammo` 字段：

  alliedModel             three_airborne_pools / single_allied_pool
  airborneStartPerDivision  每个空降师开局点数（0/8），null = 未给
  airborneStartTotal     只给总数的剧本（5.5 的 "Airborne: 9"），null = 未给
  airborneStartTotalPool 该总数落到哪个池（5.5 全是 1 空降师编成 → AMMO-1ABN）
  airborneUnlimited      空降部队弹药无限（5.7/5.8）
  perYellowUnitLanded    每有 1 个黄色炮兵空降落地就到这个池 +N 点（"the ammo comes
                         with the artillery"，落地即算，炮兵本身摔毁也照给）
  airdropAmmoAllowed     剧本明写「不用弹药空投」时为 false（5.5/5.6）
  alliedStart / alliedPerTurn   single_allied_pool 剧本的开局与每回合加点（5.6）
  xxxUnlimited           XXX 军补给线内无限（1.8b）
  germanStart            德军起始点数（-1 = 无限）
  germanPerTurn          {table:APP3, divisor?, fromTurn} 或 {fixed, fromTurn}

只加这一个字段，其它内容原样保留；幂等，可重复跑。
"""

from __future__ import annotations

import json
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCEN_DIR = ROOT / "data" / "works" / "ins"
SRC = Path(r"E:\Project_SCS\It_Never_Snows\数据库\单位\units_ammo.json")

# 5.5 的 "Airborne: 9" 只有一个空降编成在场（1 空降师：1/4 伞兵旅、1 空降旅、
# 滑翔机飞行员团），所以整笔落在 1ABN 池。
TOTAL_POOL_OVERRIDE = {
    "5.5": "AMMO-1ABN",
}


def german_per_turn(g: dict):
    if g.get("ammo") == "unlimited":
        return None
    sched = g.get("per_turn_schedule")
    if isinstance(sched, dict):
        return OrderedDict(fixed=int(sched.get("points_per_turn", 0)),
                           fromTurn=int(sched.get("from_turn", 1)))
    per = str(g.get("per_turn", ""))
    if per.startswith("APP3"):
        # 1.1 的德军回合序列与 1.8b 都没有「从第 2 回合起」：剧本给的起始点数
        # 是开局库存，第 1 回合补给阶段照样掷 APP3（5.9–5.12 也明写 at start + roll）。
        out = OrderedDict(table="APP3", fromTurn=1)
        if "3" in per.split("APP3")[-1]:
            out["divisor"] = 3
        return out
    return None


def build(no: str, structured: dict) -> OrderedDict:
    allied = structured.get("allied", {})
    airborne = allied.get("airborne", {}) or {}
    model = str(allied.get("model", ""))
    ammo = OrderedDict()
    ammo["alliedModel"] = model
    ammo["airborneStartPerDivision"] = airborne.get("start_per_division")
    ammo["airborneStartTotal"] = airborne.get("start_total")
    ammo["airborneStartTotalPool"] = TOTAL_POOL_OVERRIDE.get(no) \
        if airborne.get("start_total") is not None else None
    ammo["airborneUnlimited"] = airborne.get("ammo") == "unlimited"
    ammo["perYellowUnitLanded"] = airborne.get("per_yellow_unit_landed")
    resupply = str(airborne.get("resupply", "")) + str(allied.get("pool", {}).get("resupply", ""))
    ammo["airdropAmmoAllowed"] = not ("不用弹药空投" in resupply
                                      or "not used" in resupply)
    pool = allied.get("pool", {}) or {}
    ammo["alliedStart"] = pool.get("start")
    per_turn = pool.get("per_turn")
    ammo["alliedPerTurn"] = OrderedDict(fixed=int(per_turn), fromTurn=2) \
        if isinstance(per_turn, int) else None
    ammo["xxxUnlimited"] = str((allied.get("xxx_corps", {}) or {}).get("ammo", "")) == "unlimited"

    g = structured.get("german", {})
    start = g.get("start")
    ammo["germanStart"] = -1 if g.get("ammo") == "unlimited" else start
    ammo["germanPerTurn"] = german_per_turn(g)
    return ammo


def main() -> None:
    src = json.loads(SRC.read_text(encoding="utf-8"))
    stocks = {s["no"]: s["structured"] for s in src["scenario_stocks"]}
    changed = 0
    for no, structured in stocks.items():
        path = SCEN_DIR / ("scenario_" + no.replace(".", "_") + ".json")
        if not path.exists():
            print("missing", path.name)
            continue
        raw = path.read_text(encoding="utf-8")
        data = json.loads(raw, object_pairs_hook=OrderedDict)
        ammo = build(no, structured)
        out = OrderedDict()
        for k, v in data.items():
            if k == "ammo":
                continue
            out[k] = v
            if k == "artilleryPoints":
                out["ammo"] = ammo
        if "ammo" not in out:
            out["ammo"] = ammo
        text = json.dumps(out, ensure_ascii=False, indent=1) + "\n"
        if text != raw:
            path.write_text(text, encoding="utf-8", newline="\n")
            changed += 1
        print(no, json.dumps(ammo, ensure_ascii=False))
    print("改写剧本", changed, "本")


if __name__ == "__main__":
    main()
