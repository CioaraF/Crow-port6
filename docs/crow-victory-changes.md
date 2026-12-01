# What Crow-victory changes in Whiplash NVIDIA

Crow-victory starts from Whiplash NVIDIA as received on 2026-11-30 (branch `whiplash-base`). This
file lists every change made since then, as the GPL asks of a modified version. Each entry gives
the switch, its default in the launcher (`crow-victory play`), the files, and what it measured on
the [tested PC](tested-pc.md).

All numbers come from the Series S profile on an open-world save, at the title's waking-up scene
inside a house. Runs of that scene differ by about 5 %, so each comparison was made between runs
with the same draw counts.

| Date | Change | Switch | Launcher default |
|---|---|---|---|
| 2026-11-30 | [AMD FSR upscaler on Series S; FSR 3 frame generation without DLSS](#amd-fsr-upscaler-on-series-s) | `VICTORY_FSR_UPSCALE` | on for the AMD FSR scales |
| 2026-11-30 | [Write by range](#write-by-range) | `VICTORY_WRITE_BY_RANGE` | on |
| 2026-11-30 | [Launcher defaults measured on an RTX 3060](#launcher-defaults-measured-on-an-rtx-3060) | several | as listed |
| 2026-11-30 | [GPU time per pipeline in the release build](#gpu-time-per-pipeline-in-the-release-build) | `VICTORY_EVENT_TIMES` | off |
| 2026-11-30 | [F1 FSR scale "1280 x 720 (AMD FSR, faster)"](#f1-fsr-scale-1280-x-720-amd-fsr-faster) | `--fsr quality-amd` | user's choice |
| 2026-11-30 | [CPU timers for the GPU-copy planning; `VICTORY_SEND_WIDE_KB`](#cpu-timers-for-the-gpu-copy-planning) | `VICTORY_SEND_WIDE_KB` | off |
| 2026-12-01 | [Renamed to Crow-victory; launcher, tools and docs](#renamed-to-crow-victory) | `CROW_*` | |
| 2026-12-02 | [The sea renders again: precompiled pipelines off](#the-sea-renders-again) | `VICTORY_PRECOMPILED` | `0` |
| 2026-12-02 | [Water fixes from foxhound](#water-fixes-from-foxhound) | `VICTORY_UNORDERED_NOW_KB`, `VICTORY_WATER_*` | on (as foxhound) |
| 2026-12-02 | [BCPack BC7 dictionary fix](#bcpack-bc7-dictionary-fix) | `VICTORY_BCPACK_BC7_FIX` | off (to test) |
| 2026-12-02 | [Dead ray-tracing passes left out](#dead-ray-tracing-passes-left-out) | `VICTORY_RT_SKIP_DEAD`, `VICTORY_RT_SKIP_GATHER_COPY` | off (to measure) |
| 2026-12-02 | [Measurement switches](#measurement-switches) | `VICTORY_SPAN_TIMES`, `VICTORY_UPLOAD_STATS` | off |

---

## AMD FSR upscaler on Series S

*Ported from the author's earlier VIctory-based build. Commit "Series S game FSR with AMD's PC upscaler".*

The title's own FidelityFX upscaling accepts only a 1280 x 720 scene: at 960 x 540 it divides
by zero and the title stops (`0xc0000094`). Without DLSS, the Series S profile was therefore stuck
at 720p.

- `VICTORY_FSR_UPSCALE=1`: AMD's PC FidelityFX upscaler (`amd_fidelityfx_upscaler_dx12.dll`)
  takes the title's upscale dispatches where DLSS does not. The FidelityFX HLE clamps the
  title's context; `Taken::Fsr` joins `Taken::Dlss` as a path that returns OK to the title.
- F1 row **"FSR scale (Series S, DLSS off)"** and `play --fsr`, both stored as
  `VICTORY_MENU_FSR`:

  | Value | Picture |
  |---|---|
  | `quality` | 1280 x 720, the game's own FSR |
  | `quality-amd` | 1280 x 720, AMD FSR (added later) |
  | `balanced` | 1113 x 626, AMD FSR |
  | `performance` | 960 x 540, AMD FSR |

  The row is hidden in the Series X profile.
- FSR 3 frame generation runs on Series S without DLSS (it used to need DLSS there).
  `VICTORY_FRAMEGEN_CYCLE` also works with FSR 3 frame generation, so frame generation can be
  switched live from F1.
- The log gets per-frame camera lines of the FSR upscaling.

Files: `crates/victory-gpu/src/streamline/fsr.rs` (`UPSCALER`, `init`, `upscaling`, `upscale`),
`crates/victory-gpu/src/streamline.rs` (`Taken::Fsr`, `evaluate_fsr`, `cycle_framegen`),
`crates/victory-hle/src/modules/fidelityfx.rs`, `crates/victory-gpu/src/host/menu.rs`,
`apps/victory/src/play.rs` (`FSR_MODES`), `apps/victory/src/run.rs`.

## Write by range

*Ported from the earlier build. Commit "Write by range".*

The layer keeps GPU copies of title memory and refreshes them when the title writes. Before, any
step that wrote title memory (a buffer copy, a copy into place) flushed **every** waiting
refresh, and every copy stopped counting as up to date ahead. A buffer copy or a copy into place
writes a known range, though. With the switch on, only the refreshes of copies that range meets
are flushed, and only those copies are forgotten. When the range is shown through another view,
it falls back to the old full flush.

Measured with the title's own FSR, frame generation off:

| | Before | After |
|---|---|---|
| Refreshes per frame | 31.8 ms (45 flushes) | 21.7 ms (24 flushes) |
| Rendered fps | 10.3 (median 11.6) | 12.0 (median 12.2) |
| p90 frame time | 298 ms | 92 ms |

Files: `crates/victory-gpu/src/host.rs` (`title_written_in`, `write_by_range`).

## Launcher defaults measured on an RTX 3060

*Commit "Launcher defaults measured on an RTX 3060 / Ryzen 7 3800X". Set in `apps/victory/src/play.rs`.*

| Switch | Value | What it does | Measured |
|---|---|---|---|
| `VICTORY_WC_NO_BACK` | 1 | Shader writes into write-combined copies stay on the GPU instead of being copied back | 12.0 to 12.7 fps; copying back 19 to 15 ms a frame; picture the same |
| `VICTORY_HELPER_PRIORITY` | 1 | The threads the submitting thread waits for run at its priority | 3-6 ms each in its own run, a few per cent together, pictures not worse |
| `VICTORY_PASSES_HOT` | 0 | Helpers are not kept spinning awake between a submission's jobs | (as above) |
| `VICTORY_LEVELS_ON_DEMAND` | 0 | Every mip level from the start (the 12 GB card's budget holds it on Series S) | (as above) |
| `VICTORY_TEXTURE_CATCHUP` | 0 | No texture catch-up pass: sharp at once | (as above) |

Measured and **not** taken:
- `VICTORY_CARD_BUFFERS_MIN_KB=1024`: much slower, 15.2-16.5 down to 12.3-12.9 fps.
- `VICTORY_NATIVE_GRAPHICS_WORDS=33`: broken picture (blue floors, a missing character and
  mattress, stray shapes).

With these defaults, Balanced (AMD FSR from 1113 x 626) plus FSR 3 frame generation 2X gave 15.2
and 16.5 fps rendered in two runs (about 31 shown).

## GPU time per pipeline in the release build

*Commit "The card's time per pipeline run in the release build (VICTORY_EVENT_TIMES=1)". Off by default.*

The retail title emits no PIX events, so the existing pass markers say nothing about which of its
work is expensive. `VICTORY_EVENT_TIMES=1` puts D3D12 timestamp queries around:
- each run of a title command list under one pipeline;
- the layer's own work inside the title's lists (`ours: <kind>`);
- the layer's own lists (`ours list: <name>`);
- with `VICTORY_TITLE_EVENTS=1`, the title's events.

The queries are resolved when the list is reset and summed by name. The log's frame line then
prints the GPU time by kind (title draws, title dispatches, ours) and the 40 costliest runs, with
each pipeline's shader hash.

First reading (title's own FSR at 1280 x 720):
- title dispatches 35 ms a frame, title draws 21 ms, the layer's own work 1.4 ms;
- one compute program, `8e614708143ef917`, took **13.1 ms in a single dispatch** a frame;
- that program is the title's shipping FSR4 upscaler: 1,543 `v_dot4c_i32_i8` and 121
  `v_dot4_i32_i8` (int8 dot products, already lowered to DXIL `Dot4AddI8Packed`).

Files: `crates/victory-gpu/src/pass_events/times.rs` (new), `crates/victory-gpu/src/pass_events.rs`,
`crates/victory-gpu/src/host.rs` (`HostList::reset` harvests; the frame line prints).

## F1 FSR scale "1280 x 720 (AMD FSR, faster)"

*Commit "F1 FSR scale "1280 x 720 (AMD FSR, faster)" (quality-amd)".*

The same 1280 x 720 scene, with AMD's PC FSR instead of the title's FSR4. Frame generation off:

| | Title's FSR4 (`quality`) | AMD FSR (`quality-amd`) |
|---|---|---|
| Rendered fps | 13.1 | 15.6-16 |
| Title dispatches on the GPU | 35 ms | 20 ms |
| GPU busy | 87 % | 78 % |

Side-by-side screenshots look alike. `play --fsr quality-amd` sets `VICTORY_DLSS_MODE=quality`,
`VICTORY_FSR_PATH` and `VICTORY_FSR_UPSCALE`.

## CPU timers for the GPU-copy planning

*Commit "The submitting thread's part for card copies split in the log; VICTORY_SEND_WIDE_KB (off)".*

The frame line gets two new parts.

1. The submitting thread's part for GPU copies, split three ways:
   - writes through picked views declared;
   - the lists' declared writes;
   - the copy passes planned (`Host::card_before`).
2. The planning itself, split four ways:
   - what changed gathered;
   - copies made ready;
   - bytes taken (`send::take`);
   - the list recorded.

Reading with `quality-amd` and frame generation off: 9.4 ms planning. Of that, 4.3 ms is taking
the bytes (about 31 MB a frame), 3.7 ms is recording the list (about 2,300 ranges), and 0.5 ms is
gathering and readying.

`VICTORY_SEND_WIDE_KB=<n>` copies a submission's bytes on several threads once it is larger than
n KiB (unset: 4 MiB, as before). 64, 256 and 1024 KiB were measured and left off: each took the
bytes more slowly (4.9-6.3 ms against 3.4-4.3 ms a frame) and the frame rate didn't change. The
helpers' wake-ups cost time, and writes across the PCIe bus don't scale with threads.

Files: `crates/victory-gpu/src/host.rs` (`CARD_PARTS`, `CARD_BEFORE`),
`crates/victory-gpu/src/host/send.rs` (`wide_from`), `crates/victory-gpu/src/shadow.rs`
(`copy_all_over`).

## Renamed to Crow-victory

*2026-12-01.*

- The exe is `crow-victory.exe` (was `whiplash-nvidia.exe`). Its logs are `crow-victory-play-*.log`.
- Launcher-facing variables are `CROW_*` (were `WHIPLASH_*`). Each maps to the same `VICTORY_*`.
  `CROW_PRELOAD=1` replaces `WHIPLASH_PRELOAD=1`.
- `Play-Crow-Victory.cmd` replaces the PC-specific `Play-Whiplash.cmd`. It takes its paths from
  `crow-victory.local.cmd` (git-ignored).
- New `tools/`:
  - `check.ps1`: all local checks;
  - `get-amd-fsr.ps1`: AMD's FSR DLLs, checked by SHA-256;
  - `bench/`: the automated in-game benchmark harness.
- The README, this file, [tested-pc.md](tested-pc.md), [performance-notes.md](performance-notes.md),
  `CONTRIBUTING.md`, and `AGENTS.md` / `docs/agents` were rewritten for this repository.

The internal crate names (`victory-*`), the `VICTORY_*` runtime switches and the cache formats
are unchanged, so caches and settings from Whiplash NVIDIA keep working.

## The sea renders again

*2026-12-02.* At the user's beach save the sea was see-through: only the seabed and seagrass
under a green tint, no surface and no wakes. Not the water-light programs, the paired form,
texture copies or any launcher switch (each tested at the same save). The ultimate build, which
draws the water, does not make the title's precompiled pipelines (device methods 0x1c8 and
0x218) at all; Whiplash makes some of them from the title's precompiled code, and some of those
draw wrong. `VICTORY_PRECOMPILED=0` (now the launcher default): turquoise water with its
surface and wakes, 15.9 fps median against 15.5-17.4 in the other runs at that save. Still open:
which of the two methods draws wrong (`graphics` or `compute` turns one back on;
compute alone ran at 16.7-17.3 fps, its water not yet seen).

## Water fixes from foxhound

*2026-12-02.* Ports of readmet3xt-lab/foxhound 84c5514 (the water's tiled light on 32-lane
waves), 86ed737 (small writable textures get host copies with their views: the terrain's page
table, the ground beside water) and 467a5b5 (the ocean's height map tiled for the title's CPU).
Details in the commit.

## BCPack BC7 dictionary fix

*2026-12-02.* `VICTORY_BCPACK_BC7_FIX=1` reads the BC7 dictionary with all 32 index slots, as
VIctory-NVIDIA always does (f9de61c5) and El1xr offers (#374); the old reading put most BC7
blocks' indices one pixel early. Off until compared in screenshots.

## Dead ray-tracing passes left out

*2026-12-02.* `VICTORY_RT_SKIP_DEAD=1` / `VICTORY_RT_SKIP_GATHER_COPY=1`: the skinning, hair,
probe-trace, visibility-buffer and gather-copy passes that only feed ray tracing, left out while
the structure builder is off (from ScarlettPort; VI-BR-PORT measured the same on Series S). Off
until measured here.

## Measurement switches

*2026-12-02.* `VICTORY_SPAN_TIMES=1` (the release build's spans summed by name on the frame
line) and `VICTORY_UPLOAD_STATS=1` (what goes up to the card, by title buffer):
docs/more-fps-plan.md steps A1, A2 and A8.
