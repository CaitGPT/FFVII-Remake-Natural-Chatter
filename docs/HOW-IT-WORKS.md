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

## Player report 1 (checked in the game 2026-12-26, Epic)

- **The weapon upgrade menu's sounds.** The core and skill view has a stage of its own: the camera stood 626 m from Cloud in
  chapter 14 and 89 m in chapter 7. With the listener on Cloud, a new sub-core and an SP unlock were silent; with it on the
  camera both played. The mod now gives the listener back to the camera whenever the camera is more than 30 m from the
  character, until it is within 25 m again. It checks once a second. In the field and in a fight the camera stayed within 7 m.
- **Centre.** Turning the listener on its side doesn't centre everything. The same line 1.5 m away, left minus right in dB:

  | Speaker stands | cloud | centre in 1.0.1 | centre now |
  | --- | --- | --- | --- |
  | left | +44.6 | +2.6 | 0.0 |
  | right | -44.5 | +2.9 | 0.0 |
  | ahead | 0.0 | +4.7 | 0.0 |
  | behind | 0.0 | +13.9 | 0.0 |

  With `centre` the mod now also turns `bSpatialize` off on its three passer-by and crowd assets. The lines below use their
  area's own asset, which is changed when the first of them is met; a sound reads it when it starts, so it counts from the next
  line on. One of the three women's lines behind Cloud: +13.9 dB with the asset as the game has it, 0.0 from all four sides
  once the mod had changed it.
- **Voices that never fade.** The action that starts a passer-by's line names a distance rule (`EventPriorityDeclineID`), and
  with it the line gets the short passer-by asset. Some background talk names none and falls back to the area's asset: in
  Wall Market full to 8 m, then a fade over 2 km. The three women are `act080_SLU5B_60_FT_0030`. `tools/build_lines.py` lists
  every such line spoken by a passer-by, guard or employee in `Scripts/lines.lua`, 277 in all, and 90 more whose rule is an
  unusual one, in case it gives no fade either [not checked]. Named characters are left out.
  About twice a second the mod looks at the people within 30 m. If one is saying a listed line, `AdjustVolume` follows the
  distance, five times a second until the line ends. A line that has the passer-by asset after all is left alone.
  - Running past the women with the fix: -8 dB beside them, silent from 10 m. With the game's own range: -16 dB at 10 m and beyond.
  - `AdjustVolume` is exact (0.5 gave -6 dB, 0.05 gave -26 dB), but 0 ends the line, so the mod stops at 0.001.
  - Cost among 24 people: about 2.7 ms of game-thread time a second, longest 5 ms, against 0.7 ms without the fade. Someone
    silent has one thing attached to their body, so they are skipped after one read.
  - Not chosen: adding the rule in the pak. It would replace each area's large action table, which other mods may change too.
- **Fort Condor (INTERmission)** also has a stage of its own, and 59 of its effects use an asset that is silent from about 40 m
  [data]. If the camera leaves Yuffie there, the 30 m rule applies [guess]; not checked in the game.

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

## Settings (1.1.0)

reLink for Remake reads INI files only, so `settings.txt` became `NaturalChatter.ini`. The download has neither: the mod writes the INI
when there is none, from `Scripts/default_ini.lua` and the values of an old `settings.txt`. An INI that is there but can't be opened is
left alone.

reLink writes a change to the INI at once. Opening a small file on the game thread usually takes well under a millisecond but can take
tens of them, so the mod reads the INI only while the game's menu is open (`EndMenuAPI:IsPauseMenuClosed`, once a second), once when it
closes and once after a load. Ctrl+Shift+V reads the file before it steps and changes only `range_m` in it, as reLink does with its own
rows. reLink reads the values when Options opens, so a step made with the page open shows when Options is opened again.

Measured in the game (2026-12-28, Epic, UE4SS 4.0.0, reLink for Remake 1.2.0; Sector 7 slums, music and effects muted). One street line
and one crowd grunt were replayed at set distances, after each change on the page. Peak level against the same sound inside the
full-volume distance, in dB; silent = no louder than the muted game, about -87:

| Setting | Ahead of Cloud | By the formula |
| --- | --- | --- |
| Passer-by range 15 | 6 m -2.5, 12 m -11.0 | -2.5, -12.0 |
| Passer-by range 10 | 5 m -4.1, 6 m -6.1, 8 m -12.2, 12 m silent | -4.1, -6.0, -12.0, silent |
| Passer-by range 5 | 3 m -6.0, 6 m silent | -6.0, silent |
| Passer-by range 0 | 6 m -0.5, 12 m -4.4 | -0.4, -3.7 |
| Crowd 4 | 2.4 m -7.6, 6 m silent | -6.0, silent |
| Crowd 0 | 2.4 m -2.0, 6 m -7.6 | -0.4, -6.0 |
| Crowd -1 | 0.75 m silent | silent |
| Enabled off (range 10) | 12 m -1.0, 40 dB to the right (the camera's side) | heard |
| Enabled on again | 12 m silent | silent |

- Hear from, speaker 5 m ahead of Cloud: Character -4.1 with the camera behind him and in front of him; Camera -13.0 (camera 8.2 m
  from the speaker) and -0.7 (2.2 m).
- Sound direction, speaker 5 m to Cloud's right: Cloud 45 dB to the right wherever the camera is; Camera 45 dB to the right with the
  camera behind him, 45 dB to the left with it in front; Centre 0.0.
- **Centre had no fade** (1.0.2 and 1.1.0): range 10 gave 0.0 dB at 1.9, 5, 6 and 8 m and silence at 12 m. With `bSpatialize` off the
  game's audio engine skips the fade and only keeps the cut. `OmniRadius` changes nothing here. With the listener's tilt alone the fade
  is there, but 5 m to the right is -1.3 dB and 5 m behind -9.1. So the mod now fades these voices itself with `AdjustVolume`,
  as it does for the lines without a distance. Ten times a second it looks at the people within the longest range plus 2 m, and once a
  second within 30 m. The level is set at once: over a time shorter than one long frame it overshoots below 0, which ends the line.
  - Measured on people in the Sector 7 slums [game, 2026-12-28, Epic], a passer-by's line with range 10: 2.2 m -0.2, 3.4 m -1.6,
    5.8 m -5.6, 7.3 m -9.5, 9.1 m -19.3, 9.7 m -28.8, 11.9 m silent; each as the formula gives, left and right equal. Lines people
    spoke by themselves faded by the formula too. That build looked only at what hangs on their body.
  - The game attaches its crowd grunts to the mesh, not the body, so that build would have missed them. The mod now looks at both.
    Walking through the slums with this version [game, 2026-12-28, Epic], our recorder caught 5 grunts the game started by itself, all
    on the mesh, and the mod had set all 5: two within 1.3 m near full volume, a third from 0.04 to 0.28 as Cloud came from 3.9 to
    3.1 m, and two at 5.1 and 9.6 m silent. A grunt we attached to a mesh ourselves, range 4: 2.1 m -5, 3.0 m -11, 5.7 m silent.
    The street line again, range 10: 3.5 m -2.5, 5.7 m -5.3, 7.2 m -9.2, 9.5 m -24.6, 12 m silent, as the formula gives.
  - A voice is at full volume until it is found. 2 of our 12 test grunts started loud, for about 0.2 s; the other 10 were right
    from the first reading.
  - Cost with Centre, 15 people within 12 m and 40 within 26 m: 16 to 32 ms of game-thread time a second, longest single step 12 ms;
    with Cloud 6 to 8. This includes our test tools' traffic, and part of the range is from walking and test sounds. We could not
    walk to a place with few people, so there is no figure for one.
