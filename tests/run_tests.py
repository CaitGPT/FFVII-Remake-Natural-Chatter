"""Offline tests: the logic, main.lua against a mock game, and the pak builder. Run: python tests/run_tests.py"""
import hashlib
import pathlib
import shutil
import struct
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "ue4ss" / "NaturalChatter"
sys.path.insert(0, str(ROOT / "tools"))
import build_pak  # noqa: E402


def runtime(mod=MOD):
    from lupa import LuaRuntime
    rt = LuaRuntime(unpack_returned_tuples=True)
    rt.execute(f'package.path = [[{(mod / "Scripts").as_posix()}/?.lua;]] .. package.path')
    return rt


class Logic(unittest.TestCase):
    def setUp(self):
        self.L = runtime().eval('(require("logic"))')

    def test_shipped_settings(self):
        s = self.L.parse_settings((MOD / "settings.txt").read_text(encoding="utf-8"))
        self.assertEqual((s.enabled, s.listener_on_player, s.probe, s.log, s.cost), (True, True, False, False, False))
        self.assertEqual(tuple(self.L.asset_range(s)), (200, 800))
        self.assertEqual(tuple(self.L.crowd_range(s)), (80, 320))

    def test_ranges(self):
        p = self.L.parse_settings
        self.assertEqual(tuple(self.L.asset_range(p("range_m = 0\n"))), (-1, -1))
        self.assertEqual(tuple(self.L.asset_range(p("range_m = 15\nasset_inner_cm = 100\n"))), (100, 1200))
        self.assertEqual(p("range_m = 400\n").range_m, 50)
        self.assertEqual(tuple(self.L.crowd_range(p("crowd_range_m = 0\n"))), (-1, -1))
        self.assertEqual(tuple(self.L.crowd_range(p("crowd_range_m = -3\n"))), (1, 1))

    def test_range_key(self):
        self.assertEqual(self.L.next_range("7.5 10 12.5 15 0", 0), 7.5)
        self.assertEqual(self.L.set_range_in_text("# a\nrange_m = 10\nx = 1\n", 12.5), "# a\nrange_m = 12.5\nx = 1\n")

    def test_centre_in_both_spellings(self):
        for text in ("centre", "center", "Centre"):
            self.assertEqual(self.L.parse_settings(f"listener_facing = {text}\n").listener_facing, "centre")

    def test_classify(self):
        v = "SQEXSEADSound /Game/GameContents/Sound/Voice/US/"
        self.assertEqual(self.L.classify(v + "Field/030-SLUM7/TK_SLUM7/x", "Voice_Talk_Mob_Attenuation"), "mob")
        self.assertEqual(self.L.classify(v + "Field/030-SLUM7/PV_SLUM7/x", "-"), "voice")
        self.assertEqual(self.L.classify(v + "Character/Mob/VO_MB0000", "-"), "crowd")
        self.assertEqual(self.L.classify("SQEXSEADSound /Game/GameContents/Sound/SE/x", "-"), "other")


class Mod(unittest.TestCase):
    """main.lua from start-up, in a copy so the range key can write its settings."""
    MOB, SLU, LOOK = "Resident/Voice_Talk_Mob_Attenuation", "Resident/Voice_Talk_Mob_SLU5B_Attenuation", "Character/Voice_Mob_Look_Attenuation"

    def start(self, extra="", lua=""):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.mod = pathlib.Path(self.dir.name) / "NaturalChatter"
        shutil.copytree(MOD, self.mod)
        path = self.mod / "settings.txt"
        text = path.read_text(encoding="utf-8")
        for line in extra.split():
            key = line.split("=")[0]
            text = "\n".join(line if row.startswith(key + " ") else row for row in text.split("\n"))
        path.write_text(text, encoding="utf-8", newline="\n")
        rt = runtime(self.mod)
        rt.execute((ROOT / "tests" / "mock.lua").read_text(encoding="utf-8"))
        rt.execute(lua)
        self.addCleanup(lambda: rt.execute("if io and W.close then W.close() end collectgarbage()"))
        rt.eval("function(s) local f, e = load(s, '@main.lua') if not f then error(e) end f() end")(
            (self.mod / "Scripts" / "main.lua").read_text(encoding="utf-8"))
        self.W = rt.globals().W
        return self.W

    def d(self, path):
        return tuple(self.W.distances(path))

    def test_ranges_and_listener(self):
        W = self.start()
        self.assertEqual(self.d(self.MOB), (500, 2000))      # nothing before the game is up
        W.load()
        W.run(3)
        self.assertEqual([self.d(p) for p in (self.MOB, self.SLU, self.LOOK)], [(200, 800), (200, 800), (80, 320)])
        self.assertEqual((W.listener.yaw, W.listener.roll), (0, 0))
        W.asset(self.MOB, 500, 2000)                          # the game loads a new copy
        W.load()                                              # at a load
        W.run(7)
        self.assertEqual(self.d(self.MOB), (200, 800))

    def test_listener_goes_back(self):
        W = self.start()
        W.load()
        W.run(3)
        self.assertIsNotNone(W.listener)
        W.view = W.object("CineCameraActor")                 # a scene's camera
        W.run(3)
        self.assertIsNone(W.listener)
        W.load("TitlePawn_C")                                 # no party character
        W.run(3)
        self.assertIsNone(W.listener)

    def test_listener_in_a_scene(self):
        W = self.start()
        self.assertEqual(W.loop_kind, "game thread")
        W.load()
        W.run(3)
        W.control = False                                     # same camera actor, but the game has the controls
        W.run(3)
        self.assertIsNone(W.listener)
        W.control = True
        W.run(3)
        self.assertIsNotNone(W.listener)

    def test_scene_after_a_change_of_character(self):
        W = self.start()
        W.load()
        W.run(3)
        W.control = False                                    # a fight ends in a scene, and the controller gets Cloud back
        W.restart()
        W.run(3)
        self.assertIsNone(W.listener)

    def test_older_ue4ss(self):
        W = self.start(lua="LoopInGameThreadWithDelay = nil")
        self.assertEqual(W.loop_kind, "async")
        W.load()
        W.run(3)
        self.assertIsNotNone(W.listener)

    def test_listener_on_the_leader(self):
        W = self.start()
        W.second = True                                       # the controller holds another Cloud
        W.load()
        W.run(3)
        self.assertEqual(W.listener.root.GetAddress(), W.leader.RootComponent.GetAddress())

    def test_games_own_values(self):
        W = self.start("range_m=0 crowd_range_m=0 listener_on_player=0")
        W.load()
        W.run(3)
        self.assertEqual([self.d(p) for p in (self.MOB, self.SLU, self.LOOK)], [(500, 2000), (200, 1800), (200, 800)])
        self.assertIsNone(W.listener)

    def test_range_key(self):
        W = self.start()
        W.load()
        W.run(3)
        W.binds["V"]()
        self.assertEqual(self.d(self.SLU), (250, 1000))
        self.assertIn("12.5 m", W.notice)
        self.assertIn("\nrange_m = 12.5\n", (self.mod / "settings.txt").read_text(encoding="utf-8"))
        W.binds["V"](), W.binds["V"]()                          # 15, then 0: the game's own
        self.assertEqual((self.d(self.MOB), self.d(self.SLU)), ((500, 2000), (200, 1800)))

    def test_listener_at_the_upgrade_menu(self):
        W = self.start()
        W.load()
        W.run(3)
        W.camera_x = 1500                                    # a wide shot in the field: still the character
        W.run(2)
        self.assertIsNotNone(W.listener)
        W.camera_x = 100000                                  # the menu's own stage
        W.run(2)
        self.assertIsNone(W.listener)
        W.camera_x = 2800                                    # hovering around the limit: no back and forth
        W.run(2)
        self.assertIsNone(W.listener)
        W.camera_x = 300
        W.run(2)
        self.assertIsNotNone(W.listener)
        W.camera_x = 2800
        W.run(2)
        self.assertIsNotNone(W.listener)

    def test_centre(self):
        W = self.start("listener_facing=centre")
        W.load()
        W.run(6)
        self.assertEqual((W.listener.yaw, W.listener.roll), (0, 90))
        self.assertEqual([W.panned(p) for p in (self.MOB, self.SLU, self.LOOK)], [False, False, False])

    LINE = "TK_SLU5B_60_0093_0010_8w04_0"                    # one of the three women in Wall Market, chapter 14

    def test_a_line_without_the_games_fade(self):
        W = self.start()
        W.load()
        W.run(3)
        woman, passer_by = W.speaker(self.LINE, 150), W.speaker(self.LINE, 600, "Voice_Talk_Mob_SLU5B_Attenuation")
        story = W.speaker("tk_slu5b_60_0060_0010_tfa_0", 600)
        W.run(1)
        self.assertEqual(woman.voice.gain, 1)                # within 2 m: as it is
        for x, gain in ((600, 0.5), (900, 0.125), (1500, 0.001), (200, 1)):
            woman.x = x
            W.run(1)
            self.assertAlmostEqual(woman.voice.gain, gain)
        self.assertEqual((passer_by.voice.gain, story.voice.gain), (1, 1))   # the game fades the first; the second is party talk
        woman.x = 600
        W.run(1)
        W.binds["V"](), W.binds["V"](), W.binds["V"]()          # 12.5, 15, the game's own
        W.run(1)
        self.assertEqual(woman.voice.gain, 1)

    def test_centre_for_a_line_without_the_games_fade(self):
        for extra, panned in (("listener_facing=centre", False), ("listener_facing=centre range_m=0", False), ("", True)):
            W = self.start(extra)
            W.load()
            W.run(3)
            woman, story = W.speaker(self.LINE, 150), W.speaker("tk_slu5b_60_0060_0010_tfa_0", 600)
            W.run(1)
            self.assertEqual(woman.voice.Sound.AttenuationSettings.Attenuation.bSpatialize, panned)
            self.assertTrue(story.voice.Sound.AttenuationSettings.Attenuation.bSpatialize)

    def test_no_search_with_the_games_range(self):
        W = self.start("range_m=0")
        W.load()
        W.speaker(self.LINE, 600)
        W.run(5)
        self.assertIsNone(W.searches)

    def test_gain(self):
        gain = runtime().eval('(require("logic"))').gain
        self.assertEqual([round(gain(d, 200, 800), 3) for d in (0, 200, 600, 1000, 9999)], [1, 1, 0.5, 0.001, 0.001])
        self.assertEqual(gain(9999, -1, -1), 1)

    def test_missing_assets(self):
        W = self.start()
        W.objects = self.W.objects
        for k in list(W.objects.keys()):
            if "Attenuation" in k:
                W.objects[k] = None
        W.load()
        W.run(10)                                            # must not fail; the listener still works
        self.assertIsNotNone(W.listener)


def table():
    """A small EventPriorityDistance in the game's layout, with made-up rows."""
    names = build_pak.PROPS + ["TestPriorityData", "rowOnce", "rowRepeat", "None"]
    blob = b"".join(struct.pack("<i", len(n) + 1) + n.encode() + b"\0" + b"\0" * 4 for n in names)
    head = struct.pack("<IiiiiiI", 0x9E2A83C1, -7, 0, 0, 0, 0, 0) + struct.pack("<i", 5) + b"None\0" + struct.pack("<I", 0)
    uasset = head + struct.pack("<ii", len(names), len(head) + 8) + blob
    rows = [(6, 0, 3000.0, 2000, 4000), (7, 0, 0.0, 0, 0), (8, 0, 400.0, 8000, 3000)]
    uexp = b"\0\1" + b"\0" * 4 + struct.pack("<iii", 2, len(rows), 6)
    uexp += b"".join(struct.pack("<iiB", i, 0, t) for i, t in enumerate(build_pak.TYPES))
    uexp += b"".join(struct.pack("<iifiiiff", *r, 100, 200.0, 600.0) for r in rows) + struct.pack("<I", 0x9E2A83C1)
    return uasset, uexp


class Pak(unittest.TestCase):
    def test_scale(self):
        uasset, uexp = table()
        new, changed = build_pak.scale_table(uasset, uexp, 10)
        self.assertEqual(changed, [("rowRepeat", 8000, 80000)])
        self.assertEqual(len(new), len(uexp))
        at = build_pak.rows(uasset, new)[2][1]
        self.assertEqual(struct.unpack_from("<fiii", new, at), (400.0, 80000, 30000, 100))

    def test_refuses_another_table(self):
        uasset, uexp = table()
        with self.assertRaises(SystemExit):
            build_pak.scale_table(uasset, uexp + b"\0", 10)

    def test_pak_layout(self):
        out = build_pak.pak({"a/b.uasset": b"hello", "a/b.uexp": b"world!"})
        encrypted, magic, version, at, size = struct.unpack_from("<BIIqq", out, len(out) - 45)
        self.assertEqual((encrypted, magic, version, at + size), (0, 0x5A6F12E1, 4, len(out) - 45))
        self.assertEqual(hashlib.sha1(out[at:at + size]).digest(), out[-20:])


class VortexInstructions(unittest.TestCase):
    def test_every_file_goes_to_its_place_in_the_game_folder(self):
        import json
        import vortex_override
        pak = "End/Content/Paks/~mods/NaturalChatter_P.pak"
        folder = "End/Binaries/Win64/ue4ss/Mods/NaturalChatter/"
        got = json.loads(vortex_override.instructions([pak, folder + "Scripts/main.lua", "README-NaturalChatter.txt"]))
        self.assertEqual({i["source"]: i["destination"] for i in got if i["type"] == "copy"}, {
            pak.replace("/", "\\"): pak.replace("/", "\\"),
            (folder + "Scripts/main.lua").replace("/", "\\"): (folder + "Scripts/main.lua").replace("/", "\\"),
            "README-NaturalChatter.txt": (folder + "README-NaturalChatter.txt").replace("/", "\\")})
        self.assertEqual(got[-1], {"type": "setmodtype", "value": "dinput"})


class Release(unittest.TestCase):
    def test_every_script_is_packed(self):
        import re
        import subprocess
        import zipfile
        with tempfile.TemporaryDirectory() as folder:
            out = pathlib.Path(folder)
            (out / "a.pak").write_bytes(b"pak")
            subprocess.run([sys.executable, str(ROOT / "tools" / "make_release.py"), "test", str(out / "a.pak"),
                            str(ROOT / "README.md"), str(out)], check=True, capture_output=True)
            with zipfile.ZipFile(out / "NaturalChatter-Remake-vtest.zip") as z:
                packed = {n.rsplit("/", 1)[1] for n in z.namelist() if "/Scripts/" in n}
        needed = set(re.findall(r'require\("(\w+)"\)', (MOD / "Scripts" / "main.lua").read_text(encoding="utf-8")))
        self.assertIn("lines", needed)
        self.assertLessEqual({n + ".lua" for n in needed | {"main"}}, packed)


if __name__ == "__main__":
    unittest.main()
