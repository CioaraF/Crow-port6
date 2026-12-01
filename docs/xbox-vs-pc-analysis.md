# How the console does the work, and what translating it costs on a PC

*See also [big-picture.md](big-picture.md): the whole path of a frame and every translation, with RDNA 2 detail.*

*Analysis, 2026-12-01. Sources: public hardware facts (linked at the end) and what Crow-victory's own
code shows about the title's behaviour. Microsoft's detailed D3D12.x documentation is open only to
members of its NDA developer program. It was not read, and nothing from it is used here.*

**The point:** this PC has the hardware to run the Series S profile at least as fast as a
Series S. What costs us the frame rate is the work of translating the console's way of doing
things into the PC's. This page lays out each difference, what Crow-victory does about it today,
what that costs, and where the rewrite should aim. The ordered work list is in
[more-fps-plan.md](more-fps-plan.md).

## 1. The hardware is not the limit

| | Xbox Series S | Xbox Series X | The tested PC |
|---|---|---|---|
| CPU | 8 Zen 2 cores, 3.6 GHz (3.4 GHz with SMT) | 8 Zen 2 cores, 3.8 GHz (3.6 GHz with SMT), fixed clock | Ryzen 7 3800X: 8 Zen 2 cores, 3.9-4.5 GHz |
| CPU cores for the game | reportedly 7 (one kept for the system) | reportedly 7 | 8, shared with Windows **and with our translation threads** |
| CPU L3 cache | reported 2 x 4 MB (sources differ) | reported 2 x 4 MB (sources differ) | 2 x 16 MB |
| GPU | RDNA 2, 20 CUs at 1.565 GHz, ~4 TFLOPS | RDNA 2, 52 CUs at 1.825 GHz, ~12 TFLOPS | RTX 3060: 28 SMs, 3,584 CUDA cores, ~12.7 TFLOPS FP32 (Ampere counts two FP32 paths per core) |
| Memory | **one** pool of 10 GB GDDR6: 8 GB at 224 GB/s + 2 GB at 56 GB/s, shared by CPU and GPU | **one** pool of 16 GB GDDR6: 10 GB at 560 GB/s + 6 GB at 336 GB/s | **two** pools: 12 GB GDDR6 at 360 GB/s on the card, 32 GB DDR4-3200 for the CPU, joined by PCIe 4.0 x16 |
| Asset decompression | hardware block, over 6 GB/s, zlib and BCPack (Microsoft: software would need more than 4 Zen 2 cores) | same | **on the CPU**: our BCPack decoder (`crates/victory-formats/src/bcpack.rs`) and the DirectStorage stand-in |

On paper, then:
- **The title's own CPU code** runs on the same core design with higher clocks and four times
  the L3. It shouldn't run slower than on the console.
- **The GPU** has three times the Series S's FP32 rate on paper (less in practice) and 60 %
  more memory bandwidth.

Yet we measure ~16 fps rendered at the Series S profile's 720p. About 34 ms of each ~62 ms frame
goes on emulating unified memory, and a further 20-30 ms on re-recording the title's GPU work.
Neither cost exists on the console. **The limit is the translation, not the parts.**

## 2. How the console does each part of the GPU work, and what we do instead

### 2.1 Memory: one pool on the console, two on the PC

**Console.** CPU and GPU use the same physical memory. The title's CPU code writes vertex data,
constants, descriptors and command buffers. The GPU reads them where they are: no copy, no
upload. At Hot Chips 2020, Microsoft said the GPU can snoop the CPU's caches (the reverse needs
software), so CPU writes are visible to the GPU cheaply.

**Crow-victory** (`shadow.rs`, `watch.rs`, `gpu_owned.rs`, `inplace.rs`):
- Title memory stays in system RAM. A buffer the GPU uses gets a copy in VRAM (a "shadow").
- What the title wrote is found in two ways:
  - **Windows' write watch**, for the title's private memory (`GetWriteWatch`, tracked in
    64 KiB units);
  - **read-only page guards** for the title's page-pool views: the first write faults (VEH), the
    block is opened read-write and marked written.
- Before each submission, the written pieces are copied into VRAM over PCIe.
- GPU-written data is either copied back after the submission, or kept in VRAM:
  `VICTORY_GPU_RESIDENT=1` keeps GPU-written 64 KiB pieces there, and a CPU touch pulls them
  back on demand.

**Cost:** ~34 ms a frame on the submitting thread (refreshes ~15, write watch ~9.6, planning the
copies ~9.4), and ~31 MB a frame across PCIe. Upstream measured the guard side on another PC:
~586 write faults a frame opening ~880 64 KiB blocks, each `VirtualProtect` costing a TLB
shootdown across cores (~5 µs), with the title's threads serialised on the guards' lock
([external-rd-roadmap.md](external-rd-roadmap.md), proposal 1.1).

**Why it is expensive:** the console's "no copy at all" becomes "find what changed, then copy
it", for every submission, at 64 KiB granularity, on the CPU thread the title waits for.

### 2.2 Addresses

**Console.** The title works with GPU virtual addresses that are its own memory addresses. It
writes them straight into descriptors, constant data and command buffers.

**Crow-victory.** A title GPU address inside a buffer becomes the same offset in that buffer's
host copy (`shadow.rs`). Every address the title put in a descriptor or command must be looked
up and rewritten while recording.

**Cost:** inside the unmeasured "rest" of the submitting thread (more-fps-plan, step A2).

### 2.3 Descriptors

**Console.** Descriptors are data the title writes into memory, like any other data.

**Crow-victory.** Host descriptor heaps mirror the title's heaps slot for slot. A slot is remade
when the title writes it (view creation, copies) **and when a draw reads it through a table and
finds it changed** (`descriptor/host.rs`). Lists cut at a memory wait remake their tables
(`VICTORY_CUT_TABLES=1`).

**Cost:** a check per table per draw on the CPU. Not measured separately yet.

### 2.4 Command buffers and the driver

**Console.** The title's graphics runtime builds the GPU's command buffers with very little
driver work in between. Microsoft has said Xbox titles cut their CPU rendering overhead by about
half once the driver part became tiny.

**Crow-victory.**
- The title's command lists are translated call by call and recorded again into PC D3D12 lists,
  with our root signature, descriptor tables and barriers. Then the PC's D3D12 runtime and the
  NVIDIA driver process them a second time.
- Where a title list waits for a value in memory (a console GPU can wait on memory mid-list), a
  PC list cannot. Crow-victory cuts the list there and submits it in parts.

**Cost:** most of the 20-30 ms "rest" of the submitting thread, plus the PC driver's time. It is
paid again every frame, although the title records nearly the same lists every frame.

### 2.5 Shaders and pipelines

**Console.** The title ships shaders already compiled to the GPU's machine code (RDNA 2 /
GFX10), many running 64 threads per wave. It also ships precompiled pipeline objects.

**Crow-victory.**
- The GFX10 machine code is translated to DXIL (`crates/victory-shader`). Wave64 code runs on
  NVIDIA's 32-wide warps as paired lanes, which costs registers and instructions.
- Then the NVIDIA driver compiles that DXIL again.
- The precompiled pipelines are indexed, but most graphics ones fail to load with the 13-word
  layout ("no vertex or mesh program").

**Cost:**
- GPU time where translated code is slower than native. The title's FSR4 upscaler took 13.1 ms a
  frame (int8 dot products) before AMD FSR replaced it.
- About 27,600 pipelines to build per build: a 35-45 minute preload.
- First-sight stutter where precompiled pipelines are refused.

### 2.6 Synchronisation and GPU results the CPU reads

**Console.** The CPU can read what the GPU wrote in the same memory, once a fence or memory value
says it is done.

**Crow-victory.** GPU-written ranges are read back across PCIe (`VICTORY_RELAY_COPY=1` does it on
a copy queue), or kept on the GPU (`VICTORY_GPU_RESIDENT`, `VICTORY_WC_NO_BACK`) and pulled back
when the CPU touches them.

**Cost:** read-backs and waits. `VICTORY_WC_NO_BACK=1` alone took copying back from 19 to 15 ms a
frame.

### 2.7 Textures: layouts and compression

**Console.** Textures arrive compressed (BCPack, zlib) and are unpacked by the hardware block on
the way from the SSD. Their layouts are the console GPU's own.

**Crow-victory.** BCPack is decoded on the CPU (`bcpack.rs`, called by the DirectStorage
stand-in in `crates/victory-hle/src/modules/dstorage.rs`), and textures are converted and
uploaded by our own streaming code.

**Cost:** CPU time while streaming, on the same 8 cores. Not measured yet. It matters more when
moving through the world than standing in the house.

### 2.8 CPU threads

**Console.** The title has about 7 cores to itself, and its threading is tuned for that.

**PC.** The title's threads share the 8 cores with our submitting thread, helpers, write-watch
and streaming work, and with Windows. Our threads are the ones the title waits for. Measured:
running the helpers at the submitting thread's priority (`VICTORY_HELPER_PRIORITY=1`) helped a
few ms; more helper threads (`VICTORY_WIDE_THREADS=6`) did nothing.

## 3. The frame, by what it emulates

| Console feature being emulated | Cost on the PC, per frame | Measured? |
|---|---|---|
| Unified memory (find what the title wrote, copy it) | ~34 ms CPU, ~31 MB over PCIe | yes |
| Command buffers, addresses, descriptors (re-recording, PC driver) | ~20-30 ms CPU | total only (split: plan step A2) |
| GPU machine code (shader translation) | part of ~48 ms GPU work | per pipeline (`VICTORY_EVENT_TIMES=1`), not against native |
| GPU results read by the CPU | ~15 ms copy-back, plus waits | partly |
| Hardware decompression | CPU time while streaming | no |

## 4. Where the rewrite should aim

In order of what is at stake. Each item feeds the analysis or code steps in
[more-fps-plan.md](more-fps-plan.md).

1. **Make the hot data behave like one memory.**
   - **Track and copy at 4 KiB, not 64 KiB.** Hash the 16 sub-pages of hot blocks, as upstream
     proposal 1.1 describes, so a small write sends 4 KiB, not 64 KiB, and hot blocks stop faulting.
   - **Let the GPU read some title memory where it is.** `VICTORY_INPLACE=1/2` already opens the
     title's private memory as a D3D12 heap and places buffers over it: no copy and no tracking,
     the GPU reads across PCIe. It is off, and was never measured on this PC.
     - Good for data the GPU reads about once a frame.
     - Bad for data read many times: PCIe is ~10x slower than VRAM.
     - Its assumptions are written in `inplace.rs`: no late waits, and the title doesn't free
       those pages.
   - **Write CPU-only streams straight into VRAM through Resizable BAR**
     (`D3D12_HEAP_TYPE_GPU_UPLOAD`, available on this PC). NVIDIA and AMD both say: only for
     data the CPU never reads back, written sequentially (memcpy-like), persistently mapped. Upstream
     learned the hard way: **never** put buffers the GPU writes (UAVs) there. That caused 26.9 GB
     of uncached read-backs and missing hair (Trap T4a in external-rd-roadmap.md).
   - **Place each buffer by how it is used**, which is GTAC's "CPU data in RAM, GPU data in VRAM":
     - CPU-only: stays in RAM;
     - GPU-only: VRAM (`gpu_owned.rs` already does it for GPU-written pieces);
     - CPU-writes-GPU-reads every frame: in place or BAR;
     - GPU-writes-CPU-reads: read back on a copy queue.

     The parts exist; a per-buffer placement policy driven by measured use doesn't yet.
2. **Stop re-translating what didn't change.** The title records almost the same command lists
   every frame. Measure how similar they are, and if they really repeat, cache the translated
   result, or parts of it: descriptor tables, address rewrites, state.
3. **Get the translation off the title's critical path.** Prepare frame N+1's memory work on
   other cores while frame N submits. That's the console's "CPU prepares upcoming frames while
   the GPU renders", which the translation layer currently breaks.
4. **Faster translated shaders**, when the GPU is the limit again: upstream's wave64-to-wave32,
   uniform-register and 16-bit proposals (external-rd-roadmap.md, topic 2), aimed at the costliest
   pipelines `VICTORY_EVENT_TIMES` lists.
5. **Decompression off the critical path, or onto the GPU**, once its cost while moving is
   measured.

## Sources

Hardware and console design (public):
- Microsoft at Hot Chips 2020 (Xbox Series X SoC): [slides](https://hc32.hotchips.org/assets/program/conference/day1/HotChips2020_GPU_Microsoft_Jeff_Andrews_v2.pdf), [Tom's Hardware](https://www.tomshardware.com/news/microsoft-xbox-series-x-architecture-deep-dive), [TechPowerUp](https://www.techpowerup.com/271115/microsoft-details-xbox-series-x-soc-drops-more-details-on-rdna2-architecture-and-zen-2-cpu-enhancements?amp)
- Xbox Series S specifications: [Windows Central](https://www.windowscentral.com/xbox-series-s-specs), [Tom's Hardware](https://www.tomshardware.com/news/xbox-series-s-specs-reveal), [AnandTech](https://www.anandtech.com/show/16217/the-xbox-series-x-review-ushering-in-next-gen/2)
- Cores available to games (secondary reports): [TweakTown](https://www.tweaktown.com/news/71272/full-xbox-series-specs-3-8ghz-zen-2-cpu-16gb-gddr6-52cu-navi-gpu/index.html), [Beyond3D](https://forum.beyond3d.com/posts/2092629/)
- Xbox Velocity Architecture (hardware decompression, BCPack): [Xbox Wire](https://news.xbox.com/en-us/2020/07/14/a-closer-look-at-xbox-velocity-architecture/), [Wccftech](https://wccftech.com/microsoft-xbox-series-x-performance-is-25-tflops-when-ray-tracing-io-rate-equal-to-13-zen-2-cores/)
- Console D3D12 CPU overhead: [GamingBolt, Microsoft on Xbox D3D12](https://gamingbolt.com/xbox-scorpios-directx-12-enhancements-and-benefits-explained-by-microsoft), [AMD/Microsoft DX12 introduction](https://de.slideshare.net/DevCentralAMD/introduction-to-dx12-by-ivan-nevraev)
- RTX 3060: [PC Gamer](https://www.pcgamer.com/nvidia-geforce-rtx-3060-12gb-review-benchmarks-zotac-twin-edge/), [TechSpot](https://www.techspot.com/specs/gpu/223291-nvidia-geforce-rtx-3060-12gb.html)

Resizable BAR / GPU upload heaps:
- [Microsoft DirectX spec: GPU upload heaps](https://microsoft.github.io/DirectX-Specs/d3d/D3D12GPUUploadHeaps.html)
- [NVIDIA: optimizing DX12 uploads with CPU-visible VRAM](https://developer.nvidia.com/blog/optimizing-dx12-resource-uploads-to-the-gpu-using-cpu-visible-vram)
- [GPUOpen: effective use of D3D12_HEAP_TYPE_GPU_UPLOAD](https://gpuopen.com/learn/using-d3d12-heap-type-gpu-upload/)

Crow-victory's own code and docs: `crates/victory-gpu/src/{shadow,watch,gpu_owned,inplace}.rs`,
`descriptor/host.rs`, `crates/victory-shader`, `crates/victory-formats/src/bcpack.rs`,
[external-rd-roadmap.md](external-rd-roadmap.md), [performance-notes.md](performance-notes.md),
[tested-pc.md](tested-pc.md).
