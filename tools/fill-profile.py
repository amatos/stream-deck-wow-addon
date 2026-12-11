#!/usr/bin/env python3 -I
"""Fills a Stream Deck XL profile with WoW Slot keys across two pages.

Layout (8 x 4 keys per page): page 1 holds bar 2 buttons 1-12 then bar 3
buttons 1-12, page 2 holds bar 4 then bar 5, in reading order across rows 1-3.
On both pages the two bottom-right keys are Previous Page and Next Page; the
rest of row 4 is left as is. WoW Slot keys from an earlier run are removed.

Uses the profile's first two pages, adding a page if it has only one.

Usage: python3 -I tools/fill-profile.py <path to *.sdProfile>
Quit the Stream Deck app first; it rewrites profiles while running.
"""
import json
import pathlib
import sys
import uuid

PLUGIN = {"Name": "WoW Bars", "UUID": "cc.matos.streamdeck.wowbars", "Version": "0.1.0.0"}
ACTION_UUID = "cc.matos.streamdeck.wowbars.slot"
COLUMNS = 8
PAGES = [(2, 3), (4, 5)]
NAV = {"6,3": ("Previous Page", "com.elgato.streamdeck.page.previous"),
       "7,3": ("Next Page", "com.elgato.streamdeck.page.next")}


def action(name: str, action_uuid: str, settings: dict, plugin: dict | None = None) -> dict:
    a = {
        "ActionID": str(uuid.uuid4()),
        "LinkedTitle": True,
        "Name": name,
        "Resources": None,
        "Settings": settings,
        "State": 0,
        "States": [{"ShowTitle": False}] if plugin else [{}],
        "UUID": action_uuid,
    }
    if plugin:
        a["Plugin"] = plugin
    return a


def slot(bar: int, button: int) -> dict:
    return action("WoW Slot", ACTION_UUID, {"bar": str(bar), "button": str(button)}, PLUGIN)


def fill(page_manifest: pathlib.Path, bars: tuple[int, int]) -> None:
    if page_manifest.exists():
        m = json.loads(page_manifest.read_text())
    else:
        page_manifest.parent.mkdir(parents=True)
        m = {"Controllers": [{"Type": "Keypad"}], "Icon": "", "Name": ""}
    keypad = next(c for c in m["Controllers"] if c["Type"] == "Keypad")
    actions = {k: v for k, v in (keypad.get("Actions") or {}).items() if v.get("UUID") != ACTION_UUID}
    layout = [(bar, b) for bar in bars for b in range(1, 13)]
    for i, (bar, button) in enumerate(layout):
        actions[f"{i % COLUMNS},{i // COLUMNS}"] = slot(bar, button)
    for key, (name, nav_uuid) in NAV.items():
        actions[key] = action(name, nav_uuid, {})
    keypad["Actions"] = actions
    page_manifest.write_text(json.dumps(m, separators=(",", ":")))
    print(f"Wrote bars {bars[0]} and {bars[1]} to {page_manifest}")


def main() -> None:
    profile = pathlib.Path(sys.argv[1])
    top_manifest = profile / "manifest.json"
    top = json.loads(top_manifest.read_text())
    pages = top["Pages"]["Pages"]
    while len(pages) < len(PAGES):
        pages.append(str(uuid.uuid4()))
    top_manifest.write_text(json.dumps(top, separators=(",", ":")))
    for page, bars in zip(pages, PAGES):
        fill(profile / "Profiles" / page.upper() / "manifest.json", bars)


if __name__ == "__main__":
    main()
