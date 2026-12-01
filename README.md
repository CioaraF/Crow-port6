# Crow-victory

A compatibility layer that runs an Xbox Series title natively on Windows from files you supply,
tuned for a mid-range PC: an **RTX 3060 12 GB with a Ryzen 7 3800X**. It runs the title's own
x86-64 code on your processor, stands in for the console's system software, and translates the
title's GFX10 shaders to Direct3D 12 (Shader Model 6.6 DXIL).

Crow-victory is a fork of **Whiplash NVIDIA** (itself part of the VIctory family of projects).
It keeps everything Whiplash does and adds an AMD FSR upscaler path, a cheaper 720p picture,
CPU-side savings and launcher defaults measured on the PC below, a GPU profiler that works in the
release build, and an automated benchmark harness.

**This repository contains no game files, code, or assets.** You need your own copy of the
title, from your own console, on your own disk. This project is not affiliated with or endorsed
by the title's developer or publisher, or by Microsoft, NVIDIA or AMD.

---

## Status (2026-12-01)

Measured on the PC below in the Series S profile (1920 x 1080 output), FSR scale "Quality"
(1280 x 720 rendered, upscaled to 1080p), **frame generation off**. The scene is an open-world
save at the title's waking-up scene inside a house:

| Build | Rendered fps | GPU busy |
|---|---|---|
| Whiplash NVIDIA as downloaded | ~10.3 | |
| + write by range (CPU) | ~12.0 | |
| + launcher defaults measured on this PC | ~13.1 | 87 % |
| + F1 FSR scale **"1280 x 720 (AMD FSR, faster)"** | **~15.6-16** | 78 % |

With FSR 3 frame generation 2X on, the window shows about twice the rendered rate
(Balanced + 2X: 15-16.5 rendered, about 31 shown). Runs of the same scene differ by about
5 %. How it was measured, and every number behind this table: [docs/tested-pc.md](docs/tested-pc.md).

What limits it now: the GPU has time to spare. **The CPU is the limit**: the thread that prepares
each frame's GPU work takes about 55-65 ms a frame. Where that time goes and what to try next:
[docs/performance-notes.md](docs/performance-notes.md).

Known limits:
- Tested on one PC and one save (a house interior). Street and driving fps are not measured yet.
- The Series S profile is the tuned one. The Series X profile is Whiplash's and was not re-tested here.
- The title's precompiled graphics pipelines mostly fail to load with the current 13-word layout
  ("no vertex or mesh program") and are built on the fly instead. See the performance notes.

## Tested PC

| | |
|---|---|
| GPU | NVIDIA GeForce RTX 3060, 12 GB, driver 621.24, PCIe 4.0 x16 |
| CPU | AMD Ryzen 7 3800X, 8 cores / 16 threads |
| RAM | 32 GB (4 x 8 GB), 3200 MT/s |
| Motherboard | B550 GAMING X |
| Resizable BAR | on |
| Game drive | NVMe SSD (ADATA SX8200 Pro) |
| OS | Windows 11 Pro 25H2 (build 26200) |

---

## What Crow-victory adds to Whiplash NVIDIA

Each change is behind a `VICTORY_...` switch, and the launcher (`play`) turns on the ones that
measured better. Details, numbers and commits: [docs/crow-victory-changes.md](docs/crow-victory-changes.md).

- **AMD FSR upscaler for the Series S profile** (`VICTORY_FSR_UPSCALE`). AMD's PC FidelityFX
  upscaler takes the title's upscale dispatches when DLSS is off. F1's **"FSR scale (Series S, DLSS off)"**
  row offers four choices:
  - 1280 x 720 with the game's own FSR;
  - 1280 x 720 with AMD FSR (faster);
  - 1113 x 626 with AMD FSR;
  - 960 x 540 with AMD FSR.

  FSR 3 frame generation now also runs on Series S without DLSS, and can be switched live in F1.
- **"1280 x 720 (AMD FSR, faster)"**: the title's shipping FSR4 upscaler uses int8 dot products
  and costs 13 ms of every frame on an RTX 3060. AMD's PC FSR at the same 720p costs a fraction
  of that, with a picture that looks the same side by side.
- **Write by range** (`VICTORY_WRITE_BY_RANGE`). When the title writes a known range of memory,
  only the GPU copies that range touches are refreshed, not all of them. The submitting thread
  fell from 93.5 to 69 ms a frame.
- **Launcher defaults measured on an RTX 3060 / Ryzen 7 3800X**: `VICTORY_WC_NO_BACK`,
  `VICTORY_HELPER_PRIORITY`, `VICTORY_PASSES_HOT=0`, `VICTORY_LEVELS_ON_DEMAND=0` and
  `VICTORY_TEXTURE_CATCHUP=0`.
- **GPU time per pipeline in the release build** (`VICTORY_EVENT_TIMES=1`). D3D12 timestamps
  around every pipeline run, summed per frame in the log, with the costliest runs listed. The
  title emits no PIX markers, so this is how the 13 ms upscaler was found.
- **Per-frame CPU timers** for the submitting thread's GPU-copy planning, in the log.
- **Tools**:
  - [tools/bench](tools/bench/README.md): automated, hands-off A/B benchmark runs with screenshots;
  - [tools/check.ps1](tools/check.ps1): every local check in one command;
  - [tools/get-amd-fsr.ps1](tools/get-amd-fsr.ps1): fetches AMD's signed FSR DLLs from AMD's GitHub.

---

## Requirements

- **OS:** Windows 11 x64. Windows 10 x64 also works if Microsoft's D3D12 Agility SDK
  `D3D12Core.dll` is placed in `D3D12\` beside the exe.
- **CPU:** x86-64 with AVX2. 8 cores or more recommended: the title's threads and the layer's
  helpers all run at once.
- **GPU:** Direct3D 12 with Shader Model 6.6 and mesh shaders: an NVIDIA RTX card. Only an
  RTX 3060 12 GB was tested with this fork. 8 GB cards: see
  [docs/windows-memory.md](docs/windows-memory.md).
- **RAM:** 32 GB.
- **To build:** the Rust toolchain pinned in `rust-toolchain.toml` (rustup installs it), Visual
  Studio Build Tools with the MSVC C++ tools, and a Windows 10/11 SDK.

## Build

```powershell
git clone https://github.com/CioaraF/Crow-port6.git
cd Crow-port6
cargo build --release --locked --bin crow-victory
```

The exe is `target\release\crow-victory.exe`. A diagnostics build adds frame capture and replay,
crash dumps, D3D12 debug hooks and extra profilers:
`cargo build --profile diag --locked --bin crow-victory --features diagnostics`.

## Set up and play

1. **Tell the launcher where your files are.** Create `crow-victory.local.cmd` in the repository
   folder. It is git-ignored, so it stays on your PC:
   ```bat
   set "CROW_GAME_EXE=D:\Games\MyTitle\game.exe"
   set "CROW_DATA_ROOT=D:\crow-victory-data"
   ```
   `CROW_DATA_ROOT` gets `home` (settings, logs, vendor DLLs), `cache` (shaders and pipelines) and
   `data` (saves). It must be outside the repository and outside the game folder. If it is not
   set, it defaults to `crow-victory-data` beside the repository folder.
2. **Optional: AMD FSR files** for the AMD FSR scales and FSR 3 frame generation (about 85 MB,
   from AMD's GitHub, checked by SHA-256):
   `powershell -ExecutionPolicy Bypass -File tools\get-amd-fsr.ps1`.
   NVIDIA DLSS / Streamline is also supported. Set `CROW_STREAMLINE_DIR`, or place
   `sl.interposer.dll` and friends where `crow-victory play` tells you.
3. **Make the shaders once per build.** Run `Play-Crow-Victory.cmd preload`. It makes about 27,600 pipelines, which took 35-45
   minutes on the tested PC; it resumes if interrupted.
4. **Play:** double-click `Play-Crow-Victory.cmd`. The first start of a new build restarts the
   game once by itself (a warm-up).

### Recommended settings on an RTX 3060 (F1 in the game)

| Setting | Value |
|---|---|
| Console | Series S |
| DLSS Super Resolution | Off |
| FSR scale (Series S, DLSS off) | **1280 x 720 (AMD FSR, faster)** for the best picture per frame. For more fps, use 1113 x 626 or 960 x 540 |
| Frame generation | 2X if you want smoothness (FSR 3), Off for the lowest input lag. It can be switched while playing |

Other controls: **F3** shows the performance HUD. The window title shows frame rate, frame time,
draw calls and memory. Pads: XInput and DualSense; keyboard and mouse are optional. No network
features: the title stays offline.

### Folders, variables and commands

| Variable (launcher-facing) | Effect |
|---|---|
| `CROW_GAME_EXE`, `CROW_DATA_ROOT` | Used by `Play-Crow-Victory.cmd` and `tools\bench` (see above) |
| `CROW_HOME` | Root for settings, logs and vendor DLLs (`VICTORY_HOME`) |
| `CROW_CONFIG` | A TOML config file (see `victory.example.toml`; the launcher uses `victory.toml` in the repository folder when present, git-ignored) |
| `CROW_GAME_DIR`, `CROW_CACHE_DIR`, `CROW_DATA_DIR` | Game, cache and save folders |
| `CROW_ADAPTER` | Pick a GPU by index or name substring |
| `CROW_STREAMLINE_DIR`, `CROW_FIDELITYFX_DIR` | NVIDIA Streamline / AMD FidelityFX DLL folders |
| `CROW_HEAP=system` | Use the Windows heap instead of mimalloc |
| `CROW_LOG` | Log filter (`info`, `debug`) |
| `CROW_PRELOAD=1` | Preload shaders and pipelines before starting |

Every `CROW_*` maps to the runtime's `VICTORY_*` of the same name. Runtime switches can be
added to a run with `play ... --set VICTORY_NAME=value`. Each switch is explained in a comment
where the source reads it.

```powershell
crow-victory.exe play "<game folder or exe>" --series-s   # what the launcher runs
crow-victory.exe preload "<game folder>"                  # shaders and pipelines ahead
crow-victory.exe config                                   # show the resolved folders
crow-victory.exe shaders --index-only "<game folder>"     # index of the title's precompiled pipelines
crow-victory.exe translate --validate "<game folder>"     # offline shader translation census
crow-victory.exe upscaler-check --device                  # check Streamline / DLSS DLLs
crow-victory.exe --help
```

---

## Working on it

Start with [CONTRIBUTING.md](CONTRIBUTING.md). In short:

- **Checks:** `powershell -ExecutionPolicy Bypass -File tools\check.ps1` runs format, clippy
  (both feature sets), the tests (both feature sets) and the asset policy. GitHub CI runs the same.
- **New behaviour goes behind a `VICTORY_...` switch, off by default**, and is turned on in the
  launcher only after it measures better in the game with the same picture.
- **Measure in the game, not only in tests:** [tools/bench](tools/bench/README.md) starts the
  game on a fresh copy of a save, passes the menus, samples fps for N seconds, takes screenshots
  and prints a summary line per run.
- **Where the time goes:** run with `--set VICTORY_EVENT_TIMES=1` for GPU time per pipeline. The
  log's frame line also has the CPU timers. The open problems, with pointers into the code, are in
  [docs/performance-notes.md](docs/performance-notes.md).

## Documentation

| Document | What's in it |
|---|---|
| [docs/big-picture.md](docs/big-picture.md) | **Start here for performance work:** one frame from the console's RDNA 2 to an NVIDIA PC, every translation in between, its cost and where the room is |
| [docs/crow-victory-changes.md](docs/crow-victory-changes.md) | Every change in this fork: switch, default, files, measurements, commit |
| [docs/tested-pc.md](docs/tested-pc.md) | The tested PC, the settings, the method, all measured results |
| [docs/performance-notes.md](docs/performance-notes.md) | Profiling how-to, frame-time breakdown, what was tried and rejected, what to do next |
| [docs/more-fps-plan.md](docs/more-fps-plan.md) | The plan for more fps: unified memory, PCIe and CPU/GPU overlap, mapped against GTAC's notes; analysis first, then code |
| [docs/xbox-vs-pc-analysis.md](docs/xbox-vs-pc-analysis.md) | How the console does the work (one memory, raw addresses and descriptors, its own command buffers and machine code, hardware decompression), what translating each costs on a PC, and where the rewrite should aim |
| [tools/bench/README.md](tools/bench/README.md) | The automated benchmark harness |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Building, checks, game tests, rules for changes |
| [docs/architecture.md](docs/architecture.md) | Crate boundaries and data flow |
| [docs/asset-policy.md](docs/asset-policy.md) | The zero-game-asset rule and its one exception |
| [docs/windows-memory.md](docs/windows-memory.md) | Windows commit charge, paging, 32 GB RAM / 8 GB VRAM |
| [docs/replay.md](docs/replay.md) | Frame capture and offline replay (diagnostics build) |
| [docs/findings.md](docs/findings.md) | Performance findings from the upstream projects |
| [docs/fork-ray-tracing.md](docs/fork-ray-tracing.md), [docs/native-graphics-proposal.md](docs/native-graphics-proposal.md), [docs/external-rd-roadmap.md](docs/external-rd-roadmap.md), [docs/linux-proton.md](docs/linux-proton.md) | Upstream design notes |

## Credits

- **Whiplash NVIDIA** by the Whiplash team and contributors: the base of this fork, and nearly
  all of the code here. That includes the shader compiler, D3D12 backend, HLE, residency manager,
  ray tracing, DLSS / FSR 3 interposition, F1 menu, F3 HUD and replay.
- **[VIctory-NVIDIA](https://github.com/trustno1-coder/VIctory-NVIDIA)** and **[foxhound](https://github.com/readmet3xt-lab/foxhound)**, on which Whiplash builds, and **[VIctory](https://github.com/Marvisak/VIctory)**, where it all started.
- Fixes ported from other forks are credited in their commits and in [docs/crow-victory-changes.md](docs/crow-victory-changes.md).
- Crow-victory's changes: CioaraF, with Claude (Anthropic) as coding assistant.
- AMD FidelityFX SDK (FSR upscaler and frame generation) and NVIDIA Streamline / DLSS are their
  owners' and are not included. You fetch them yourself under their licences.

## License

GPL-3.0-or-later, as Whiplash NVIDIA. See [LICENSE](LICENSE). Changes from Whiplash NVIDIA are
listed with dates in [docs/crow-victory-changes.md](docs/crow-victory-changes.md) and in the git
history: the branch `whiplash-base` is Whiplash NVIDIA as received, and `main` is Crow-victory.

The one non-source data file, `crates/victory-formats/src/bcpack-tables.bin` (the BCPack
texture format's constant tables), is shipped as upstream ships it and is not covered by the
repository's licence. See [docs/asset-policy.md](docs/asset-policy.md).
