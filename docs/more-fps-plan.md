# More fps: memory, PCIe and CPU/GPU overlap

**Status (2026-12-01): plan only. Nothing here is implemented yet.** The order of work is:
analysis first (phase 1: measure, no behaviour change), then code (phase 2), one switch at a
time.

This plan takes the techniques in the GTAC project's development notes on unified memory and
CPU/GPU optimisation, and maps each one onto Crow-victory's code and measurements. Some already
exist here, some are the next steps, and some don't apply to how Crow-victory works. Why the
translation, not the hardware, is the limit, and how the console does each part of the work:
[xbox-vs-pc-analysis.md](xbox-vs-pc-analysis.md).

## Where we start

On the [tested PC](tested-pc.md) (RTX 3060 12 GB, Ryzen 7 3800X, Resizable BAR on), Series S,
1280 x 720 with AMD FSR to 1080p, frame generation off: **~15.6-16 fps rendered**. The GPU is 78 %
busy. **The CPU is the limit:** the submitting thread takes ~55-65 ms a frame
([performance-notes.md](performance-notes.md)):

| Submitting thread, per frame | ms | What it is |
|---|---|---|
| Refreshes of GPU copies of title memory | ~15 | bringing VRAM copies up to date with what the title's CPU code wrote |
| Write watch | ~9.6 | asking Windows which pages of title memory were written |
| Planning the GPU-copy passes | ~9.4 | of which 4.3 ms taking ~31 MB of bytes, 3.7 ms recording ~2,300 copy ranges |
| Recording the title's lists, descriptors, submits | the rest | not broken down yet |

About **34 ms of the 55-65 ms is the cost of emulating the console's unified memory.**

## The problem: unified memory on a PC

On the console, CPU and GPU share one memory. The title's CPU code writes vertex data, constants
and other buffers, and the GPU reads them in place. On a PC, the GPU's memory (VRAM) is on the far
side of the PCIe bus.

Crow-victory (from Whiplash and VIctory) handles it like this (`crates/victory-gpu/src/shadow.rs`):

1. **Title memory stays in system RAM**, where the title's CPU code reads and writes it at
   full speed.
2. A title buffer that the GPU uses gets a **persistent host copy** (a "shadow") on first use.
3. **Before each submission**, the ranges it reads are brought up to date from title memory. The
   copy covers the pages the title wrote since the last copy, found by the **write watch**
   (`crates/victory-gpu/src/watch.rs`) at **64 KiB granularity** (`watch::PAGE`, `shadow::PIECE`).
4. **Ranges the GPU writes go back** to title memory after the submission, unless they are known
   to stay on the GPU:
   - `VICTORY_GPU_RESIDENT=1` keeps GPU-written 64 KiB pieces in VRAM, and a CPU touch pulls
     them back on demand (`gpu_owned.rs`);
   - `VICTORY_WC_NO_BACK=1` keeps GPU writes to write-combined copies on the GPU.

This is the same split GTAC describes: CPU data in system RAM, GPU data in VRAM, PCIe only for
what has to cross. What it costs us is the bookkeeping and the bytes of step 3, every frame.

## GTAC's techniques, against Crow-victory today

| GTAC technique | Crow-victory today | Gap |
|---|---|---|
| Keep CPU resources in system RAM, GPU resources in VRAM | Shadows, plus GPU-resident pieces (`VICTORY_GPU_RESIDENT=1`, on) and `VICTORY_WC_NO_BACK=1` (on) | ~31 MB a frame still crosses PCIe; we don't know yet which buffers it is, or how much of it actually changed |
| Reduce reliance on PCIe instead of fighting it | Write by range (on); `VICTORY_CARD_REHASH_RUNS=1` (on) skips ranges whose hash didn't change | 64 KiB tracking may copy up to 16x more than the 4 KiB pages Windows reports as written (to verify) |
| D3D12 Memory Allocator | Own pools: `pool.rs`, `sparse_buf.rs`, `residency.rs` (VRAM budget, OS-commit aware) | None needed: D3D12MA is a C++ library doing what our pools already do |
| Asynchronous resource streaming | Texture streaming (`VICTORY_TEXTURE_POOL`, `TEXTURE_STAGE_MS`, `TEXTURE_NO_WAIT`); `VICTORY_UPLOAD_AHEAD=1` (on) sends title bytes ahead of the lists | Shadow refreshes are still planned on the submitting thread, inside the frame |
| Persistent upload buffers | Shadows are persistent; upload staging is pooled; Resizable BAR (`D3D12_HEAP_TYPE_GPU_UPLOAD`) is used for some buffers (`pool.rs`, `Host::mapped_card_memory`) | Not used for the buffers the title rewrites every frame |
| Dedicated copy queues | Copy queues exist, for example the relay's read-backs (`Host::make_relay_fetch`, `VICTORY_RELAY_COPY=1`) | To check: which queue the per-submission refresh copies run on. A copy queue saves GPU time, but the GPU isn't our limit now |
| Keep textures, geometry and RT structures in VRAM | Textures and BVHs are host resources in VRAM; geometry and constants are shadows | Per-frame CPU-written geometry and constants are the bytes that cross |
| CPU prepares the next frames while the GPU renders | `VICTORY_RELAY=2` (on): several submissions in flight; a submission waits only for the flights it depends on | The title's render thread still waits for our submitting thread each frame. Preparing frame N+1 on other cores isn't built |
| Intel VTune (CPU hotspots) | Frame-line CPU timers (release); `VICTORY_TIMELINE` (diagnostics build): a Chrome trace with every wait and the wake-up that ended it | No sampling profile of the submitting thread yet. On a Ryzen, use AMD uProf or Windows Performance Recorder: VTune's hardware sampling is Intel-only |
| LLVM to optimise recompiled code | **Doesn't apply:** the title's x86-64 code runs natively, not recompiled. Our own Rust code is already LLVM-compiled | Compiler options we haven't tried: AVX2 target (`x86-64-v3`, which the README already requires), profile-guided optimisation, fat LTO |
| oneTBB (more cores) | Helper pools (`WIDE_THREADS`, `MAP_THREADS`, `JOIN_PARTS`) | `WIDE_THREADS=6` measured no gain: the frame's work is serial by dependency, not short of threads |
| PIX and Nsight Graphics | `VICTORY_EVENT_TIMES=1`: GPU time per pipeline in the release build; pass markers (`BeginEvent`/`EndEvent`) | Nsight Systems (CPU and GPU on one timeline) not tried |
| Reuse descriptor tables | Host heaps mirror the title's; a slot is remade only when the title wrote it or a draw finds it changed (`descriptor/host.rs`); `VICTORY_CUT_TABLES=1` | Cost unknown: inside the unmeasured "rest" of the submitting thread |
| Cache shader pipelines | Pipeline library on disk (`pipeline/library.rs`), pipelines started early, `preload`, `VICTORY_ASYNC_PSO_SAVE=1` | The title's precompiled graphics pipelines (`0x1c8`) mostly fail to load (13-word layout). That causes first-sight stutter, not lower average fps |
| Stop threads waiting on each other needlessly | `VICTORY_HELPER_PRIORITY=1`, `PASSES_HOT=0` (measured) | No timeline of the house scene has been read for the submitting and render threads' waits yet |

## Phase 1: analysis (measure, change nothing)

Each step adds logging or runs a profiler. Off by default, no change in behaviour. Each answers
one question that decides phase 2.

| # | What | Answers | Tool |
|---|---|---|---|
| A1 | **Bytes per buffer:** for the ~31 MB a frame, the top 20 shadows by bytes sent, with each one's 64 KiB pieces sent against the 4 KiB pages actually written (Windows' write watch reports 4 KiB pages) | Which buffers cross PCIe every frame, and how much of it is over-copy from 64 KiB tracking. Decides C1 and C2 | New log lines behind e.g. `VICTORY_UPLOAD_STATS=1` |
| A2 | **Split the rest of the submitting thread:** descriptor tables, list recording, root signatures, submit | Whether descriptor reuse (C6) is worth doing | Timers like `CARD_BEFORE` in `host.rs` |
| A3 | **A sampling profile** of the release build in the house scene | The hottest functions of the submitting thread, below our own timers | Windows Performance Recorder + WPA, or AMD uProf. The release profile keeps line tables, so symbols resolve |
| A4 | **A timeline of 3 frames** in the house scene | Every wait of the submitting thread and the title's render thread, and who ends it. Decides C5 | Diagnostics build, `VICTORY_TIMELINE=60,3,<file>`, read in Perfetto |
| A5 | **Which queue the refresh copies run on**, and whether the GPU waits for them | Whether a copy queue (C7) would overlap anything | Code reading, plus `VICTORY_EVENT_TIMES=1` (the "ours" kinds) |
| A6 | **CPU and GPU on one timeline** | How much the GPU idles while the CPU prepares | Nsight Systems on the release build |
| A7 | **In-place title memory on this PC:** `VICTORY_INPLACE_PROBE=1`, then `VICTORY_INPLACE=1` (the title's private memory read by the GPU where it is, no copy) against the base, in the house scene | Whether the GPU reading across PCIe beats tracking and copying on an RTX 3060. Already built, off, never measured here. Decides C2 and the placement policy | Bench harness: an existing switch, no new code |
| A8 | **CPU cost of streaming while moving:** BCPack decoding and texture uploads, in a scene where the player walks (keys file) | Whether decompression, which the console does in hardware, takes frame time from the title's threads | Frame-line timers or a sampling profile, with `Start-Explore.ps1` |
| A9 | **How much the title's command lists repeat** from frame to frame (same pipelines, tables, addresses) | Whether caching translated command work (C6 and beyond) can pay | New log lines: hashes of each list's translated content |

## Phase 2: code changes, ranked by what they can save

Each change goes behind its own `VICTORY_...` switch, off by default. It's measured with the
bench harness (base first and last, same draw-count band, screenshots side by side) and turned on
in the launcher only if it is faster with the same picture.

| # | Change | Targets | Depends on | Risk |
|---|---|---|---|---|
| C1 | **Finer copies:** send the written 4 KiB pages inside a 64 KiB piece, not the whole piece, at least for the hottest buffers | The 31 MB a frame (4.3 ms taking bytes) and the GPU's copy work | A1 shows real over-copy | More ranges to record (3.7 ms today): merge nearby pages |
| C2 | **Hot CPU-written buffers in place or in BAR memory:** for buffers the title rewrites every frame and the GPU only reads, either let the GPU read them in place (`VICTORY_INPLACE`, A7) or keep the host copy in CPU-visible VRAM (`GPU_UPLOAD`) and write the changed bytes straight there, sequentially | The tracking, the staging copy and part of the copy list | A1 names the buffers; A7 | CPU reads from BAR memory are very slow, so only for buffers the layer never reads back. **Never** for buffers the GPU writes: upstream's Trap T4a (UAVs on `GPU_UPLOAD`: 26.9 GB of uncached read-backs, missing hair), external-rd-roadmap.md |
| C3 | **Write generations for refresh checks:** a counter per shadow bumped wherever a write is recorded; a check whose counter hasn't moved is skipped | Refreshes, ~15 ms | | A write path that doesn't bump the counter leaves a stale copy: wrong or missing textures |
| C4 | **Cheaper write watch:** skip regions the GPU owns, merge calls, harvest on a helper thread while the previous frame submits | Write watch, ~9.6 ms | A3 | The reset must stay ordered with the title's writes |
| C5 | **Prepare frame N+1 on other cores:** refresh checks and copy planning run ahead, into their own staging, while frame N is submitted | Takes most of C1-C4's remaining cost off the critical path | C3, A4 | Largest change: ownership of staging buffers and fences, and late title writes |
| C6 | **Descriptor tables reused across frames** by content | Part of the "rest" | A2 shows it's significant | Stale descriptors if the title rewrites a slot unseen |
| C7 | **Refresh copies on a copy queue**, overlapping the GPU's graphics work | GPU time, once the GPU is the limit again | A5, A6 | Cross-queue synchronisation |
| C8 | **Compiler options:** `-C target-cpu=x86-64-v3` (AVX2 is already required), fat LTO, then profile-guided optimisation of the release build | A few per cent of all CPU work, with no code change | A3 for a PGO training run | Build time; PGO needs a repeatable training run (the bench harness) |

**Expected effect:** the submitting thread is the frame time. Every millisecond C1-C4 take out
of it is a millisecond off the frame until the GPU becomes the limit again. The GPU is 78 % busy
at ~62 ms a frame, so it has about 48 ms of work a frame. CPU savings alone can therefore take us
from ~16 to about 21 fps, where the GPU becomes the limit. After that, GPU work (title
dispatches ~20 ms, draws ~21 ms) is next, using Nsight Graphics and `VICTORY_EVENT_TIMES`.

## Not taken over from GTAC

- **LLVM recompilation of the title's code:** the title's x86-64 code already runs natively.
- **D3D12 Memory Allocator:** our pools already suballocate placed resources, track the budget
  and trim on pressure. Swapping them out would be a rewrite with nothing measured to gain.
- **A native 60 fps target:** not realistic on an RTX 3060 / Ryzen 7 3800X with this design.
  A realistic next target is a steady 20+ fps rendered at 720p in the house scene, then the
  street.

## How we judge a change

As in [tools/bench/README.md](../tools/bench/README.md):
- the same save and settings;
- the base run first and last;
- median fps compared within the same draw-count band;
- runs differing by under about 5 % run twice;
- screenshots compared side by side for textures, far objects, shadows and light.

Numbers go into [tested-pc.md](tested-pc.md). What we learn, including what didn't work, goes
into [performance-notes.md](performance-notes.md).
