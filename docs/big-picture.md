# The big picture: from the console's RDNA 2 to an NVIDIA PC

*2026-12-01. Built from AMD's, NVIDIA's and Microsoft's public documentation, the open-source
Mesa drivers, and Crow-victory's own code (linked at the end). Microsoft's NDA documentation on
the console's D3D12 was not used.*

This page follows one frame from the title to the screen. For each step it gives how the
console's hardware does it, how Crow-victory turns it into D3D12 on an NVIDIA card, and what that
costs. It is the map for [more-fps-plan.md](more-fps-plan.md) (what to do, in order) and
[xbox-vs-pc-analysis.md](xbox-vs-pc-analysis.md) (console against PC, part by part).

## 1. One frame, end to end

```
 CONSOLE                                         CROW-VICTORY ON THE PC
 ───────                                         ──────────────────────
 title's x86-64 code on Zen 2 ────────────────── same code, natively, on Zen 2 (3800X)      ✓ no cost
   │ writes vertex data, constants,                │ writes into title memory (system RAM)
   │ descriptors, command data into                │
   │ ONE shared memory                             ▼
   │                                             [A] find what the title wrote            ~25 ms CPU
   │                                                 (write watch, page guards, hashes)
   │                                             [B] copy it into VRAM over PCIe          ~9 ms CPU, ~31 MB
   │                                                 (+ untile textures the title wrote)  not measured
   ▼                                               │
 D3D12.X (the title's own runtime)               [C] D3D12.X re-implemented (victory-hle/victory-gpu):
   builds GPU command packets (PM4)                  every call re-recorded into PC D3D12, title
   with almost no driver work                        addresses rewritten, descriptor heaps mirrored,
   │                                                 lists cut at memory waits              ~20-30 ms CPU
   ▼                                               ▼
 command processor reads packets                 [D] PC D3D12 runtime + NVIDIA driver       (inside C)
   │                                               ▼
   ▼                                             NVIDIA GPU runs:
 RDNA 2 runs the title's own GFX10               [E] the title's shaders translated
 machine code                                        GFX10 → DXIL → NVIDIA code            part of ~48 ms GPU
   │                                               │
   ▼                                               ▼
 GPU results readable by the CPU in place        [F] GPU results copied back over PCIe or kept in VRAM
```

Every box marked with a letter is work the console doesn't do. [A] to [D] sit on the one CPU
thread the title waits for every frame, and that's the ~55-65 ms frame time we measure. The GPU
side, [E], is about 48 ms, so it would be the limit at ~21 fps once the CPU side is fixed.

## 2. The console GPU (RDNA 2) in the parts that matter for translation

**Compute units and waves.**
- The building block is the workgroup processor (WGP, "dual compute unit").
- RDNA 2 runs **wave32 natively**, and **wave64 by issuing each instruction twice**.
- AMD's guidance: compilers usually choose wave32 for compute and vertex work, and wave64 for
  pixel shaders.

**Two kinds of registers.**
- Per-lane vector registers (VGPRs).
- Scalar registers (SGPRs) for values the same in every lane: loop counters, addresses,
  descriptors.
- A separate scalar unit and scalar cache serve them.
- Which lanes are active is a register too: EXEC, 64 bits in wave64.

**Descriptors are plain memory.**
- A buffer descriptor (V#) is a 128-bit block holding address, size and stride. Image
  descriptors (T#) and samplers (S#) are blocks of the same kind.
- A shader **loads them from memory with scalar loads**, from addresses it was handed or
  computed.
- So "binding" on the console is just writing memory, and a shader can index, choose or even
  build descriptors itself.

**Cross-lane operations.** Lanes can read each other's registers (DPP, `ds_bpermute`,
`v_readfirstlane`), and ballots are 64 bits wide in wave64.

**Local data share (LDS).** Fast memory shared within a workgroup, used for stacks, reductions
and exchanges.

**Caches.** Per-CU L0 caches (vector, scalar, instruction), a graphics L1 per shader array, and a
shared L2.

**Geometry: NGG.**
- RDNA's "next-generation geometry" merges the vertex and geometry stages into a **primitive
  shader** that exports straight to the rasterizer.
- Mesh shaders map onto the same machinery.
- This title draws its geometry with mesh programs, which Crow-victory links to their pixel
  programs per host pipeline (`emit/link.rs`).

**Ray tracing.**
- Only the per-node test is hardware (`image_bvh_intersect_ray`: a ray against a box node's four
  children, or a triangle node).
- Traversal is ordinary shader code.
- This title builds and walks its structures itself, in the console's own node format
  ([fork-ray-tracing.md](fork-ray-tracing.md)).

**Command processor.** The GPU reads PM4 command packets: register writes, draws, dispatches, and
waits on memory values. The graphics queue and asynchronous compute queues (ACEs) both take PM4.

**Texture layouts.** Textures live in memory in the GPU's tiled "swizzle" layouts (for example
the 64 KiB modes). Colour and depth may carry compression metadata (DCC, HTILE) that the GPU
reads directly.

**Special instructions.** Among others, int8 dot products (`v_dot4_i32_i8`, used by the title's
FSR4) and packed 16-bit math (`v_pk_*`).

## 3. The PC side: D3D12 and an RTX 3060 (Ampere)

- **SMs with 32-wide warps only.** No wave64.
- **128 KB of L1/shared memory per SM**, up to 100 KB of it as shared memory. Two FP32 paths per
  core, which is why the FP32 figure doubles on paper.
- **The NVIDIA driver accepts DXIL**, never machine code. Every translated shader is compiled a
  second time by the driver.
- **Descriptors are opaque.** They live in descriptor heaps that only the API writes. A shader
  can't read a descriptor as data, and can't build one.
- **A command list can't wait on a memory value in the middle.** Waits happen between
  submissions, on fences.
- **Textures are in the driver's own layouts.** An application uploads linear data and the driver
  or copy engine places it.

## 4. Each translation, what it costs and where the room is

| RDNA 2 / console concept | D3D12 / NVIDIA has | What Crow-victory does | Cost | Room |
|---|---|---|---|---|
| One memory for CPU and GPU | Two memories, PCIe between | Shadows in VRAM; write watch and page guards find title writes; copy per submission (`shadow.rs`, `watch.rs`) | ~34 ms CPU, ~31 MB/frame | 4 KiB tracking (upstream proposal 1.1); GPU reads in place (`VICTORY_INPLACE`, built, unmeasured here); BAR for CPU-only streams; per-buffer placement (more-fps-plan C1-C3) |
| Raw GPU addresses inside data | Resources plus offsets | Title address becomes the offset in the shadow, rewritten while recording | in the 20-30 ms "rest" | Measure (A2); cache translations of repeating lists (A9) |
| Descriptors as memory, read by scalar loads | Opaque heap descriptors | Host heaps mirror title heaps slot for slot; slots remade on write and when a draw finds them changed (`descriptor/host.rs`). The translator traces each descriptor load back to a root parameter (`victory_shader::resource`) | per draw on the CPU | Reuse tables across frames (C6); fewer per-draw checks |
| PM4 built by the title's runtime, almost no driver | D3D12 command lists through runtime and driver | D3D12.X calls re-recorded into host lists | ~20-30 ms CPU with the above | Same as above; take recording off the title's critical path (C5) |
| Waits on memory values inside command buffers | Fences between submissions | Lists cut at each wait and submitted in parts; tables remade after the cut (`VICTORY_CUT_TABLES`) | more submissions, CPU and GPU bubbles | Count cuts per frame first |
| Wave64 shaders, 64-bit EXEC and ballots | 32-wide warps | Wave64 run as paired lanes; EXEC removed into per-lane booleans (`victory_shader::structure`) | GPU time: registers, instructions | Upstream topic 2: wave64-to-wave32 conversion where safe, uniform registers, 16-bit ops |
| Scalar unit / SGPRs | Uniform datapath, used where the compiler can prove uniformity | Values the scalar unit held become per-lane DXIL unless proven uniform | GPU time | Promote proven-uniform values (`WaveReadLaneFirst`, upstream 2.2) |
| NGG primitive and mesh shaders | D3D12 mesh shaders (outputs capped at 32 KiB) | Mesh program and pixel program linked per host pipeline (`emit/link.rs`) | pipeline count, compile time, some GPU time | Fix the precompiled-pipeline layout (0x1c8); fewer variants |
| Tiled textures the title writes (streamed pages, movies, glyphs) | Linear upload, driver places it | **Untiled on the CPU**, the whole texture when any page changed; memory that can't be watched is hashed at every submission that samples it (`texture.rs`) | CPU, not measured; grows when moving | Untile only changed pages; untile on the GPU with a compute shader; measure first (A8) |
| BCPack and zlib in the hardware decompression block | Nothing equivalent | CPU decoder (`bcpack.rs`, DirectStorage stand-in) | CPU while streaming (Microsoft: more than 4 Zen 2 cores' worth at full rate) | Off the critical path; GPU decode later |
| Ray tracing: hardware node test, software traversal | DXR (doesn't fit a title-built BVH) | The title's builder and traversal shaders translated; the node test emulated. The launcher uses a lighting estimate instead (`VICTORY_AMBIENT`) | real RT about +40 ms GPU (upstream, on another PC) | GPU-side work, after the CPU |
| int8 dot products (`v_dot4`) | DXIL `Dot4AddI8Packed` | Translated; the title's FSR4 took 13.1 ms | done: `quality-amd` swaps it for AMD FSR | Similar swaps for other heavy title passes `VICTORY_EVENT_TIMES` finds |
| GPU writes the CPU then reads | Read-back over PCIe | Copy back, or keep in VRAM (`VICTORY_GPU_RESIDENT`, `VICTORY_WC_NO_BACK`) | ~15 ms copy-back (measured before the defaults) | Placement policy; copy queue |

## 5. What the big picture says to do

1. **The CPU side first, because it's the frame time.** Memory emulation [A][B] and
   re-recording [C] are ~55-65 ms of CPU against ~48 ms of GPU. Nothing on the GPU side shows
   up in fps until the CPU side falls below ~48 ms.
2. **Within the CPU side, the memory emulation is the biggest and best understood part.**
   - Track and copy in 4 KiB units, not 64 KiB.
   - Let the GPU read some title memory in place: already built, it only needs measuring on this PC.
   - Stop untiling and hashing whole textures for small changes.
3. **Then the recording.** Measure what repeats frame to frame, and stop re-translating it.
   Prepare frame N+1 on other cores, so the title's thread no longer waits for ours.
4. **Then the GPU:** wave64, uniform values and 16-bit packing in translated shaders, the
   costliest passes first, and real ray tracing as a GPU-budget question.

Everything starts with the measurements in more-fps-plan.md (A1-A9), because several of these
costs haven't been measured on this PC yet.

## Sources

RDNA 2 and AMD GPUs:
- [AMD RDNA 2 Instruction Set Architecture reference guide (PDF)](https://www.amd.com/system/files/TechDocs/rdna2-shader-instruction-set-architecture.pdf), [GPUOpen announcement](https://gpuopen.com/rdna2-isa-available/), [LLVM GFX10.3 (RDNA 2) instruction syntax](https://rocm.docs.amd.com/projects/llvm-project/en/latest/reference/AMDGPU/AMDGPUAsmGFX1030.html)
- [AMD RDNA architecture whitepaper](https://techPowerUp.com/gpu-specs/docs/amd-rdna-whitepaper.pdf), [GPUOpen RDNA architecture deck](https://gpuopen.com/download/RDNA_Architecture_public.pdf), [Optimizing for the Radeon RDNA architecture (slides)](https://gpuopen.com/wp-content/uploads/slides/GPUOpen_Let’sBuild2020_Optimizing%20for%20the%20Radeon%20RDNA%20Architecture.pdf), [GPUOpen: occupancy explained](https://gpuopen.com/learn/occupancy-explained/), [ROCm GPU specs](https://rocm.docs.amd.com/en/docs-7.0.0/reference/gpu-arch-specs.html)
- Geometry: [GPUOpen: from vertex shader to mesh shader (NGG)](https://gpuopen.com/learn/mesh-shaders-on-rdna-graphics-cards/), [GDC 2024: mesh shaders on RDNA 3](https://gpuopen.com/gdc-presentations/2024/GDC2024_Mesh_Shaders_in_AMD_RDNA_3_Architecture.pdf), [Phoronix: NGG on RDNA 2](https://www.phoronix.com/news/NGG-Culling-Enabled-GFX-10.3)
- Descriptors: [LLVM AMDGPU operand docs (buffer resource constants)](https://llvm.org/docs/AMDGPU/gfx950_operands.html), [Vega ISA (texture resource and sampler descriptors)](https://cgmb-rocm-docs.readthedocs.io/en/latest/GCN_ISA_Manuals/testdocbook.html), [LLVM AMDGPU usage guide](https://releases.llvm.org/9.0.1/docs/AMDGPUUsage.html)
- Command processor and queues: [Mesa RADV driver docs](https://docs.mesa3d.org/drivers/radv.html), [ROCm: command processor](https://rocm.docs.amd.com/projects/rocprofiler-compute/en/docs-7.2.3/conceptual/command-processor.html), [ROCm: hardware implementation](https://rocmdocs.amd.com/projects/HIP/en/latest/understand/hardware_implementation.html)
- Texture layouts and metadata: [Mesa ac_surface.h](https://fuchsia.googlesource.com/third_party/mesa/+/main/src/amd/common/ac_surface.h), [Mesa addrlib interface](https://fuchsia.googlesource.com/third_party/mesa/+/main/src/amd/addrlib/inc/addrinterface.h)
- Ray tracing instruction: [X.Org talk on RADV ray tracing (slides)](https://indico.freedesktop.org/event/2/contributions/62/attachments/53/77/slowest-raytracer.pdf), [Blender: RDNA 2 hardware intersection](https://projects.blender.org/blender/blender/issues/82557)

NVIDIA Ampere:
- [NVIDIA Ampere GA102 architecture whitepaper](https://images.nvidia.com/aem-dam/en-zz/Solutions/geforce/ampere/pdf/NVIDIA-ampere-GA102-GPU-Architecture-Whitepaper-V1.pdf), [Ampere tuning guide](https://docs.nvidia.com/cuda/archive/11.2.2/ampere-tuning-guide/index.html), [Illinois course notes on GA102](https://courses.grainger.illinois.edu/cs433/fa2022/projects/Nvidia-Ampere-GA102.pdf)

The console and the PC: see the sources of [xbox-vs-pc-analysis.md](xbox-vs-pc-analysis.md).

Crow-victory: [architecture.md](architecture.md), [fork-ray-tracing.md](fork-ray-tracing.md),
[external-rd-roadmap.md](external-rd-roadmap.md), `crates/victory-gpu/src/{shadow,watch,texture,inplace,gpu_owned}.rs`,
`crates/victory-gpu/src/descriptor/host.rs`, `crates/victory-shader/src/{structure,resource}.rs`,
`crates/victory-shader/src/emit/link.rs`, `crates/victory-formats/src/bcpack.rs`.
