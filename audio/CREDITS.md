# Sound credits

All sound effects come from [Kenney](https://kenney.nl) packs released under
CC0 1.0 (public domain): Interface Sounds, RPG Audio, Casino Audio, Music
Jingles. The original files and licences are in `source/kenney/`.
`build_sfx.py` softens, trims and levels them into `client/Dustbloom/Sounds`.

`generate_sfx.py` is the old synthesized set (stage 0); it is no longer used.

## Stage 8 additions

The gathering, pickup, interface, fight, challenge and footstep sounds (`sfx_chop`,
`sfx_pick`, `sfx_rustle`, `sfx_splash`, `sfx_plop`, `sfx_fall`, `sfx_pickup_0..4`,
`sfx_tap`, `sfx_open`, `sfx_close`, `sfx_buy`, `sfx_craft`, `sfx_collect`, `sfx_gift`,
`sfx_foehit`, `sfx_faint`, `sfx_slam`, `sfx_start`, `sfx_tick`, `sfx_end`,
`sfx_step_0..2`) are made only from the same CC0 Kenney packs above (RPG Audio,
Interface Sounds, Music Jingles). Some are slowed or sped up (`file.ogg@0.8` in
`build_sfx.py`) to get a splash, a thud or a higher pickup note. All are levelled so
none is louder on average than the coin sound.

The music, including the stage 8 tracks `music_frost`, `music_reef`, `music_ruins` and
`music_cloud`, is synthesized by `generate_music.py`; nothing is sampled.
