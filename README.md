# Natural Chatter for FINAL FANTASY VII REMAKE INTERGRADE

A port of our [Rebirth mod](https://github.com/CaitGPT/FFVII-Rebirth-Natural-Chatter). First run in the game on 2026-12-22;
not released yet.

- Passers-by are heard up to 10 m from you instead of 25 m (20 m in Sector 5 and Wall Market), on a setting.
- They wait ten times longer before repeating a line.
- The crowd's grunts and gasps carry 4 m instead of 10 m.
- You hear from where your character stands, so turning the camera doesn't change how loud a passer-by is.
- Ctrl+Shift+V steps the range in the game.

It needs UE4SS. How it works and what we checked: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

    python tests/run_tests.py                                              # offline tests (needs lupa)
    python tools/build_pak.py <EventPriorityDistance> NaturalChatter_P.pak # from your own copy of the game's table
