"""Offline tests: the logic, main.lua against a mock game, and the pak builder. Run: python tests/run_tests.py"""
import hashlib
import json
import os
import pathlib
import shutil
import struct
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "ue4ss" / "NaturalChatter"
OLD = (ROOT / "tests" / "settings-1.0.2.txt").read_text(encoding="utf-8")   # as 1.0.0 to 1.0.2 had it
sys.path.insert(0, str(ROOT / "tools"))
import build_pak  # noqa: E402


def runtime(mod=MOD):
    from lupa import LuaRuntime
    rt = LuaRuntime(unpack_returned_tuples=True)
    rt.execute(f'package.path = [[{(mod / "Scripts").as_posix()}/?.lua;]] .. package.path')
    return rt


class Logic(unittest.TestCase):
    def setUp(self):
        rt = runtime()
        self.L = rt.eval('(require("logic"))')
        self.default = rt.eval('(require("default_ini"))')

    def settings(self, text):
        return dict(self.L.parse_settings(text))

    def test_shipped_settings(self):
        s = self.L.parse_settings(self.default)
        self.assertEqual(dict(s), dict(self.L.DEFAULTS))
        self.assertEqual(self.settings(OLD), self.settings(self.default))
        self.assertEqual((s.enabled, s.hear_from, s.probe, s.log, s.cost), (True, "character", False, False, False))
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

    def test_set_value(self):
        put = self.L.set_value
        ini = "; range_m = 1\r\n[NaturalChatter]\r\nRange_M=10   ; mine\r\nx = 1\r\n"
        self.assertEqual(put(ini, "range_m", "15"), ini.replace("=10 ", "=15 "))
        self.assertEqual(put("[NaturalChatter]\nx = 1", "range_m", "15"), "[NaturalChatter]\nrange_m = 15\nx = 1")
        self.assertEqual(put("", "range_m", "15"), "[NaturalChatter]\nrange_m = 15\n")
        self.assertEqual(put("[NaturalChatter]\nrange_key =\n", "range_key", "B"), "[NaturalChatter]\nrange_key =B\n")

    def test_relinks_ways_of_writing(self):
        for word, on in (("1", True), ("true", True), ("on", True), ("yes", True), ("0", False), ("false", False), ("off", False), ("no", False)):
            self.assertEqual(self.settings(f"[NaturalChatter]\nenabled = {word}   ; c\n")["enabled"], on)

    def test_first_ini(self):
        """Each setting of an old settings.txt, changed one at a time and all together."""
        new = {"enabled": "0", "listener_on_player": "0", "listener_facing": "camera", "range_m": "12", "crowd_range_m": "-1",
               "range_key": "B", "range_steps": "5 20 0", "asset_inner_cm": "150", "asset_falloff_cm": "700.5", "probe": "1",
               "log": "1", "cost": "1"}
        self.assertEqual(set(new), {line.split(" =")[0] for line in OLD.split("\n") if line[:1].isalpha()})
        def change(some):
            return "\n".join(f"{line.split(' =')[0]} = {some[line.split(' =')[0]]}" if line.split(" =")[0] in some else line for line in OLD.split("\n"))
        for some in [{k: v} for k, v in new.items()] + [new, {}]:
            old = change(some)
            ini = self.L.first_ini(self.default, old)
            want = self.settings(old)
            if some.get("listener_on_player") == "0":
                want["hear_from"] = "camera"
            self.assertEqual(self.settings(ini), want, some)
            for key, value in some.items():
                if key == "listener_on_player":
                    key, value = "hear_from", "Camera"
                if key == "listener_facing":
                    value = value.capitalize()             # as the page writes it
                self.assertIn(f"\r\n{key} = {value}\r\n", ini)
            self.assertEqual(ini.count("\n"), self.default.count("\n"))     # nothing added, nothing lost
            self.assertNotIn("\n", ini.replace("\r\n", ""))

    def test_first_ini_from_odd_files(self):
        first = lambda old: self.settings(self.L.first_ini(self.default, old))
        self.assertEqual(first(None), self.settings(self.default))
        for old in ("", "range_m = many\nlistener_facing = up\nthing = 1\n", "range_m =\n"):
            self.assertEqual(first(old), self.settings(self.default))
        self.assertEqual(first("range_m = 5\r\nrange_m = 7\r\nlistener_facing = Center")["range_m"], 7)
        self.assertIn("\nlistener_facing = Centre\r", self.L.first_ini(self.default, "listener_facing = Center"))
        self.assertIn("\nrange_key = none\r", self.L.first_ini(self.default, "range_key =\n"))
        self.assertEqual(first("tick_ms = 100\n")["tick_ms"], 100)          # never in the file, but it was read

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

    def start(self, extra="", lua="", files=None):
        """extra: settings changed in the default NaturalChatter.ini. files: the settings files there instead."""
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.mod = pathlib.Path(self.dir.name) / "NaturalChatter"
        shutil.copytree(MOD, self.mod)
        self.ini = self.mod / "NaturalChatter.ini"
        text = runtime().eval('(require("default_ini"))')
        for line in extra.split():
            key = line.split("=")[0]
            text = "\n".join(line if row.startswith(key + " ") else row for row in text.split("\n"))
        for name, content in ({"NaturalChatter.ini": text} if files is None else files).items():
            (self.mod / name).write_text(content, encoding="utf-8", newline="")
        rt = runtime(self.mod)
        rt.execute((ROOT / "tests" / "mock.lua").read_text(encoding="utf-8"))
        rt.execute(lua)
        self.addCleanup(lambda: rt.execute("if io and W.close then W.close() end collectgarbage()"))
        rt.eval("function(s) local f, e = load(s, '@main.lua') if not f then error(e) end f() end")(
            (self.mod / "Scripts" / "main.lua").read_text(encoding="utf-8"))
        self.rt, self.W = rt, rt.globals().W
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
        W = self.start("range_m=0 crowd_range_m=0 hear_from=Camera")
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
        self.assertIn("\nrange_m = 12.5\n", self.read())
        W.binds["V"](), W.binds["V"]()                          # 15, then 0: the game's own
        self.assertEqual((self.d(self.MOB), self.d(self.SLU)), ((500, 2000), (200, 1800)))

    def read(self):
        return self.ini.read_bytes().decode("utf-8")

    def page(self, key, value):
        """What reLink does when the player changes a row: only the value is replaced."""
        import re
        text, n = re.subn(rf"(?m)^{key} *= *[^\r\n]*", f"{key} = {value}", self.read())
        self.assertEqual(n, 1)
        self.ini.write_bytes(text.encode("utf-8"))

    def test_first_start(self):
        W = self.start(files={})
        self.assertEqual(self.read(), runtime().eval('(require("default_ini"))').replace("\n", "\r\n"))
        W.load()
        W.run(3)
        self.assertEqual(self.d(self.MOB), (200, 800))

    def test_first_start_with_an_old_settings_file(self):
        old = OLD.replace("range_m = 10\n", "range_m = 15\n").replace("facing = cloud", "facing = camera")
        W = self.start(files={"settings.txt": old})
        self.assertIn("\r\nrange_m = 15\r\n", self.read())
        self.assertIn("\r\nlistener_facing = Camera\r\n", self.read())
        self.assertEqual((self.mod / "settings.txt").read_bytes().decode("utf-8"), old)      # untouched
        W.load()
        W.run(3)
        self.assertEqual((self.d(self.MOB), W.listener.yaw), ((300, 1200), 90))

    def test_old_settings_file_counts_once(self):
        mine = runtime().eval('(require("default_ini"))').replace("range_m = 10\n", "range_m = 12.5\n")
        W = self.start(files={"settings.txt": OLD.replace("range_m = 10\n", "range_m = 15\n"), "NaturalChatter.ini": mine})
        self.assertEqual(self.read(), mine)
        self.assertIsNone(W.opened["settings.txt"])
        W.load()
        W.run(3)
        self.assertEqual(self.d(self.MOB), (250, 1000))

    def test_a_locked_file_is_not_replaced(self):
        mine = "[NaturalChatter]\nrange_m = 12.5\n"
        W = self.start(files={"NaturalChatter.ini": mine}, lua='W.locked = "NaturalChatter.ini"')
        self.assertEqual(self.read(), mine)
        W.load()
        W.binds["V"]()                                       # nothing to save to, but it still works
        self.assertEqual((self.read(), self.d(self.MOB)), (mine, (250, 1000)))
        W.locked = None
        W.load()
        W.run(3)
        self.assertEqual(self.d(self.MOB), (250, 1000))
        self.assertEqual(self.read(), mine)

    def test_an_empty_file_is_written_again(self):
        self.start(files={"NaturalChatter.ini": ""})
        self.assertIn("range_m = 10", self.read())

    def test_page_changes_at_once(self):
        W = self.start()
        W.load()
        W.run(3)
        W.menu_open = True
        self.page("range_m", 15)
        W.run(1.2)
        self.assertEqual((self.d(self.MOB), self.d(self.SLU), self.d(self.LOOK)), ((300, 1200), (300, 1200), (80, 320)))
        self.page("crowd_range_m", -1)
        W.run(1.2)
        self.assertEqual(self.d(self.LOOK), (1, 1))
        self.page("listener_facing", "Centre")
        W.run(1.2)
        self.assertEqual((W.listener.roll, W.panned(self.MOB)), (90, False))
        self.page("listener_facing", "Camera")
        W.run(1.2)
        self.assertEqual((W.listener.roll, W.listener.yaw, W.panned(self.MOB)), (0, 90, True))
        self.page("hear_from", "Camera")
        W.run(1.2)
        self.assertIsNone(W.listener)
        self.page("hear_from", "Character")
        W.run(1.2)
        self.assertIsNotNone(W.listener)
        self.page("enabled", 0)
        W.run(1.2)
        self.assertEqual([self.d(p) for p in (self.MOB, self.SLU, self.LOOK)], [(500, 2000), (200, 1800), (200, 800)])
        self.assertIsNone(W.listener)
        self.page("enabled", 1)
        W.run(1.2)
        self.assertEqual((self.d(self.MOB), self.d(self.LOOK)), ((300, 1200), (1, 1)))
        self.assertIsNotNone(W.listener)

    def test_hear_from_around_a_scene(self):
        """Changed while a scene or the upgrade menu has given the listener back: right from the moment they end."""
        W = self.start()
        W.load()
        W.run(3)
        for away, back in (("control", True), ("camera_x", 300)):
            for value, on in (("Camera", False), ("Character", True)):
                W[away] = False if away == "control" else 100000
                W.menu_open = True
                self.page("hear_from", value)
                W.run(1.2)
                self.assertIsNone(W.listener)
                W[away] = back
                W.menu_open = False
                W.run(1.2)
                self.assertEqual(W.listener is not None, on)

    def test_hear_from_in_the_middle_of_a_line(self):
        W = self.start()
        W.load()
        W.run(3)
        woman = W.speaker(self.LINE, 600)
        W.run(1)
        W.menu_open = True
        self.page("hear_from", "Camera")
        W.run(1.2)
        self.assertIsNone(W.listener)
        self.assertAlmostEqual(woman.voice.gain, 0.5)        # still fading
        woman.x = 900
        W.run(1)
        self.assertAlmostEqual(woman.voice.gain, 0.125)

    def test_a_change_just_before_the_menu_closes(self):
        W = self.start()
        W.load()
        W.run(3)
        W.menu_open = True
        W.run(1)
        self.page("range_m", 15)
        W.menu_open = False
        W.run(1.2)
        self.assertEqual(self.d(self.MOB), (300, 1200))

    def test_a_change_at_the_title_screen(self):
        W = self.start()
        W.load("TitlePawn_C")
        W.run(3)
        self.page("range_m", 15)
        W.load()
        W.run(3)
        self.assertEqual(self.d(self.MOB), (300, 1200))

    def test_no_file_opened_while_playing(self):
        W = self.start()
        W.load()
        W.run(3)
        before = W.opened["NaturalChatter.ini"]
        W.run(60)
        self.assertEqual(W.opened["NaturalChatter.ini"], before)
        W.menu_open = True
        W.run(10)
        self.assertLessEqual(W.opened["NaturalChatter.ini"] - before, 11)

    def test_key_and_page_agree(self):
        W = self.start()
        W.load()
        W.run(3)
        self.page("range_m", 12.5)                            # not seen by the mod yet
        W.binds["V"]()
        self.assertIn("15 m", W.notice)
        self.assertIn("\nrange_m = 15\n", self.read())
        self.assertEqual(self.d(self.MOB), (300, 1200))
        self.page("crowd_range_m", 6)                         # another row: the key's value stays
        W.menu_open = True
        W.run(1.2)
        self.assertEqual((self.d(self.MOB), self.d(self.LOOK)), ((300, 1200), (120, 480)))

    def test_turned_off_from_the_start(self):
        W = self.start("enabled=0")
        W.load()
        W.run(5)
        W.binds["V"]()
        self.assertEqual([self.d(p) for p in (self.MOB, self.SLU, self.LOOK)], [(500, 2000), (200, 1800), (200, 800)])
        self.assertIsNone(W.listener)
        self.assertEqual((W.searches, W.asset_searches), (None, 0))
        W.menu_open = True
        self.page("enabled", 1)
        W.run(1.2)
        self.assertEqual((self.d(self.MOB), self.d(self.LOOK)), ((200, 800), (80, 320)))
        self.assertIsNotNone(W.listener)

    def test_no_key(self):
        self.assertIsNone(self.start("range_key=none").binds["none"])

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

    def test_centre_fades_everyone(self):
        """Without left and right the game doesn't fade a sound, so the mod does (measured in the game, 2026-12-28)."""
        W = self.start("listener_facing=centre")
        W.load()
        W.run(3)
        mob = W.speaker("tk_slum7_5950_0010_db20_0", 600, self.MOB.split("/")[-1])
        crowd = W.speaker("vo_man_01", 240, None, self.LOOK.split("/")[-1])     # the game leaves the crowd's on the sound itself
        twin = W.speaker("vo_man_01", 80, None, self.LOOK.split("/")[-1])       # the same sound from two people at once
        story = W.speaker("pv_slum7_5605_0010_chd_0", 600, "Voice_Other_Attenuation")
        W.run(1)
        self.assertAlmostEqual(mob.voice.gain, 0.5)
        self.assertAlmostEqual(crowd.voice.gain, 0.5)
        self.assertEqual((twin.voice.gain, story.voice.gain), (1, 1))
        for x, gain in ((800, 0.25), (1100, 0.001), (150, 1)):
            mob.x = x
            W.run(1)
            self.assertAlmostEqual(mob.voice.gain, gain)

    def test_centre_finds_a_new_line_at_once(self):
        """A line is at full volume until it is found: with centre the mod looks every 0.1 s, nearby only."""
        W = self.start("listener_facing=centre")
        W.load()
        W.run(3, 0.025)
        W.searches, W.wide = 0, 0
        W.run(10, 0.025)
        self.assertGreater(W.searches, 80)
        self.assertLess(W.wide, 25)                          # 30 m around only once a second
        far = W.speaker("tk_slum7_5950_0010_db20_0", 1150, self.MOB.split("/")[-1])
        mob = W.speaker("tk_slum7_5950_0010_db20_0", 600, self.MOB.split("/")[-1])
        crowd = W.speaker("vo_man_01", 240, None, self.LOOK.split("/")[-1])
        W.run(0.2, 0.025)
        self.assertAlmostEqual(crowd.voice.gain, 0.5)
        W.run(0.2, 0.025)
        self.assertAlmostEqual(mob.voice.gain, 0.5)
        far.x = 900
        W.run(0.2, 0.025)
        self.assertAlmostEqual(far.voice.gain, 0.125)

    def test_other_directions_stay_cheap(self):
        for facing in ("cloud", "camera"):
            W = self.start(f"listener_facing={facing}")
            W.load()
            W.run(3, 0.025)
            W.searches = 0
            W.run(10, 0.025)
            self.assertLess(W.searches, 25)

    def test_centre_with_the_games_range(self):
        W = self.start("listener_facing=centre range_m=0")
        W.load()
        W.run(3)
        mob = W.speaker("tk_slum7_5950_0010_db20_0", 1500, self.MOB.split("/")[-1])
        W.run(1)
        self.assertAlmostEqual(mob.voice.gain, 0.5)          # the game's own 5 m and 25 m

    def test_centre_a_grunt_from_someone_silent_so_far(self):
        """Grunts hang on the mesh, beside clothes and hair (seen in the game, 2026-12-28); silent people are passed over."""
        W = self.start("listener_facing=Centre")
        W.load()
        crowd = W.speaker("vo_man_01", 240, None, self.LOOK.split("/")[-1])
        on = crowd.Mesh.AttachChildren
        on[2] = None
        W.run(8, 0.025)
        self.assertEqual(crowd.voice.gain, 1)
        on[2] = crowd.voice
        W.run(0.2, 0.025)
        self.assertAlmostEqual(crowd.voice.gain, 0.5)

    def test_centre_chosen_in_the_middle_of_a_line(self):
        W = self.start()
        W.load()
        W.run(3)
        old = W.speaker("tk_slum7_5950_0010_db20_0", 600, self.MOB.split("/")[-1])
        W.run(1)
        self.assertEqual(old.voice.gain, 1)                  # Cloud: the game fades it
        W.menu_open = True
        self.page("listener_facing", "Centre")
        W.run(2)
        W.menu_open = False
        new = W.speaker("tk_slum7_5950_0020_db17_0", 600, self.MOB.split("/")[-1])
        W.run(1)
        self.assertEqual(old.voice.gain, 1)                  # it still has the game's fade: not twice
        self.assertAlmostEqual(new.voice.gain, 0.5)
        W.menu_open = True
        self.page("listener_facing", "Cloud")
        W.run(2)
        new.x = 800
        W.run(1)
        self.assertAlmostEqual(new.voice.gain, 0.25)         # it started without the game's fade: ours to its end
        late = W.speaker("tk_slum7_6930_0010_db09_0", 600, self.MOB.split("/")[-1])
        W.run(1)
        self.assertEqual(late.voice.gain, 1)

    def test_a_line_without_the_games_fade_and_the_games_listener(self):
        W = self.start("hear_from=Camera")
        W.load()
        W.run(3)
        woman = W.speaker(self.LINE, 600)
        W.run(1)
        self.assertAlmostEqual(woman.voice.gain, 0.5)

    def test_off_gives_a_playing_line_back(self):
        W = self.start("listener_facing=centre")
        W.load()
        W.run(3)
        woman = W.speaker(self.LINE, 600)
        own = woman.voice.Sound.AttenuationSettings
        W.objects["/Game/x/Own.Own"] = own
        own.GetFullName = self.rt.eval('function() return "SoundAttenuation /Game/x/Own.Own" end')
        W.run(1)
        self.assertAlmostEqual(woman.voice.gain, 0.5)
        self.assertFalse(own.Attenuation.bSpatialize)
        W.menu_open = True
        self.page("enabled", 0)
        W.run(2)
        self.assertEqual(woman.voice.gain, 1)
        self.assertTrue(own.Attenuation.bSpatialize)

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


class Page(unittest.TestCase):
    """reFramework.json, the page in reLink for Remake."""
    PATH = MOD / "reFramework.json"

    def test_defaults_and_live(self):
        logic = runtime().eval('(require("logic"))')
        page, live = json.loads(self.PATH.read_text(encoding="utf-8")), set(logic.LIVE.values())
        for s in page["settings"]:
            default = logic.DEFAULTS[s["id"]]
            self.assertEqual(s["default"].lower() if s["id"] in ("hear_from", "listener_facing") else s["default"], default)
            self.assertEqual(s.get("apply") == "live", s["id"] in live, s["id"])
            self.assertLessEqual(len(s["label"]), 40)          # reLink cuts longer ones
            self.assertLessEqual(len(s["help"]), 160)
        for step in str(logic.DEFAULTS.range_steps).split():   # the key's steps are in the page's list
            row = next(s for s in page["settings"] if s["id"] == "range_m")
            self.assertEqual((float(step) - row["min"]) % row["step"], 0)
            self.assertLessEqual(float(step), row["max"])

    @unittest.skipUnless(os.environ.get("RELINK_TEST"), "RELINK_TEST: the path of reLink for Remake's offline_test.exe")
    def test_relink_reads_it(self):
        import subprocess
        got = subprocess.run([os.environ["RELINK_TEST"], str(self.PATH)], capture_output=True, text=True)
        self.assertEqual((got.returncode, len(got.stdout.strip().splitlines())), (0, 6), got.stdout)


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
                names = {n.rsplit("/", 1)[-1] for n in z.namelist()}
        self.assertIn("reFramework.json", names)
        self.assertFalse(names & {"settings.txt", "NaturalChatter.ini"})     # an update must not replace the player's
        needed = set(re.findall(r'require\("(\w+)"\)', (MOD / "Scripts" / "main.lua").read_text(encoding="utf-8")))
        self.assertIn("lines", needed)
        self.assertLessEqual({n + ".lua" for n in needed | {"main"}}, packed)


if __name__ == "__main__":
    unittest.main()
