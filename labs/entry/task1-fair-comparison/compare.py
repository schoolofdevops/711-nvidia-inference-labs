"""Print one run card as a table: every block each engine ran, which blocks were
discarded, and the engine-to-engine ratio of the blocks the run reports.

    uv run --no-project python compare.py run-a.json
"""
import json
import sys

card = json.load(open(sys.argv[1]))
discarded = set(card["blocks_discarded_before_reporting"])
print(f'{card["run"]}: reports {card["reported_blocks"]}; blocks discarded: {sorted(discarded) or "none"}')
print(f'{"engine":<14}{"block":>6}{"ttft_p50_ms":>13}{"itl_p50_ms":>12}{"errors":>8}  note')
reported = {}
for eng in card["engines"]:
    for b in eng["blocks"]:
        note = "discarded" if b["block"] in discarded else ""
        print(f'{eng["name"]:<14}{b["block"]:>6}{b["ttft_ms_median"]:>13}{b["itl_ms_median"]:>12}{b["errors"]:>8}  {note}')
        if b["block"] not in discarded:
            reported.setdefault(eng["name"], []).append(b)
names = list(reported)
if len(names) == 2:
    a = reported[names[0]][-1]["ttft_ms_median"]
    b = reported[names[1]][-1]["ttft_ms_median"]
    print(f"ttft ratio {names[1]} / {names[0]} (last reported block of each): {b / a:.2f}")
