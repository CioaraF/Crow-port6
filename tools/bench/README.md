# Bench: hands-off measurements in the game

These scripts start the game on a fresh copy of a save, get through the title screens by
themselves, sample the frame rate from the window title, take screenshots, and print one summary
line per run. They are how every number in [docs/tested-pc.md](../../docs/tested-pc.md) was made.

They drive the real game window: keys go to the game, and screenshots are taken of the screen.
Don't use the PC while a batch runs.

## Set up once

1. Build: `cargo build --release --locked --bin crow-victory`.
2. Paths: `CROW_GAME_EXE` and `CROW_DATA_ROOT`, in the environment or in
   `crow-victory.local.cmd` at the repository root (see the main README).
3. Run `Play-Crow-Victory.cmd preload` once per build, so shaders and pipelines are ready and
   the runs measure the game, not the shader compiler.
4. **A save snapshot.** Play to the spot you want to measure and save. Then copy the whole data
   folder (`<data root>\data`) to `<data root>\saves-pristine\<name>`, for example
   `saves-pristine\open`. Every run copies the snapshot to `<data root>\testdata-<tag>` and plays
   from that copy, so the snapshot never changes. Saves are yours: never commit them.

The bench uses its own home, `<data root>\testhome`, with its own settings file and logs. Your
own F1 settings in `<data root>\home` are not touched. It shares the shader and pipeline cache,
`<data root>\cache`.

## Scripts

| Script | What it does |
|---|---|
| `Measure-Run.ps1 -Tag <t> [-Save open] [-Measure 120] [-LauncherArgs '--set VICTORY_X=1']` | One run. Prints the summary line(s). Writes `<tag>.csv`, `<tag>.log` and screenshots to `<data root>\bench-results` |
| `Run-Batch.ps1 [-Name ab] [-Fsr quality-amd] [-FrameGen 0]` | Writes the bench settings, then runs each variant in its `$runs` table (edit it), with the base first and last |
| `Start-Explore.ps1 [-Save open]` | Starts the game with a keys file and leaves it running at the first scene, to drive the character by script |
| `Save-Shot.ps1 [-Name x]` | A half-size picture of the game window, plus the window title |
| `common.ps1` | Shared: paths, window helpers, `Start-Bench`, `Set-BenchSettings` |
| `bench.cmd` | Started by `Start-Bench`; runs the exe with the bench's folders |

Run them with `powershell -NoProfile -ExecutionPolicy Bypass -File tools\bench\<script> ...`.

`Measure-Run.ps1 -FgToggleDown <row>` switches frame generation off from the F1 menu halfway
through. `<row>` is the FRAME GENERATION row counted from the top of the menu. The two halves
are reported as phases `a` and `b`, to test the live switch.

## Reading the summary line

```
a n=55  rendered fps mean 15.7 median 15.9  shown mean 0.0  ms median 63 p90 71  draws median 6120  private max 21.3 GB  gpu3D mean 78%
```

| Field | Meaning |
|---|---|
| `n` | samples (one every 2 s, from 10 s after the first scene, frames with more than 500 draws) |
| `rendered fps` | the game's own frames; `median` is 1000 / median frame time |
| `shown` | frames shown with frame generation (0: off) |
| `ms median / p90` | frame time |
| `draws median` | draw calls a frame: **compare runs only within the same band** (house interior: 4000-6000 or 6000-8500) |
| `private max` | the process's private memory |
| `gpu3D mean` | GPU busy. Near 100 %: the GPU is the limit. Lower: the CPU is |

The same configuration varies by about ±5 % between runs (the opening cutscene doesn't line up).
Run the base twice, and look at the screenshots `<tag>-a.png` and `<tag>-b.png` side by side
before calling a change faster or "the same picture".

## Driving the character

`Start-Explore.ps1` starts the game with `VICTORY_KEYS_FILE=<data root>\keys.txt`. The game reads
lines appended to that file while it runs, one per key: `<key> [<hold seconds> [<after seconds>]]`.

| Key | Action |
|---|---|
| W, A, S, D | move |
| J, L, I, K | turn the camera |
| Enter | the pad's A |

```powershell
Add-Content $env:CROW_DATA_ROOT\keys.txt 'W 3'        # walk ahead for three seconds
Add-Content $env:CROW_DATA_ROOT\keys.txt 'L 0.5 4'    # turn right for half a second, in four seconds
powershell -File tools\bench\Save-Shot.ps1 -Name street1
```
