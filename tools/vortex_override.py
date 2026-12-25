"""Add Vortex's install instructions to one of our Remake zips. Writes a new zip; the input is not changed.

Usage: python vortex_override.py <release zip> <new zip>

Vortex's Remake extension deploys mods to End/Content/Paks/~mods and, for a zip with a pak, keeps only the pak's folder.
vortex_override_instructions.json at the zip's root (Vortex 1.14.0 and later) lists every file with its place in the game
folder, and sets the mod type "dinput", which deploys to the game folder instead of ~mods.
https://github.com/Nexus-Mods/Vortex/wiki/File-Based-Override-Instructions
Sources and destinations use backslashes: Vortex matches them against Windows paths as text.
"""
import json
import re
import sys
import zipfile
from pathlib import Path

NAME = "vortex_override_instructions.json"


def instructions(files):
    """files: the zip's paths with forward slashes. Loose readme and licence files go into the mod's own folder."""
    folder = next((m.group(1) for f in files for m in [re.match(r"(End/Binaries/Win64/ue4ss/Mods/[^/]+)/", f)] if m), None)
    out = []
    for f in files:
        if f.endswith("/") or f == NAME:
            continue
        to = f
        if not f.startswith("End/"):
            if folder is None:
                raise SystemExit("no mod folder for the loose file " + f)
            to = "%s/%s" % (folder, f)
        out.append({"type": "copy", "source": f.replace("/", "\\"), "destination": to.replace("/", "\\")})
    out.append({"type": "setmodtype", "value": "dinput"})
    return json.dumps(out, indent=2) + "\n"


if __name__ == "__main__":
    source, target = map(Path, sys.argv[1:])
    if target.exists():
        raise SystemExit("there already: %s" % target)
    with zipfile.ZipFile(source) as a, zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as b:
        for i in a.infolist():
            if i.filename != NAME:
                b.writestr(i, a.read(i), zipfile.ZIP_DEFLATED)
        b.writestr(NAME, instructions(a.namelist()))
    print(target)
