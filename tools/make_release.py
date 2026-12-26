"""Build the release zip, laid out to extract into the game folder. Prints its hash and contents.

Usage: python tools/make_release.py <version> <NaturalChatter_P.pak> <README for the zip> <out folder>
"""
import hashlib
import sys
import zipfile
from pathlib import Path

import vortex_override

NAME = "NaturalChatter"


def main():
    version, pak, readme, out = sys.argv[1:]
    repo = Path(__file__).resolve().parent.parent
    mod = repo / "ue4ss" / NAME
    settings = (mod / "Scripts" / "default_ini.lua").read_text(encoding="utf-8")
    for line in ("enabled = 1", "range_m = 10", "crowd_range_m = 4", "probe = 0", "log = 0", "cost = 0"):
        if line not in settings.split("\n"):
            raise SystemExit("default_ini.lua is not the players' version: no line " + repr(line))
    for name in ("settings.txt", "NaturalChatter.ini"):   # an update would replace the player's
        if (mod / name).exists():
            raise SystemExit("must not be in the download: %s" % (mod / name))
    files = [(Path(pak), "End/Content/Paks/~mods/%s_P.pak" % NAME)]
    scripts = sorted("Scripts/" + path.name for path in (mod / "Scripts").glob("*.lua"))
    for name in ["enabled.txt", "reFramework.json"] + scripts:
        files.append((mod / name, "End/Binaries/Win64/ue4ss/Mods/%s/%s" % (NAME, name)))
    files += [(Path(readme), "README-%s.txt" % NAME), (repo / "LICENSE", "LICENSE-%s.txt" % NAME),
              (repo / "CHANGELOG.md", "CHANGELOG-%s.md" % NAME)]
    target = Path(out) / ("%s-Remake-v%s.zip" % (NAME, version))
    if target.exists():
        raise SystemExit("there already: %s" % target)
    target.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
        for source, path in files:
            z.write(source, path)
        z.writestr(vortex_override.NAME, vortex_override.instructions([path for _, path in files]))
    print(target, target.stat().st_size, hashlib.sha256(target.read_bytes()).hexdigest())
    with zipfile.ZipFile(target) as z:
        for i in z.infolist():
            print("%8d  %s" % (i.file_size, i.filename))


if __name__ == "__main__":
    main()
