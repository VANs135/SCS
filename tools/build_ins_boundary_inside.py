# -*- coding: utf-8 -*-
"""生成 data/works/ins/boundary_inside.json —— INS 2.2 XXX Corps 边界（界内格集）。

来源只有一个：map.json 里 `hex.border == "military"` 的格。那些格是地图编辑器
按「格内缩 8px 亮红 >=150px、且落在 >=6 格连通链上」判出来的军分界（亮红点划线
RGB 189,28,39，线旁印有 "XXX Corps Boundary"），与荷兰/德国国境线无关——国境线
是 `hexsides` 里的 `border` 边。

规则原文（INS-2.2）：
    The boundary's interior is between the marked lines (inclusive of the line's
    hexes)... The boundary lines end at the Maas. All hexes north of the Maas are
    "within" the XXX Corps Boundary.

所以：
1. `military` 格按六角邻接分成连通链，丢掉长度 1 的孤立格（印刷文字/杂红）；
2. 长链之间若只差 1–2 格（点划线断口），用共享邻格把断口补回；
3. 两条链各自排序（从西端走到马斯河端），只确定线格集，不再用两线
   端点直连线闭合（会把马斯河南岸桥头格切掉）；
4. 从 Entry Area A 沿格邻接洪泛：marked line 格是边界不可穿越，马斯河以北由
   river_regions.json 的 north_of_maas 另行判界内；洪泛结果并入线格；
5. 马斯河以北不写进本文件——那边由 river_regions.json 的 north_of_maas 提供，
   避免两份数据打架。

跑法：py -3 tools\build_ins_boundary_inside.py
输出与提交内容逐字一致。
"""
import json
import math
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAP = ROOT / "data" / "works" / "ins" / "map.json"
RIVER_REGIONS = ROOT / "data" / "works" / "ins" / "river_regions.json"
OUT = ROOT / "data" / "works" / "ins" / "boundary_inside.json"

data = json.loads(MAP.read_text(encoding="utf-8"))
raw = data["hexes"]
hexes = raw if isinstance(raw, dict) else {h["id"]: h for h in raw}
river_regions = json.loads(RIVER_REGIONS.read_text(encoding="utf-8"))
north_maas = set(river_regions.get("north_of_maas", []))


def neighbours(k):
    v = hexes[k].get("nb") or []
    if isinstance(v, dict):
        v = list(v.values())
    return [x for x in v if x]


military = {k for k, h in hexes.items() if h.get("border") == "military"}

# 1. 连通链
seen, chains = set(), []
for start in military:
    if start in seen:
        continue
    q, comp = deque([start]), {start}
    seen.add(start)
    while q:
        cur = q.popleft()
        for k in neighbours(cur):
            if k in military and k not in seen:
                seen.add(k)
                comp.add(k)
                q.append(k)
    chains.append(comp)
chains.sort(key=len, reverse=True)
chains = [c for c in chains if len(c) >= 6]
noise = sorted(set(military) - set().union(*chains)) if chains else sorted(military)


def chain_ends(c):
    return [k for k in c if sum(1 for x in neighbours(k) if x in c) <= 1]


def order_chain(c):
    """从最靠西（cx 最小）的端点沿邻接把链走成有序点列。"""
    ends = chain_ends(c)
    start = min(ends, key=lambda k: hexes[k]["cx"]) if ends else min(c, key=lambda k: hexes[k]["cx"])
    path, prev = [start], None
    cur = start
    while True:
        nxt = [x for x in neighbours(cur) if x in c and x != prev and x not in path]
        if not nxt:
            break
        prev, cur = cur, nxt[0]
        path.append(cur)
    return path


# 2. 断口：两条链的端点若共用一个空邻格，说明点划线在这里断了一格
paths = [order_chain(c) for c in chains]
gaps = set()
for i in range(len(paths)):
    for j in range(i + 1, len(paths)):
        for a in chain_ends(chains[i]):
            for b in chain_ends(chains[j]):
                for common in set(neighbours(a)) & set(neighbours(b)):
                    if common in hexes and common not in military:
                        gaps.add(common)

# 断口相邻的链合并（110 格 + 13 格在 D.45 处本来就是同一条线）
merged = [list(p) for p in paths]
for i in range(len(merged)):
    for j in range(len(merged)):
        if i >= j:
            continue
        if not merged[i] or not merged[j]:
            continue
        ea, eb = merged[i][-1], merged[j][0]
        if hexes[ea]["cx"] == hexes[eb]["cx"] or math.dist(
                (hexes[ea]["cx"], hexes[ea]["cy"]), (hexes[eb]["cx"], hexes[eb]["cy"])) <= 300:
            merged[i] = merged[i] + merged[j]
            merged[j] = []
merged = [p for p in merged if p]
merged.sort(key=len, reverse=True)

line_a, line_b = merged[0], merged[1]
lines = sorted(set(line_a) | set(line_b) | gaps)
line_set = set(lines)

# 4. 从 Entry Area A 沿格邻接洪泛。marked line 格是边界，不能穿过；
#    马斯河以北由 river_regions.json 单独算界内，不重复塞进 corridor。
#    这样马斯河南岸一直到河边的桥头格（如 Grave 桥 C.59.6）不会被
#    两线端点的直线弦切掉。
start = "E_Bot.1.13"
inside = {start}
stack = [start]
while stack:
    cur = stack.pop()
    for nb in neighbours(cur):
        if nb in line_set or nb in north_maas or nb in inside:
            continue
        if not hexes[nb].get("on_map"):
            continue
        inside.add(nb)
        stack.append(nb)
corridor = sorted(inside | line_set)
assert "E_Bot.1.13" in corridor, "Entry Area A 必须在界内"

payload = {
    "workId": "it-never-snows",
    "clause": "2.2",
    "title": "The XXX Corps Boundary",
    "method": "map.json hex.border=='military'（亮红点划线 189,28,39）→ 两条连通链 → 从 Entry Area A 穿过线格洪泛 → 走廊 corridor；线格并入",
    "source": "data/works/ins/map.json · border=military",
    "endpoints": {
        "line_a": [line_a[0], line_a[-1]],
        "line_b": [line_b[0], line_b[-1]],
    },
    "gap_filled": sorted(gaps),
    "dropped_noise": noise,
    "counts": {
        "line_a": len(line_a),
        "line_b": len(line_b),
        "lines": len(lines),
        "corridor": len(corridor),
    },
    "note": "马斯河以北全部算界内，由 river_regions.json 的 north_of_maas 提供，不重复写在这里。",
    "lines": lines,
    "corridor": corridor,
}

OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print("wrote", OUT, payload["counts"])
