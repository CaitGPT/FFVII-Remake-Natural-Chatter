-- The settings file as the mod writes it when there is none yet. The file itself is not in the download, so an update can
-- never put it back to this. Values carried over from an older version's settings.txt are filled in first.
return [[
; Natural Chatter settings (FINAL FANTASY VII REMAKE INTERGRADE).
; With reLink for Remake installed you can change most of them in the game: Options, Mods.
; The mod looks at this file when the game's menu is open and at every load, so a change here counts from then on.
; The settings below "At the start" count from the next start of the game.

[NaturalChatter]

; 1 = on, 0 = the game's own ranges and listener. (Lines still wait longer before they repeat: that part is the pak file.)
enabled = 1

; Where you hear from. Character = where your character stands, so a passer-by's loudness doesn't change as the camera
; turns; cutscenes and loads keep the game's own listener. Camera = the game's own listener, all the time.
hear_from = Character

; Which way sounds pan: Cloud = left and right follow your character's body, and turning the camera changes nothing;
; Camera = they follow the screen; Centre = no left and right at all. Counts with hear_from = Character.
listener_facing = Cloud

; How far passers-by can be heard, in metres. Full volume within a fifth of this distance, an even fade to silence at
; it. 10 = full to 2 m, silent from 10 m. Try 7.5 for quieter streets, 12.5 or 15 for livelier ones. 0 = the game's own
; range (full to 5 m, silent from 25 m; in Sector 5 and Wall Market 2 m and 20 m).
range_m = 10

; How far the crowd's grunts and gasps (someone reacting as you walk up to them or bump into them) can be heard. The
; game's own: full to 2 m, silent from 10 m (0 here). 4 = full to 0.8 m, silent from 4 m. -1 = never heard.
crowd_range_m = 4

; The ranges Ctrl+Shift+V steps through (0 = the game's range). It applies the next one at once and saves it above.
range_steps = 7.5 10 12.5 15 0

; Advanced: range_m in centimetres, full volume up to asset_inner_cm, then fading to silence over asset_falloff_cm
; more. -1 = from range_m.
asset_inner_cm = -1
asset_falloff_cm = -1

; ---- At the start ----

; The key pressed with Ctrl+Shift for the next range. none = no key.
range_key = V

; Development only (leave 0): probe = 1 adds test keys, log = 1 writes natural-chatter-log.txt, cost = 1 logs the
; mod's own game-thread time every 30 s.
probe = 0
log = 0
cost = 0
]]
