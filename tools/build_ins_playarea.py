"""把剧本的 Playing Area 写进 data/works/ins/scenario_*.json 的 playAreaSheets。

来源是 `It_Never_Snows/文档/INS_Additional_Scenarios.pdf`（It Continues to Snow）原文：

  5.9  Playing Area: Map A north of 34.xx inclusive
  5.10 Maps A and B south of 42.xx inclusive, Maps C and D north of 48.xx inclusive.
       On Maps A and C east of xx.17 inclusive
       (四角 A42.17, B42.00, C48.17, D48.00)
  5.11 Map E north of 36.xx inclusive, Maps C and D south of 31.xx inclusive,
       and Map D west of xx.18 inclusive
       (四角 C31.35, D31.18, E36.00, E36.35)
  5.12 Map E

  5.5  Playing Area: A42.xx, A51.xx, Axx.08, Axx.18, inclusive
  5.6  Playing Area: Axx.15, Axx.03, A46.xx, A54.xx, inclusive
  5.7  Playing Area: Axx.10, A & B 36.xx, A & B17.xx, Bxx.30, inclusive
  5.8  Playing Area: C1.xx, C40.xx, Cxx.01, Cxx.35, inclusive
  5.1–5.4 是全图战役（whole campaign），没有 Playing Area 限制。

地图是横向印的（贴图里北朝右）：hex id 第一段（hexrow）增大朝北、第二段（row）增大朝西，
所以 north = hexrow 增、south = hexrow 减、west = row 增、east = row 减（row 0 是靠东那一侧）。
5.12 的「Off the South edge of Map E ("0" hexrow, any hex)」印证 hexrow 0 在南缘；
5.10 的德军初设 A26.05 / A24.01 / C58.04 都在 row 5 以内，也印证 east 是 row 减小一侧。

只写 playAreaSheets / polderNoMoveFromTurn / airDropEdgeRecovery 三个剧本级字段，
不动其它键；幂等，可重复跑。

另外两条剧本原文（同在 Additional Scenarios）也在这里落地：

  5.11 / 5.12  On the first turn, Allied airborne units landing on Polder terrain can
               ignore the restriction on movement when they land (2.1e). Subsequent
               turns this rule is in effect.
               → polderNoMoveFromTurn = 2（从第 2 回合起才限制；默认 1 = 一直限制）
  5.12         If any of the Air Dropped units land off map, place the unit(s) in the
               hex on the map edge closest to where they “fell off”.
               → airDropEdgeRecovery = true
"""

from __future__ import annotations

import json
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data" / "works" / "ins"

BIG = 99  # 不设限
E_SHEETS = ("E_Top", "E_Bot")

# sheet -> {"hexrow": [lo, hi], "row": [lo, hi]}
# 5.10 四角 A42.17 / B42.00 / C48.17 / D48.00：A、C 只取东侧 row 1..17，
# B、D 全幅（row 0 就是靠东那一侧，所以角点写 00）。
# 5.11 「Map D west of xx.18」= D 图 row 18..35。
PLAY_AREA = {
    "5.9": {"A": {"hexrow": [34, BIG], "row": [0, BIG]}},
    "5.10": {
        "A": {"hexrow": [1, 42], "row": [1, 17]},
        "B": {"hexrow": [1, 42], "row": [0, BIG]},
        "C": {"hexrow": [48, BIG], "row": [1, 17]},
        "D": {"hexrow": [48, BIG], "row": [0, BIG]},
    },
    "5.11": {
        "E_Top": {"hexrow": [36, BIG], "row": [0, BIG]},
        "E_Bot": {"hexrow": [36, BIG], "row": [0, BIG]},
        "C": {"hexrow": [1, 31], "row": [0, BIG]},
        "D": {"hexrow": [1, 31], "row": [18, BIG]},
    },
    "5.12": {
        "E_Top": {"hexrow": [1, BIG], "row": [0, BIG]},
        "E_Bot": {"hexrow": [1, BIG], "row": [0, BIG]},
    },
    # 5.5–5.8 是战役本体的前四个分战役，Playing Area 写在主规则书 5.x 条目里，
    # 一直是矩形四边，没有「取哪一侧」的歧义，只有 5.7 的 Bxx.30 要看 B 图的
    # 接缝在哪一侧：A.30.1 的邻格是 B.31.35 / B.30.34，说明 A 图 row 1 接 B 图
    # row 35，即 B 图接缝侧是 row 35、B row 0 在远端的东口，
    # 所以「Bxx.30」= B 图 row 30..35（靠 A 的窄条），不是 0..30。
    # 初设交叉验证：5.5 全部 A44–A47/row13–15；5.6 全在 A47–A49/row5–8；
    # 5.7 全在 A20–A34/row1–8，都在下面的框里。
    "5.5": {"A": {"hexrow": [42, 51], "row": [8, 18]}},
    "5.6": {"A": {"hexrow": [46, 54], "row": [3, 15]}},
    "5.7": {
        "A": {"hexrow": [17, 36], "row": [1, 10]},
        "B": {"hexrow": [17, 36], "row": [30, 35]},
    },
    "5.8": {"C": {"hexrow": [1, 40], "row": [1, 35]}},
}

# 剧本级例外（见文件头）：sid -> (polderNoMoveFromTurn, airDropEdgeRecovery)
SCENARIO_OVERRIDES = {
    "5.11": (2, False),
    "5.12": (2, True),
}


def scenario_file(sid: str) -> Path:
    return DATA / f"scenario_{sid.replace('.', '_')}.json"


def main() -> None:
    hexes = json.loads((DATA / "map.json").read_text(encoding="utf-8"))["hexes"]

    for idx in range(1, 13):
        sid = f"5.{idx}"
        path = scenario_file(sid)
        if not path.exists():
            print(f"skip {sid}: no file")
            continue
        raw = path.read_text(encoding="utf-8")
        data = json.loads(raw, object_pairs_hook=OrderedDict)
        if sid in PLAY_AREA:
            data["playAreaSheets"] = PLAY_AREA[sid]
        else:
            data.pop("playAreaSheets", None)
        if sid in SCENARIO_OVERRIDES:
            polder_turn, edge = SCENARIO_OVERRIDES[sid]
            data["polderNoMoveFromTurn"] = polder_turn
            if edge:
                data["airDropEdgeRecovery"] = True
            else:
                data.pop("airDropEdgeRecovery", None)
        else:
            data.pop("polderNoMoveFromTurn", None)
            data.pop("airDropEdgeRecovery", None)
        out = json.dumps(data, ensure_ascii=False, indent=1) + "\n"
        if out != raw:
            path.write_text(out, encoding="utf-8", newline="\n")

    # 覆盖格数校验：按 sheet 计数，和四角口径对得上再交付。
    for sid, sheets in PLAY_AREA.items():
        total = 0
        per = []
        for sheet, box in sheets.items():
            n = 0
            for hx in hexes:
                p = hx.split(".")
                if p[0] != sheet or len(p) < 3:
                    continue
                hr, r = int(p[1]), int(p[2])
                if box["hexrow"][0] <= hr <= box["hexrow"][1] and box["row"][0] <= r <= box["row"][1]:
                    n += 1
            per.append(f"{sheet}={n}")
            total += n
        print(f"{sid}: {total} 格  ({', '.join(per)})")


if __name__ == "__main__":
    main()
