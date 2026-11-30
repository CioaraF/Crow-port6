# Performance notes: how to profile, where a frame goes, what to do next

*The plan built on these notes, with the analysis steps and code changes in order: [more-fps-plan.md](more-fps-plan.md).*

The state on 2026-12-01, on the [tested PC](tested-pc.md) (RTX 3060 / Ryzen 7 3800X), Series S,
1280 x 720 with AMD FSR to 1080p, frame generation off: **about 15.6-16 fps rendered, CPU-bound.**
This page is for whoever picks the work up.

## How to profile

| Tool | How | What it tells you |
|---|---|---|
| Window title | always on | fps, frame time, draws per frame, GPU 3D busy %, memory |
| F3 HUD | in the game | frame pacing percentiles, VRAM local/budget/shared, commit headroom, pipeline counters |
| The log's frame line | `VICTORY_FPS_LINE=1` (the bench settings set it) | about once a second: per-frame CPU timers of the submitting thread (refreshes, flushes, write by range, the GPU-copy planning parts) |
| GPU time per pipeline | `--set VICTORY_EVENT_TIMES=1` | per frame: GPU time of title draws, title dispatches, the layer's own work, and the 40 costliest pipeline runs with their shader hashes |
| Title events | `--set VICTORY_TITLE_EVENTS=1` with the above | the title's own event markers, timed (the retail title emits none: `title_events: 0 begun`) |
| Benchmark harness | [tools/bench](../tools/bench/README.md) | hands-off A/B runs with screenshots and a summary line |
| Diagnostics build | `--profile diag --features diagnostics` | frame capture and replay ([replay.md](replay.md)), crash dumps, D3D12 debug layer, more logs |

Logs are in `<data root>\home\logs\crow-victory-play-*.log` (the bench's in `testhome\logs`).

Reading the first question right saves the most time: **is the GPU or the CPU the limit?**
- If the window title's `gpu 3D` is above about 90 %, the GPU is the limit. Use
  `VICTORY_EVENT_TIMES=1` to find the costly pipeline.
- If it is clearly lower, the submitting thread is the limit. Use the frame line's CPU timers.

A CPU saving only shows in fps when the CPU is the limit, and the same goes for the GPU.

`VICTORY_EVENT_TIMES` adds queries and a readback every list. Leave it off for fps comparisons.

## Where a frame goes now

**GPU** (`VICTORY_EVENT_TIMES=1`): title dispatches about 20 ms, title draws about 21 ms, the
layer's own work about 1.4 ms. The title's FSR4 upscaler (compute `8e614708143ef917`, 13.1 ms)
is gone with `quality-amd`. The GPU is about 78 % busy.

**CPU**: the submitting thread takes about 55-65 ms a frame, which is the frame time:

| Part | ms a frame | Code |
|---|---|---|
| Refreshes of GPU copies of title memory | ~15 | `crates/victory-gpu/src/host.rs`: `refresh_textures`, `flush_all`, `title_written`, `title_written_in` |
| Write watch | ~9.6 | `crates/victory-gpu/src/watch.rs` (`GetWriteWatch`), dirty pages fed by `victory-hle` xmem |
| Planning the GPU-copy passes | ~9.4 | `Host::card_before` in `host.rs` |
| of which taking the bytes (~31 MB a frame) | 4.3 | `crates/victory-gpu/src/host/send.rs`: `take` |
| of which recording the copy list (~2,300 ranges) | 3.7 | `card_before`, after `take` |
| of which gathering what changed | ~0.5 | `crates/victory-gpu/src/shadow.rs`: `card_dirty` |
| Recording the title's lists, descriptors, submits | the rest | `draw.rs`, `descriptor/host.rs`, `host.rs` |

The title's render thread waits for this thread every frame. That's why more cores don't help:
the work of one frame runs mostly on one thread.

## What to try next, best first

These are ideas with the evidence behind them. **None of them is started.** Put each behind a
`VICTORY_...` switch, off by default, and A/B it with the bench harness and screenshots: a stale
GPU copy shows up as a missing or wrong texture, not as a crash.

### 1. Cheaper "is this copy up to date?" checks (refreshes, ~15 ms)

Each submission checks the GPU copies its lists use against title writes since the last refresh,
copy by copy. Most copies haven't changed since the last frame.

**Idea:** a per-copy write generation (a counter bumped wherever a write is recorded, in
`Shadow::writing` and in the write-watch harvest). A check whose generation hasn't moved since
the last refresh is skipped without walking ranges.

**Risk:** a write path that doesn't bump the counter. CPU writes are found only through the
write watch, so the harvest must bump it too.

Write by range (already in) showed how much this area gives: 31.8 to 21.7 ms and 10.3 to 12.0 fps.

### 2. Write watch (~9.6 ms)

`GetWriteWatch` is called per watched region every frame. Ideas:
- skip regions the GPU owns (Class 2 GPU-resident tracking, `gpu_owned.rs`, already knows them);
- merge calls;
- harvest on a helper thread while the previous frame is still being submitted, keeping the
  reset ordered with the title's writes.

### 3. Fewer bytes and ranges in the GPU-copy planning (~9.4 ms)

Taking 31 MB a frame into the upload heap is bound by the PCIe bus. More threads made it slower
(`VICTORY_SEND_WIDE_KB`, rejected). Ideas:
- **send fewer bytes:** finer dirty ranges, and skip ranges whose contents didn't change. A hash
  compare exists: `VICTORY_CARD_REHASH_RUNS`, on in the launcher. See whether it covers the big
  ranges.
- **record fewer copies:** merge adjacent or near ranges, so ~2,300 `CopyBufferRegion` calls
  become fewer and larger.

### 4. Prepare the next frame on other cores (structural)

The biggest gain, and the biggest job: while frame N is being submitted, the checks and copy
planning of frame N+1 run on other cores into their own staging, and the submitting thread only
records and submits.

It needs a clear model of who owns each staging buffer and which fence frees it. It also has to
handle title writes that land between planning and submitting: the write watch and write by range
already give the ranges to re-check.

### 5. The title's precompiled graphics pipelines

`shaders --index-only` builds an index of the title's precompiled pipelines. Most graphics
pipelines (slot `0x1c8`) fail to load with the 13-word layout, with "no vertex or mesh program",
and are built on the fly instead. That costs first-sight stutter and preload time. The 33-word
layout (`VICTORY_NATIVE_GRAPHICS_WORDS=33`) loads them but breaks the picture. The right layout
is somewhere in between and still to be found.

### 6. Not measured yet

- Outdoor, street and driving scenes. The bench save starts indoors, and scripted walking
  (`tools/bench/Start-Explore.ps1`, keys file) hasn't yet reached the street.
- The 960 x 540 and 1113 x 626 AMD FSR pictures on this base, in detail.
- DLSS on the RTX 3060 in this fork.
- The Series X profile.

## Lessons from the measurements

- The same build varies ±5 % between runs of this scene. A difference under that needs both
  configurations run twice, compared within the same draw-count band.
- Copying memory on more threads didn't help: writes across the bus don't scale, and waking
  helpers costs time.
- The title's FSR4 runs int8 dot products (`v_dot4c_i32_i8`, DXIL `Dot4AddI8Packed`). That
  costs 13 ms a frame on Ampere, so AMD's PC FSR at the same resolution wins.
- Upstream's findings on an RX 7900 XTX, some of which carry over: [findings.md](findings.md).
