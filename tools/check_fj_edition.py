"""Read-only check of the 5-08 game-specific rules against the local 2001 printing.

Requires PyMuPDF. Does not read editable terrain or require the editor to run.
"""
from collections import Counter
import hashlib
import json
from pathlib import Path
import re

import fitz

ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / "data/works/fj"
MATERIALS = ROOT.parent / "Fallschirmjäger"
RULES = "6e292751d3f210d693b3e795956e9d68e3a491014e5312867b959bbb155f67f5"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(name):
    return json.loads((GAME / f"{name}.json").read_bytes())


def check_combat(page):
    table = read("crt")
    tokens = iter(page.split("Two Dice", 1)[1].split("Notes:", 1)[0].split())
    odds = [next(tokens) for _ in range(7)]
    require(table["columns"] == ["die", *odds], "CRT columns")
    rows = []
    for label in tokens:
        results = {col: next(tokens) for col in odds}
        require(next(tokens) == label, f"CRT row {label}")
        bounds = [int(v) for v in label.split("-")]
        rows.extend({"die": die, **results} for die in range(bounds[0], bounds[-1] + 1))
    require(len(rows) == 13 and rows == table["rows"], "CRT differs from page 16")
    print(f"PASS p.16: {len(rows) * len(odds)} combat results")


def check_setups(pages):
    # Strip page headers before counting lists split across two pages.
    clean = "\n".join("\n".join(text.splitlines()[2:]) for text in pages)
    setups = re.findall(r"Dutch Information\s+Set Up:(.*?)Allied Reinforcements", clean, re.S)
    require(len(setups) == 3, "Expected three printed set-ups")
    for index, setup in enumerate(setups, 1):
        scenario = read(f"scenario_5_{index}")
        require(scenario["source"]["rules_sha256"] == RULES, scenario["scenarioId"])
        units = Counter()
        for hx, line in re.findall(r"(?ms)^(\d+\.\d\d): (.*?)(?=^\d+\.\d\d:|\Z)", setup):
            # Commas within a formation reference do not separate counters.
            for item in re.sub(r"\([^()]*\)", "", line).split(","):
                copies = re.match(r"\s*(\d+)x\s+", item)
                units[hx] += int(copies[1]) if copies else 1
        loaded = Counter(row["hex"] for row in scenario["units"])
        require(units == loaded, f"5.{index} missing {units-loaded}, extra {loaded-units}")
        print(f"PASS 5.{index}: {len(units)} printed locations, {sum(units.values())} counters")


def check_victory(page):
    # Compare printed scores. No map edges or paths are generated from the text.
    printed = Counter()
    for path, points in re.findall(r"(?:Bridge[s]?|Airfield) \(([\d. to]+)\)\s+(\d+) VP", page):
        printed[tuple(path.split(" to "))] += int(points)
    game = Counter()
    for site in read("victory")["locations"].values():
        game[tuple(site["hexes"])] += site["vp"]
    require(printed and printed == game, f"§4.0b score differences: {printed-game}, {game-printed}")
    print(f"PASS p.9: {len(game)} distinct scoring locations, {sum(game.values())} VP")


def main():
    edition = read("work")["rulesEdition"]
    require(edition["game"] == "5-08" and edition["year"] == 2001, "Expected 5-08 (2001)")
    folder = MATERIALS / "文档"
    rulebook = folder / edition["rulebook"]
    require(hashlib.sha256(rulebook.read_bytes()).hexdigest() == edition["rules_sha256"] == RULES,
            "Unexpected game-specific rulebook")
    for name in ("crt", "tec"):
        require(read(name)["meta"]["rules_sha256"] == RULES, f"Mixed editions in {name}")
    with fitz.open(folder / edition["errata"]) as errata:
        require("5-08" in errata[0].get_text(), "Mismatched errata")
    with fitz.open(rulebook) as pdf:
        check_combat(pdf[15].get_text())
        check_setups([pdf[i].get_text() for i in range(9, 12)])
        check_victory(pdf[8].get_text())


if __name__ == "__main__":
    main()
