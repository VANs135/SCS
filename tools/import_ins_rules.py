#!/usr/bin/env python3
"""Import the It Never Snows v1.1 special rules into the SCS project.

Scope is deliberately narrow:
  - rule chapters 1.0-4.0
  - rule appendices APP3-APP6 and APP8-APP11
  - errata

Not imported here:
  - 5.x scenarios (scenario data)
  - APP1/APP2 order of arrival (unit data)
  - APP7 abbreviations (reference only)
  - units, map, counters, scenarios

The source database is read-only. Output is self-contained under
data/works/ins so the game never reads E:\\Project_SCS at runtime.
"""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path(r"E:\Project_SCS\It_Never_Snows\数据库")
RULES_SRC = SOURCE / "专规" / "INS_v1.1.json"
ERRATA_SRC = SOURCE / "专规" / "INS_Errata.json"
OUT_DIR = ROOT / "data" / "works" / "ins"

INCLUDE_PREFIXES = ("INS-1.", "INS-2.", "INS-3.", "INS-4.")
INCLUDE_APPENDIX = {
    "INS-APP3",  # German artillery ammunition
    "INS-APP4",  # air drop scatter
    "INS-APP5",  # air drop / glider points
    "INS-APP6",  # air drop losses
    "INS-APP8",  # combat table
    "INS-APP9",  # terrain effects
    "INS-APP10", # artillery DG roll
    "INS-APP11", # kill roll
}


def read_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8-sig") as fh:
        return json.load(fh)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def keep_clause(clause: dict) -> bool:
    cid = str(clause.get("id", ""))
    return cid.startswith(INCLUDE_PREFIXES) or cid in INCLUDE_APPENDIX


def main() -> None:
    src = read_json(RULES_SRC)
    errata = read_json(ERRATA_SRC) if ERRATA_SRC.exists() else {"items": []}

    clauses = []
    for clause in src.get("clauses", []):
        if not keep_clause(clause):
            continue
        clauses.append({
            "id": clause.get("id", ""),
            "no": clause.get("no", ""),
            "kind": clause.get("kind", "rule"),
            "level": clause.get("level", 1),
            "parent": clause.get("parent"),
            "chapter": clause.get("chapter", ""),
            "title": clause.get("title", ""),
            "title_en": clause.get("title_en", ""),
            "page_first": clause.get("page_first", 0),
            "page_last": clause.get("page_last", 0),
            "text": clause.get("text", ""),
            "paragraphs": clause.get("paragraphs", []),
            "cross_refs": clause.get("cross_refs", []),
        })

    meta = dict(src.get("meta", {}))
    meta["source_sha256"] = sha256(RULES_SRC)
    meta["source_clause_count"] = int(meta.get("clause_count", len(src.get("clauses", []))))
    meta["clause_count"] = len(clauses)
    meta["errata_count"] = len(errata.get("items", []))
    meta["import_scope"] = (
        "专规 1.0-4.0 与规则附录 APP3-APP6、APP8-APP11；"
        "不含 5.x 剧本、APP1/APP2 到场表、APP7 缩写，也不含单位/地图/剧本数据"
    )

    out = {
        "schemaVersion": 1,
        "workId": "it-never-snows",
        "meta": meta,
        "scope": meta["import_scope"],
        "clauses": clauses,
        "errata": errata.get("items", []),
    }

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    with (OUT_DIR / "rules.json").open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(out, fh, ensure_ascii=False, indent=1)
        fh.write("\n")

    print(f"wrote {OUT_DIR / 'rules.json'}")
    print(f"clauses={len(clauses)} errata={len(out['errata'])}")


if __name__ == "__main__":
    main()
