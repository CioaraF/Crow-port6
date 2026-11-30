# Testing and templates

## Checks before every pull request
```
powershell -ExecutionPolicy Bypass -File tools\check.ps1
```
That runs `cargo fmt --all --check`, clippy with `-D warnings` (release features and all
features), the tests (release features, then all features with `--test-threads=1`) and
`cargo xtask policy`. The format check is reported but not counted: upstream code is not
rustfmt-clean as received. Check your own files with `rustfmt --check --edition 2024 <file>`. GitHub CI runs clippy and the tests too. Fix what you broke and paste the
summary. Add tests for logic you change. If a check already fails on `main`, say so in the pull
request, and don't fix unrelated code in the same branch.

Known: `watch::lean::a_fresh_block_still_rests_with_the_map_full` can fail in the full parallel
run and passes alone. It is upstream code.

## Game test
"Fixed", "faster" or "sharper" needs a run in the game on a real card. Unit tests alone don't count.
1. A release build with the change. `Play-Crow-Victory.cmd preload` once for that build.
2. Your save snapshot, from the spot where it loads (`tools/bench/README.md`). The reference
   scene is an open-world save loading at the title's waking-up scene inside a house. Other scenes
   (street, driving) are welcome as extras: name them on the Scene line.
3. `tools\bench\Run-Batch.ps1` with a base run first and last: Series S, DLSS off, FSR scale
   `quality-amd`, frame generation off, unless the change is about those. 90-150 s measured each.
4. Compare median fps within the same draw-count band, and the screenshots side by side:
   textures, far objects, shadows, light. Note peak memory, and any crash, device loss, hang or
   refused pipeline (the log).
5. One change per comparison. Under about 5 %, run both twice. Compare only runs from the same PC.

## Test result (on the pull request)
```
Test PC:            <handle>: your PC (template below), or a link to it
Build:              <commit>   switches: <VICTORY_...=...>
Launch:             Run-Batch.ps1 -Fsr <..> -FrameGen <..>, the variant's --set values
Scene:              which save, where
Summary lines:      <the a n=.. lines of each run>
Draw band:          <draws median of the runs compared>
Textures:           same | better | worse (what, where, screenshot names)
Shadows / light:    same | better | worse (what, where, screenshot names)
Peak memory:        <GB> private   before: <GB>
Crashes:            none | <what>
Local checks:       tools\check.ps1 summary
```

## Your PC (once, in the pull request or in docs/tested-pc.md)
```
Handle:             <handle>
Card:               <model>, <VRAM> GB
Graphics driver:    <version>
CPU:                <model>, <cores>/<threads>
RAM:                <GB>, <speed> MT/s
Storage (game):     <NVMe / SATA SSD / HDD>, <model>
OS:                 Windows 10 / 11 (build)
Monitor:            <resolution> @ <Hz>
Resizable BAR:      on / off
```

## Bug reports (GitHub issues)
Attach the log from `<data root>\home\logs` (and `console-last.txt` for a crash at start). Remove
personal data first: user names in paths. Never attach game files, saves or minidumps.
```
Build:        <commit>   switches: <VICTORY_...=... or none>
Card / PC:    <the PC template above>
Settings:     F1: console, DLSS, FSR scale, frame generation
Scene:        which save, where
What I saw:   what happened, and what should have happened
When:         seconds after world load / screenshot times
Since:        worked in <commit> | always | first time tested
```
