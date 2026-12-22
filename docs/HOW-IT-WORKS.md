# How Natural Chatter works in Remake

Read from the Epic copy's packages and executable (`ff7remake_.exe`, SHA-256 `64137C36...`) on 2026-12-22. **Nothing here
has been seen in the running game yet.** [data] = its tables and assets, [code] = its executable.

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

1. **Range (Lua).** Writes new distances into those three assets, and looks them up by path again every 5 s in case the
   game loads a new copy.
2. **Longer waits (pak).** `tools/build_pak.py` multiplies the wait and its random part by 10 on the 21 rows that have
   one, and packs that one table.
3. **Listener (Lua).** Puts the audio listener on the character you control, unless a scene's camera is in use.

## What differs from the Rebirth mod

- Assets are under `/Game/GameContents/`.
- Remake's planner events have no `AttenuationOverride`, so there is no list of callers to move onto the passer-by range.
- The animation flag we used to spot cutscenes (`bPlayingCutScene`) doesn't exist; only the camera's class is checked.
- A plain version 4 `.pak` instead of an IoStore container.

## To check in the game

- Do the asset writes hold, and do passer-by lines show those assets on their audio component?
- Is the actor in the distance check the player's character?
- Does the listener go back to the camera in cutscenes and conversations?
- Does `AddMessageLog_AnyThread` take the same arguments?
- Levels at 3, 6, 10 and 15 m with the mod and without; how often a line repeats.
