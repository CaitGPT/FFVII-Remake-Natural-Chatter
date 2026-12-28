# Changelog

## Unreleased

- Sound direction `Centre`: passers-by and crowd reactions fade with distance again. In 1.0.2 and 1.1.0 they stayed at full
  volume up to the edge of the range and were silent beyond it.

## 1.1.0

- A settings page in the game with reLink for Remake: on or off, hearing from your character or from the
  camera, sound direction, and both ranges. Changes apply at once. Without reLink the mod works as before.
- The settings are now in `NaturalChatter.ini`. The mod writes it at the first start with the values from your `settings.txt`, which it
  leaves as it is. Updates no longer replace your settings.
- `hear_from = Character` or `Camera` replaces `listener_on_player = 1` or `0`.
- With the listener on the camera, background lines that the game starts without a distance now fade too.

## 1.0.2

- The weapon upgrade menu's sounds play again: a new sub-core appearing, and unlocking something with SP.
- `listener_facing = centre` no longer pans passers-by who stand beside or behind you. `center` works too.
- Some background talk never faded, such as the three women outside the barbecue restaurant in Wall Market in chapter 14. The game
  starts 277 such lines without its passer-by distance. They now follow `range_m` and Ctrl+Shift+V like the others. Named
  characters keep the game's own distances.

## 1.0.1

The download now carries install instructions for Vortex (1.14 or later). Vortex installed only the pak and left out the UE4SS part of
the mod. The mod itself is unchanged.

## 1.0.0

First release for FINAL FANTASY VII REMAKE INTERGRADE, a port of our Rebirth mod. Passers-by are heard up to 10 m from your
character instead of 25 m from the camera (20 m in Sector 5 and Wall Market), with Ctrl+Shift+V to change it in the game. A line
that has just played waits ten times longer before it repeats. The crowd's grunts and gasps carry 4 m instead of 10 m. Turning the
camera changes neither the loudness nor the side a sound comes from.
