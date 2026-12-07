"""INS 2.4 + 5.5 Errata G2：把黄鸭逐面记账（effective）写进工程单位库。

源：E:\\Project_SCS\\It_Never_Snows\\数据库\\单位\\units_dukw_faces.json
目标：data/works/ins/units.json，写 dukw_front / dukw_back 两个布尔。
幂等：只写这两个键，不动 dukw_capable（正面判定，供旧逻辑回落）。
"""
import json
from pathlib import Path

SRC = Path(r"E:\Project_SCS\It_Never_Snows\数据库\单位\units_dukw_faces.json")
DST = Path(r"E:\Project_SCS\SCS\data\works\ins\units.json")

faces = json.load(open(SRC, encoding="utf-8"))["units"]
doc = json.load(open(DST, encoding="utf-8"))
by_id = {u["id"]: u for u in doc["units"]}

updated = 0
missing = []
for f in faces:
    u = by_id.get(f["id"])
    if u is None:
        missing.append(f["id"])
        continue
    front = bool(f["front"]["dukw_symbol"]["effective"])
    back = bool(f["back"]["dukw_symbol"]["effective"])
    if u.get("dukw_front") != front or u.get("dukw_back") != back:
        updated += 1
    u["dukw_front"] = front
    u["dukw_back"] = back

print("faces", len(faces), "written", updated, "missing", missing)
print("front_true", sum(1 for u in doc["units"] if u.get("dukw_front")),
      "back_true", sum(1 for u in doc["units"] if u.get("dukw_back")))

if not missing:
    with open(DST, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(doc, fh, ensure_ascii=False, indent=1)
        fh.write("\n")
    print("saved", DST)
