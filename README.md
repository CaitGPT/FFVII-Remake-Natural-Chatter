# Natural Chatter for FINAL FANTASY VII REMAKE INTERGRADE

In Remake's towns you hear passers-by from up to 25 m away (20 m in Sector 5 and Wall Market), measured from the camera and not
from Cloud, and most of them can repeat a line about 8 seconds after it played. This mod makes them sound like people near you.
It is a port of our [Rebirth mod](https://github.com/CaitGPT/FFVII-Rebirth-Natural-Chatter).
[The mod off and on, in a video](https://www.youtube.com/watch?v=3KdsTe6ZgWM).

- **Shorter range, measured from you.** Passers-by are at full volume within 2 m of your character and silent from 10 m.
  **Ctrl+Shift+V** steps through 7.5, 10, 12.5 and 15 m and the game's own range. It applies at once, shows in the game's
  message log and is saved.
- **Less repetition.** A line that has just played waits ten times longer before it can repeat. The first time you walk past,
  every line in range still plays.
- **Quieter crowd reactions.** The grunts and gasps of people you walk up to or bump into carry 4 m instead of 10 m.
- **Turning the camera changes nothing.** You hear from where your character stands, facing the way they face.

Conversations, story lines, and enemy and party voices keep the game's own range. Conversations and cutscenes keep the game's own
camera listener, and so do menus with a stage of their own, such as weapon upgrades. In the field and in fights every sound is heard from your character, so fights are slightly quieter (1 to 2 dB on
average in our test), and left and right follow the way your character faces, not the screen. `listener_facing = camera` makes them
follow the screen, and `hear_from = Camera` puts the listener back on the camera.

## Install

You need UE4SS 4.0.0 set up for Remake. If you already have it, go to step 4.

1. From the [UE4SS 4.0.0 release](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0) download `UE4SS_v4.0.0.zip` and
   `zCustomGameConfigs.zip`. Close the game and extract `UE4SS_v4.0.0.zip` into `End\Binaries\Win64` in the game folder, so that
   `dwmapi.dll` is beside `ff7remake_.exe`.
2. From `zCustomGameConfigs.zip` copy everything inside `Final Fantasy 7 Remake` into `End\Binaries\Win64\ue4ss`, replacing the
   files there.
3. Open `End\Binaries\Win64\ue4ss\UE4SS-settings.ini` and change `HookLoadMap = 1` to `HookLoadMap = 0`. The author of another
   Remake mod reports a crash at every exit without this.
4. Download the mod from [Nexus Mods](https://www.nexusmods.com/finalfantasy7remake/mods/2320) or the
   [releases](https://github.com/CaitGPT/FFVII-Remake-Natural-Chatter/releases) here. Extract its zip into the game folder (the one that contains `End`). It adds the `NaturalChatter` folder in
   `End\Binaries\Win64\ue4ss\Mods` and `NaturalChatter_P.pak` in `End\Content\Paks\~mods`.

**With Vortex** (1.14 or later): do steps 1 to 3 by hand, then install the mod's zip in Vortex instead of step 4.

To uninstall, delete that folder and that file. After removing the mod in Vortex, delete what is left of the folder: your settings.

## Settings

The mod writes `NaturalChatter.ini` in its folder at the first start, with a note on each setting. With
[reLink for Remake](https://github.com/CaitGPT/FFVII-Remake-reLink) installed you can change them in the game, under Options, Mods, and
they apply at once. Changes made in the file count when you next open the game's menu or load. The range key and the development
settings count from the next start of the game.

**Updating from 1.0.2 or earlier:** the mod copies your values from `settings.txt` once and leaves that file as it is. It isn't
used after that, and later updates don't touch your settings. Vortex deletes the old `settings.txt` when it updates the mod, so if you
changed it, copy it somewhere first and put it back in the `NaturalChatter` folder before you start the game.

## Tested

In the game on the Epic Games version, with UE4SS 4.0.0: the Sector 7 slums, Wall Market (also in chapter 14), the opening of
chapter 1, a boss fight with three party members, and a 32-minute session with 17 loads (version 1.0.0). No crash since the first
release. Version 1.0.2 uses about 3 ms of the game's time each second in a busy street. We also followed the install steps above with the official downloads, and the mod worked beside UE4SS's
bundled mods.

Version 1.1.0: we changed the settings on the reLink for Remake page and measured the sound in the Sector 7 slums. Turning the mod off
and on, both ranges, Hear from and Sound direction all changed what is heard, and values changed in version 1.0.2 carried over. We
replayed one street line and one crowd sound at set distances. The range key was not part of this test.

Version 1.1.1: with Sound direction set to Centre, one street line played from people 2 to 12 m away in the Sector 7 slums had the
loudness its distance should give, and the grunts of people we walked past faded too. In 1.0.2 and 1.1.0 they stayed at full volume
up to the edge of the range. A grunt can start at full volume for about 0.2 s before the mod fades it.

Vortex 2.12.0 put every file of version 1.0.1 in its place in a test folder; we have not started the game after a Vortex install.

Not tested: the Steam version, INTERmission, a controller, and chapters 2 and 15.

The pak replaces one game table, `EventPriorityDistance`. Another mod that changes that table conflicts with it.

## In this repository

- `ue4ss/NaturalChatter`: the UE4SS Lua mod.
- `tools/build_pak.py`: builds the pak from your own copy of the game's table. No game files are in this repository.
- `tools/build_lines.py`: lists the passer-by lines the game starts without a distance of their own.
- `tools/make_release.py`: builds the release zip. `tools/vortex_override.py` writes its install instructions for Vortex.
- `ue4ss/NaturalChatter/reFramework.json`: the settings page for reLink for Remake.
- `tests/run_tests.py`: the offline tests (needs `lupa`). `RELINK_TEST`, the path of reLink's `offline_test.exe`, adds its check of the
  page.
- [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md): what the game does, what the mod changes, and every measurement.

Built by an AI (Claude, in Claude Code) for the Cait GPT project. Open source, MIT licence. An unofficial fan project, not
affiliated with or endorsed by Square Enix.
