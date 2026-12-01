# Plan: preparing textures ahead, like shaders

*2026-12-02. A plan only: nothing here is built yet.*

## The idea

Shaders are translated once (`preload`) and served from `cache_dir` at every start. Do the same
for textures: prepare them once, keep them on disk in the form the PC's GPU reads, and at run
time hand them to the GPU straight away, with no CPU work in the frame.

## Why it would help

Each texture the title streams costs CPU time today, on the same 8 cores as the title and our
submitting thread:

1. **BCPack decoding** (`crates/victory-formats/src/bcpack.rs`, called from the DirectStorage
   stand-in `crates/victory-hle/src/modules/dstorage.rs`). The console does this in hardware;
   Microsoft puts it at more than four Zen 2 cores' worth at full rate.
2. **Untiling** from the console's GPU layout (`crates/victory-gpu/src/texture.rs`, `detile`):
   the whole texture whenever any page changes.
3. **Hashing** memory that can't be watched (`texture::fingerprint`), at every submission that
   samples it.

That's playability as much as fps: streaming hitches while moving, black or blurry textures for
a moment, slow scene starts.

## What "every texture" can and can't mean

- **It can't mean all of them in memory.** The game's files are about 208 GB; the RTX 3060 has
  12 GB and the PC 32 GB. Textures still have to stream.
- **It can mean all of them prepared on disk.** Decode and untile every texture once, into
  `cache_dir`, keyed by a hash of its compressed bytes. At run time a request becomes a cache
  read: no decode, no untile.

## The design

1. **Find the textures offline.** The title's archives are its own data; the layer never parses
   RPF9 today. Two options:
   - **Record at run time (simplest, no archive code):** every BCPack stream the DirectStorage
     stand-in decodes gets its output written to the cache, keyed by the input's hash (BLAKE3 of
     the compressed bytes plus the decoder version and `VICTORY_BCPACK_BC7_FIX`). A second run
     reads the cache instead of decoding. Coverage grows as you play.
   - **Scan ahead (full coverage):** a `crow-victory textures` command that walks the archives
     like `shaders` walks the shader containers, and decodes everything once. Needs RPF9 reading
     (the community readers are MIT/GPL; read their code, port what's needed, no keys in the
     repo).
2. **Store the GPU's form.** Linear BC1-BC7 blocks per mip, exactly what `CopyTextureRegion`
   takes, so the upload is a straight copy. Optionally store them in the DirectStorage on PC
   format with GDeflate, so the GPU itself decompresses them on the way in (no CPU at all).
3. **Serve from the cache.** In `dstorage.rs`: hash the request's compressed bytes, look up the
   cache, and on a hit copy the prepared bytes to the destination; on a miss decode as today
   and store the result.
4. **Keep it correct.** The key covers everything that changes the output (decoder version, BC7
   fix, tiling code). A switch turns it off (`VICTORY_TEXTURE_CACHE=0`). Textures the title
   writes itself at run time (render targets, movies, streamed pages it patches) are not cached:
   they keep today's path.

## Costs and risks

- **Disk:** decoded BC data is larger than BCPack (roughly 1.5-2x); the full set could be 100+
  GB. Record-at-run-time keeps it to what is actually played.
- **Hashing the input** costs CPU too, but far less than decoding (BLAKE3 runs at several GB/s).
- **Correctness:** a cache keyed wrong serves stale or wrong textures. The key must include
  every switch that changes decoding; a checker run can decode and compare a sample.
- **Asset policy:** the cache is derived game data. It lives in `cache_dir`, outside the
  repository, like the shader cache, and is never committed.

## Order of work

1. Measure first: the `texture: untile` and `texture: fingerprint` spans (`VICTORY_SPAN_TIMES=1`)
   and the BCPack decode time while walking (more-fps-plan step A8). If they're small, stop here.
2. Record-at-run-time cache for BCPack output, behind `VICTORY_TEXTURE_CACHE`, off by default.
3. A/B while walking: fps, hitches (p90 frame time), screenshots.
4. Only then: the offline scan, and GPU decompression.
