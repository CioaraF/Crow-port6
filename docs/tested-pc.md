# The tested PC and what it measured

Every number in this repository comes from this one PC. Numbers from another PC are welcome:
add a section of your own (same headings) in a pull request.

## Hardware and software

| | |
|---|---|
| GPU | NVIDIA GeForce RTX 3060, 12 GB GDDR6, PCIe 4.0 x16 |
| Graphics driver | 621.24 (Windows driver 32.0.16.2124) |
| CPU | AMD Ryzen 7 3800X, 8 cores / 16 threads (Zen 2) |
| RAM | 32 GB (4 x 8 GB), 3200 MT/s |
| Motherboard | B550 GAMING X |
| Resizable BAR | on |
| Game drive | NVMe SSD, ADATA SX8200 Pro |
| OS | Windows 11 Pro 25H2, build 26200 |
| Game copy | the user's own Xbox Series title files, on the NVMe drive |

## Settings for the measurements

The F1 settings, as the bench harness writes them (`tools/bench/common.ps1`, `Set-BenchSettings`):

```
VICTORY_MENU_CONSOLE=series-s      Series S profile: 1920 x 1080 output
VICTORY_MENU_DLSS=off
VICTORY_MENU_FSR=quality-amd       or quality / balanced / performance, as each table says
VICTORY_MENU_FG_TYPE=fsr
VICTORY_MENU_FRAMEGEN=0            frame generation off unless a table says 2X
VICTORY_MENU_FPS=1000              no frame cap
VICTORY_FPS_LINE=1                 the frame-rate line in the log
```

Plus the launcher defaults of the build being measured (`apps/victory/src/play.rs`). In the bench
runs, `VICTORY_WARMUP_RESTART=0`.

## Scene and method

- **Save:** a copy of a player's save in the open world. It loads at the title's waking-up
  scene inside a house: a short cutscene, then the player stands in the bedroom. Every run starts
  from a fresh copy of the same snapshot (`saves-pristine\open`).
- **Run:** [tools/bench/Measure-Run.ps1](../tools/bench/Measure-Run.ps1), hands-off. It
  starts the game, presses Enter through the title screens, and waits for the first frame with
  more than 1000 draws. Then it samples the window title every 2 s for 90-150 s, keeping samples
  from 10 s after the first scene that have more than 500 draws.
- **Compare like with like:** the cutscene isn't aligned between runs, so the same build differs
  by about ±5 % from run to run. Compare runs whose median draws per frame fall in the same band
  (4000-6000 or 6000-8500 in this scene). Run the base configuration first and last in a batch so
  drift shows. Check the screenshots for picture changes.
- **Rendered vs shown:** "rendered fps" is the game's own frames. With frame generation on, the
  window title also shows the generated rate ("frame gen N fps").

## Results

### Native picture, 1280 x 720 to 1920 x 1080, frame generation off

| Build / setting | Rendered fps | Notes |
|---|---|---|
| Whiplash NVIDIA as received, title's own FSR | 10.3 (median 11.6) | p90 298 ms |
| + write by range | 12.0 (median 12.2) | p90 92 ms; refreshes 31.8 to 21.7 ms a frame |
| + `VICTORY_WC_NO_BACK=1` | 12.7 | copying back 19 to 15 ms a frame |
| + the other launcher defaults | 13.1 | GPU 87 % busy; title's FSR4 13.1 ms of the GPU frame |
| F1 FSR scale `quality-amd` (AMD FSR at 720p) | **15.6-16** | GPU 78 % busy; picture alike in side-by-side screenshots |

### With FSR 3 frame generation 2X

| Build / setting | Rendered fps | Shown fps |
|---|---|---|
| Crow-victory, Balanced (AMD FSR from 1113 x 626) | 15.2 and 16.5 (two runs) | about 31 |
| The author's earlier VIctory-based build, same scene, Balanced | 15.8 | (picture faults: glowing eyes, a ghost neck) |

### Where a frame went (quality-amd, frame generation off)

GPU, from `VICTORY_EVENT_TIMES=1`: with the title's FSR4, title dispatches took 35 ms a frame,
title draws 21 ms and the layer's own work 1.4 ms. With AMD FSR, title dispatches dropped to
20 ms. The GPU is no longer the limit.

CPU, the submitting thread, about 55-65 ms a frame:

| Part | ms a frame |
|---|---|
| Refreshes of GPU copies of title memory | ~15 |
| Write watch (asking Windows which pages the title wrote) | ~9.6 |
| Planning the GPU-copy passes (`card_before`) | ~9.4 |
| of which taking the bytes (`send::take`, ~31 MB) | 4.3 |
| of which recording the copy list (~2,300 ranges) | 3.7 |
| The rest: recording the title's lists, descriptors, submits | the remainder |

What to do about it: [performance-notes.md](performance-notes.md).

### Switches measured and rejected

| Switch | Result |
|---|---|
| `VICTORY_CARD_BUFFERS_MIN_KB=1024` | much slower: 15.2-16.5 down to 12.3-12.9 fps |
| `VICTORY_NATIVE_GRAPHICS_WORDS=33` | broken picture: blue floors, a missing character, stray shapes |
| `VICTORY_FRONT_FAST=1` | no change beyond run-to-run noise |
| `VICTORY_REFRESH_JOIN=late` | no change |
| `VICTORY_WIDE_THREADS=6` | no change |
| `VICTORY_FRONT_FAST=1` + `REFRESH_JOIN=late` + `WIDE_THREADS=6` | no change |
| `VICTORY_SEND_WIDE_KB=64 / 256 / 1024` | taking the bytes slower (4.9-6.3 against 3.4-4.3 ms), frames the same |
