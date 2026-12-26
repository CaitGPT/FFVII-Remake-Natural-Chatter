"""Build ue4ss/NaturalChatter/Scripts/lines.lua: passer-by lines the game starts without a distance rule.

Usage: python tools/build_lines.py <folder with the tables as JSON>

The game gives a passer-by's line its short distance when the action that starts it names a distance rule
(EventPriorityDeclineID). Some background lines name none and are heard at any distance. This lists them: type 1 actions
of the background talk classes, without a rule or outside the usual one (eclTypeFreeTalkLog), spoken by a passer-by, guard
or employee; never by a named character. The mod leaves a line alone that turns out to have the game's fade. The input is made from your own copy of the game's Field/*/Action and PlannerEvent
tables: <area>.json = {"actions": [[name, exclusion, first event]], "events": {name: [talker, sound, next, [others]]}},
actions with a rule in the usual class left out. No game file is in this repository; the output holds line names and nothing else.
"""
import json
import pathlib
import re
import sys

OUT = pathlib.Path(__file__).resolve().parent.parent / "ue4ss" / "NaturalChatter" / "Scripts" / "lines.lua"
CLASSES = ("eclTypeFreeTalkLog", "eclTypePlanLiveLog", "eclTypeFreeTalk")
TALKER = re.compile(r"(npc_)?mob|s6_mob|vigilante_|npc_refuge|security(kouhai|senpai|shinjin)|npc_keibi|npc_20_off_|"
                    r"\d+f_\w*employees|npc_210_stranger|cop\d", re.I)


def lines(area):
    events = area["events"]
    found = set()
    for _, exclusion, first in area["actions"]:
        if exclusion not in CLASSES:
            continue
        todo, seen = [first], set()
        while todo:
            name = todo.pop()
            if name in seen or name not in events:
                continue
            seen.add(name)
            talker, sound, following, others = events[name]
            if sound and TALKER.match(talker):
                found.add(sound.lower())
            todo += [following] + others
    return found


def main():
    found = set()
    for path in sorted(pathlib.Path(sys.argv[1]).glob("*.json")):
        here = lines(json.loads(path.read_text(encoding="utf-8")))
        print(path.stem, len(here))
        found |= here
    text = ("-- Made by tools/build_lines.py: passer-by lines the game starts without a distance rule. Names only.\n"
            "local lines = {}\nfor name in ([[\n" + "\n".join(sorted(found)) + "\n]]):gmatch(\"%S+\") do lines[name] = true end\n"
            "return lines\n")
    OUT.write_text(text, encoding="utf-8", newline="\n")
    print(len(found), "lines")


if __name__ == "__main__":
    main()
