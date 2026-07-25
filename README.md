# FPS3D

A 3D first-person shooter with role-playing elements, built in **Godot 4.7** with GDScript.
Every level is generated procedurally, so no two runs look the same.

This is an early-stage learning project — clarity is favoured over cleverness throughout.

## Gameplay

Clear the level by destroying all 7 robots. A timer runs from the moment you press
Start, and your finishing time is shown on the win screen.

| Input | Action |
| --- | --- |
| `W` `A` `S` `D` | Move |
| Mouse | Look |
| `Space` | Jump |
| Left mouse | Shoot / swing |
| `Q` | Change weapon (blaster ↔ sword) |
| `Esc` | Pause (and release the mouse) |

**Weapons.** The blaster is a hitscan gun with limited ammo (30 rounds, no reload) and
a muzzle flash, tracer, and impact sparks. The sword is a short-range melee weapon with
a swing cooldown. Both deal 10 damage, so either takes 5 hits to destroy a robot —
but with only 30 rounds against 7 robots, you can't finish a run on the blaster alone.

**Enemies.** Robots chase you when they notice you and swivel to face you at a fixed
turn speed. Five are unarmed and punch you at close range; two carry rifles and shoot
from a distance, but only when they have clear line of sight — they won't fire through
walls or crates. Shooting one, or being attacked by one, alerts every robot within 12m,
so nearby allies join the fight instead of waiting their turn. Each robot has 50 health,
and the one that lands the killing blow on you celebrates with a victory dance.

**Hazards.** You have 100 health, take damage from robot attacks (with a red screen-edge
vignette on each hit), and die instantly if you fall off the level.

## Running it

Requires Godot 4.7 (standard build, not `.mono`). With `godot-4` on your `PATH`:

```bash
godot-4 -e --path .                    # open in the editor
godot-4 --path .                       # play the game
godot-4 --headless --path . --quit     # load-and-exit; surfaces script/import errors
```

## Building a release

```bash
godot-4 --headless --export-release "Linux" FPS3D.x86_64
```

This writes `FPS3D.x86_64` and `FPS3D.pck` to the project root — ship both together.
Requires the matching Godot **release** export template to be installed
(*Editor → Manage Export Templates*). Build outputs are gitignored.

## Layout

```
├── assets/     # models, textures, materials, shaders
├── data/       # .tres Resource files (item/stat definitions — not used yet)
├── scenes/     # world, player, enemy, sword
├── scripts/    # gameplay code (world.gd, player.gd, enemy.gd, game_state.gd)
└── ui/         # reserved for standalone menu/HUD scenes
```

`scenes/world.tscn` is the main scene: it generates the level, then shows a Start
overlay on top of the paused result, so you see the real level behind the menu rather
than a black screen.

`CLAUDE.md` holds the detailed engineering notes — conventions, tuned values, and
write-ups of past bugs and why they happened. Read it before changing gameplay code.

## Credits

All third-party assets are **CC0 / public domain**:

- **Textures & sky** — [Poly Haven](https://polyhaven.com): `concrete_floor_03`,
  `brick_wall_04`, `wood_planks`, and the `kloofendal_48d_partly_cloudy` HDRI.
- **Robot model** — `RobotExpressive.glb` by Tomás Laulhé, modified by Don McCurdy
  (from three.js).
- **Blaster model** — [Kenney](https://kenney.nl) Blaster Kit.

The sword is built procedurally in-engine (`scenes/sword.tscn` plus a hand-authored
`ArrayMesh` blade), not imported.
