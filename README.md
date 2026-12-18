# Mullet Time

A Godot 4.6 physics experiment for the web. The scene is a wooden crate packed with
mullet on ice. Click inside it to set off a blast, then rewind, replay, or resume the
simulation from any recorded tick.

**Play in the browser:** <https://seankain.github.io/mullet-time/>

The web build is deployed from `main` by the CI workflow (see
[Continuous integration](#continuous-integration)). It runs in browsers with WebGL 2.

## Controls

| Input | Action |
| --- | --- |
| Drag (left or right button) | Orbit the camera |
| Mouse wheel, pinch | Zoom |
| Click (without dragging) | Blast at the point under the cursor |
| Space | Play / pause (pausing a live simulation switches to replay) |
| Left / Right | Step one physics tick back / forward |
| Home / End | Jump to the first / last recorded tick |
| Enter | Resume live simulation from the current tick |
| R | Reset the crate to its packed state |

The transport bar has the same functions, plus a timeline, reverse playback, playback
speeds from 0.1× to 2×, and looping. The side panel sets blast strength and radius, and
shows the body count, the slowest physics iteration of the last second, the frame rate,
and the size of the recording.

## How it works

**Scene.** 312 rigid bodies: the crate, 8 fish ragdolls of 8 segments each (64), and
247 ice cubes. The simulation uses Jolt Physics at 60 ticks per second.

**Ragdolls** (`scripts/mullet_ragdoll.gd`). Each fish is a chain of `RigidBody3D`
segments along the spine bones, joined by `Generic6DOFJoint3D` with angular limits and
springs. Each segment's collision shape is a convex hull fitted to the skinned mesh
vertices weighted to that bone; fins are excluded. The skeleton is posed from the
segment transforms every frame. Plain rigid bodies are used instead of
`PhysicalBone3D`, so fish and ice share one recording and restore path.

**Starting state.** The packed layout is baked into `data/crate_layout.res` and loaded
at rest, so the scene is static until the first click. If the spawn settings in
`scripts/crate_contents.gd` change, the layout no longer matches: the scene then settles
the contents at startup and logs a warning. To regenerate the layout, run:

```bash
godot --headless --fixed-fps 60 --path . -- --bake-layout
```

**Recording** (`scripts/sim_recorder.gd`). On every physics tick while anything is
awake, the recorder stores each body's position, rotation (quaternion), linear velocity,
angular velocity, and sleep flag: 14 floats, or 17,472 bytes per tick for the whole scene
(about 1 MB per simulated second). Recording stops when every body is asleep. The buffer
holds at most 40 s; older frames are dropped first. Blasts are stored as events with
their tick, so the blast effect replays and scrubs with the recording.

**Replay.** While replaying, the physics server is paused and bodies are posed from the
recording. At whole ticks the pose is the recorded one. Between ticks, positions use
Hermite interpolation from the recorded velocities (linear across impacts) and rotations
use spherical interpolation.

**Resume.** Resuming truncates the recording at the playhead and writes the recorded
state back to every body, including velocities and sleep flags. The restored state
matches the recording to float32 precision. The continuation is not bit-identical to the
original run, because Jolt's contact cache and constraint warm-start state are not
exposed by Godot. In the test scenario, one tick after resuming, 95% of bodies are within
1.3 mm of the original trajectory. Clicking during replay resumes from the playhead and
applies the new blast, which creates a new branch of the recording.

## Development

Requires Godot 4.6.3 (standard build). Run the tests headless:

```bash
godot --headless --fixed-fps 60 --path . -s res://tests/run_tests.gd
```

The script prints each check and exits with status 1 if any check fails.

Export for the web (requires the 4.6.3 export templates):

```bash
godot --headless --path . --export-release Web build/web/index.html
```

The `Web` preset uses the single-threaded template, so the build runs on static hosts
such as GitHub Pages without cross-origin isolation headers. The preset exports
`scenes/main.tscn` with its dependencies, plus everything under `scripts/`, `shaders/` and
`data/`.

The `.blend` files are source assets. The game uses the meshes saved from them
(`*_Crate.res`, `*_Cube.res`, `*_geometry_0.res`). Importing `.blend` files needs Blender.
Without it, Godot's headless import stops with an error, so disable Blender import for
that run by appending this to `project.godot` (do not commit it):

```ini
[filesystem]

import/blender/enabled=false
```

## Continuous integration

`.github/workflows/web.yml` imports the project, runs the tests, exports the web build,
and uploads it as an artifact on every push and pull request. Pushes to `main` and manual
runs on `main` (Actions → Test and export → Run workflow) also deploy the build to GitHub
Pages, once the repository's Pages source is set to **GitHub Actions** (Settings → Pages).
Until then the deploy job is skipped with a notice.

## Layout

| Path | Contents |
| --- | --- |
| `scenes/main.tscn` | Main scene: environment, crate, contents, camera, UI |
| `scenes/mullet_ragdoll.tscn` | Fish ragdoll wrapping `mullet.tscn` |
| `scenes/replay_ui.tscn` | Replay controls and status panels |
| `scripts/main.gd` | Modes (settling, ready, live, replay), blasts, resume, reset |
| `scripts/sim_recorder.gd` | Frame capture, ring buffer, interpolation, restore |
| `scripts/crate_contents.gd` | Packs fish and ice into the crate |
| `scripts/orbit_camera.gd` | Orbit camera and click detection |
| `scripts/blast_fx.gd` | Time-driven blast effect |
| `tests/run_tests.gd` | Headless test suite |
| `crate.tscn`, `ice_cube.tscn`, `mullet.tscn` | Crate body, ice cube body, fish model |
