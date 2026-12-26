# How Natural Chatter works in Remake

Read from the Epic copy's packages and executable (`ff7remake_.exe`, SHA-256 `64137C36...`) on 2026-12-22. Marked
[data] = its tables and assets, [code] = its executable. What we then saw in the game is under "Measured in the game".

## What the game does

- Passer-by talk is a planner event of type 1 (free talk). When one starts, the game picks the attenuation itself and
  ignores what the line's own sound file asks for: `Resident/Voice_Talk_Mob_SLU5B_Attenuation` when the area is
  `080-SLU5B` (Sector 5, Wall Market), otherwise `Resident/Voice_Talk_Mob_Attenuation`. [code, RVA 0x170493d]
- Then it adds that asset's two distances (`AttenuationShapeExtents.X` + `FalloffDistance`) and measures from the speaker
  to an actor we read as the player's character. Farther than that, the line's voice is dropped before it plays. [code]
  So a shorter range also stops far lines from starting, which Rebirth's did not do. A line whose voice was dropped
  stays unvoiced if you walk up to it.
- The line files name other assets, some with very long ranges (Sector 5's `Voice_SLU5B_PV_Common_Attenuation`: 8 m, then
  a 2 km fade). They count for story and Talk lines, not for passers-by. [data, code]
- The crowd's grunts and gasps (`Character/Mob/VO_M*0000_00_*_Standard_voice_*`, 48 a language) carry
  `Character/Voice_Mob_Look_Attenuation`, as in Rebirth. [data]
- A repeat waits `TimeBeforeRepeat` plus up to `RepeatRandomBias`, from the `EventPriorityDistance` row its action names.
  Over all 17 action tables, 1,249 actions name a repeating row; 1,090 of them name `priDistTown_eclTypeFreeTalkLogRepeat` (8 s). [data]

| Asset | Full volume to | Silent from | Same as Rebirth |
|---|---|---|---|
| `Voice_Talk_Mob_Attenuation` | 5 m | 25 m | yes |
| `Voice_Talk_Mob_SLU5B_Attenuation` | 2 m | 20 m | Rebirth has none |
| `Voice_Mob_Look_Attenuation` | 2 m | 10 m | yes |

## What the mod does

1. **Range (Lua).** Writes new distances into those three assets. It looks them up again after every load, one a second,
   in case the game made a new copy.
2. **Longer waits (pak).** `tools/build_pak.py` multiplies the wait and its random part by 10 on the 21 rows that have
   one, and packs that one table.
3. **Listener (Lua).** Puts the audio listener on the character you control, unless a scene's camera is in use.

## What differs from the Rebirth mod

- Assets are under `/Game/GameContents/`.
- Remake's planner events have no `AttenuationOverride`, so there is no list of callers to move onto the passer-by range.
- The animation flag we used to spot cutscenes (`bPlayingCutScene`) doesn't exist; and scenes are filmed with the field's own
  camera actor, so the camera doesn't tell either. `EndFieldAPI:IsEnableFieldControler` does: false while a scene has the
  controls.
- A plain version 4 `.pak` instead of an IoStore container.

## Running under UE4SS 4.0.0 here

- `StaticFindObject` walks every object, because UE4SS can't read Remake's object tables (it says so in its log): 4 to 7 ms
  when it finds something, about 40 ms when it doesn't. So the mod keeps the game's API objects, which are never freed,
  and looks assets up only after a load. The first build looked two objects up every second.
- The loop runs on the game thread (`LoopInGameThreadWithDelay`), not on UE4SS's own thread (`LoopAsync`). The game closed
  once, inside UE4SS's Lua, while a test script of ours looped on that thread. We think two threads were in the same
  Lua state. We have not proved it, but the mod no longer does it. On older UE4SS versions it falls back to `LoopAsync`.

## Player report 1: not yet checked in the game

- **The weapon upgrade menu's sounds.** The menu has two effects with a sound: a new sub-core appearing (kind 3, `SpawnCore`) and
  unlocking something with SP (kind 4, `ActivationSkill`) [code]. The first has its sound file's own distances,
  `Battle_Resident_Attenuation`: full to 5 m, silent from 40 m. The second has `Weapon_Up`: full to 50 m, silent from 150 m
  [data]. The menu's stage is a level of its own, so with the listener on the character both can be out of range [guess].
  Most battle sounds share the first asset, so the mod changes neither. It gives the listener back to the camera whenever
  the camera is more than 30 m from the character, until it is within 25 m again. It checks once a second.
- **Fort Condor (INTERmission)** also has a stage of its own, and 59 of its effects use an asset that is silent from about 40 m
  [data]. If the camera leaves Yuffie there, the same rule applies [guess].
- **Centre.** Turning the listener on its side makes a height difference count as left or right. For someone ahead that is
  little; for someone right beside you, hardly any forward distance is left to outweigh it, so the voice can still pan [guess].
  With `centre` the mod therefore also turns `bSpatialize` off on its three passer-by and crowd assets.
- **Voices that never fade.** The range covers lines the game marks as passers-by. Other lines in Wall Market keep their own
  asset: full to 8 m, then a fade over 2 km or 10 km [data]. Which ones a player hears in chapter 14 is still open.

## Measured in the game (2026-12-22, Epic, UE4SS 4.0.0)

One passer-by line, played in the Sector 7 slums straight ahead of Cloud with music and effects muted, peak level in the
quieter of two plays (people nearby kept talking):

| Distance | The game | With the mod (10 m) |
|---|---|---|
| 1.5 m | -14.9 dB | -17.9 dB |
| 3 m | -14.1 dB | -19.1 dB |
| 5 m | -12.4 dB | -22.0 dB |
| 8 m | -13.7 dB | -30.0 dB |
| 12 m | -16.6 dB | silent |
| 20 m | -26.2 dB | silent (beyond its range, not played) |

- **Turning the camera** about 90 degrees: without the mod, a line 6 m away moved from the left speaker to the right. With
  it, the line stayed at -24.0 dB on both sides.
- **Real passers-by** used `Voice_Talk_Mob_Attenuation` in the Sector 7 slums and the SLU5B one in Wall Market. Story lines
  used other assets and were left alone. The same exchanges played on the same walk with the mod and without.
- **Repeats**, standing among the same people: every 17 to 20 s without the pak, 93 s with it (one repeat seen).
- **Scenes:** the listener went back to the camera within a second or so of a conversation starting, and to Cloud after it.
- **Fights** (2026-12-23: the first guards of chapter 1, then Abzu in chapter 10): the game says the player has control, so
  the listener stays on the character you control. It followed every change of character, also when Cloud was knocked out
  and Tifa took over. The pause screen, the command menu and a limit break changed nothing. Enemy and party voices use
  their own assets and keep the game's range. Standing still under fire with the music off, the average level was 1 to 2 dB
  lower than with the game's own listener. Left and right follow the way the character faces, not the camera, as in town.
- **A scene right after a change of character:** the listener stayed on the character through the scene after Abzu, for
  11 s. The game restarts the controller on such a change, and the mod forgot that its override was still set. Fixed, with
  an offline test that fails on the old code.
- **Range key:** steps, saves, and shows a line in the game's message log.
- **Cost:** 0.1 to 0.2 ms of game-thread time a second when nothing loads; 0.9 ms a second on average over 32 minutes with a
  load every two minutes. The longest single step was 33 ms, once, right after the start; 16 ms after a load.
- **Stability:** 32 minutes with the players' settings (17 loads, 9 conversations, 8 range changes) without a crash or an
  error, on the build with the fix. A start with none of our other tools loaded worked the same. Earlier builds had two
  crash records on 2026-12-22: the one above, and one while closing the game. None since.
- **Install** (2026-12-23): the release zip on a fresh UE4SS 4.0.0, set up from the official downloads as the README says, bundled
  mods on. The three ranges read back right, the range key worked, and the game closed cleanly all three times.

Not checked: the scene after a change of character with the fix in the game itself (the second boss fight ended on Cloud),
chapters 2, 14 and 15, a pad, a second PC, the longer ranges by ear, and whether a line whose voice was dropped stays
silent when you walk up to it.
