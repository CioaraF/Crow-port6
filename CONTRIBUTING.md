# Working on Crow-victory

Thanks for picking this up. This page covers building, checking, measuring and the few rules
that keep the project safe to publish.

## Build and check

```powershell
cargo build --release --locked --bin crow-victory          # target\release\crow-victory.exe
powershell -ExecutionPolicy Bypass -File tools\check.ps1   # every check; -Quick skips the diagnostics feature set
```

`tools\check.ps1` runs, in order:

```
cargo fmt --all --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo clippy --workspace --all-targets --all-features --locked -- -D warnings
cargo test --workspace --locked
cargo test --workspace --all-features --locked -- --test-threads=1
cargo run --locked -p xtask -- policy
```

GitHub CI (`.github/workflows/ci.yml`) runs clippy and the tests on every pull request.

The upstream code is not rustfmt-clean as received: `cargo fmt --all --check` reports about 6,000
places in 233 files. `tools\check.ps1` therefore reports the format check without counting it.
Don't reformat files you aren't changing, because that buries the real change in the diff. Check
your own files with `rustfmt --check --edition 2024 <file>`. Formatting the whole tree is welcome
as a pull request of its own.
`cargo xtask install-hooks` installs a pre-commit hook that runs the asset policy.

The test `watch::lean::a_fresh_block_still_rests_with_the_map_full` can fail when the whole suite
runs in parallel. It passes on its own (`cargo test -p victory-gpu a_fresh_block -- --exact`).
It is upstream code, not touched here.

## Rules

1. **Nothing from the game, ever.** Not executables, archives, textures, shaders, shader dumps,
   saves, captures, screenshots or logs with game data. Not SDK files either: write facts in
   your own words. See [docs/asset-policy.md](docs/asset-policy.md); `cargo xtask policy`
   enforces most of it.
2. **New behaviour goes behind a `VICTORY_...` switch, off by default.** Read it once, and explain
   it in a comment where it is read. Off must behave exactly as before.
3. **Turn a switch on in the launcher** (`apps/victory/src/play.rs`) only after it measured better
   in the game with the same picture. Put the numbers, the PC and the scene in the commit message
   and in [docs/tested-pc.md](docs/tested-pc.md).
4. **"Faster" or "fixed" needs a game run**, not only unit tests: [tools/bench](tools/bench/README.md).
   Add tests for logic you change.
5. **Commit messages say why**, and name any source you took work from.
6. Add what you learned, including what didn't work, to
   [docs/performance-notes.md](docs/performance-notes.md) or [docs/findings.md](docs/findings.md).
7. List each user-visible change in [docs/crow-victory-changes.md](docs/crow-victory-changes.md),
   with the date.

## Game test (for a pull request that changes the game)

1. A release build with the change, and the same build without it (or with its switch off).
2. `Play-Crow-Victory.cmd preload` once, then a `tools\bench\Run-Batch.ps1` batch: base, change,
   base again. Use the same save and the same settings (the bench writes them: Series S, DLSS off,
   FSR scale `quality-amd`, frame generation off, unless the change is about those).
3. Compare median fps within the same draw-count band, and the screenshots side by side:
   textures, far objects, shadows, light. Note crashes, device losses, hangs and refused
   pipelines (the log).
4. Paste the summary lines in the pull request with your PC, in the format of
   [docs/tested-pc.md](docs/tested-pc.md).

## Pull requests

- One topic per pull request. Bigger work lands in steps behind its switch.
- Title: what it does. Body: why, the switch, the check results, the game test.
- Branch from `main`. Don't force-push a branch someone else has reviewed.

## Where to start

[docs/performance-notes.md](docs/performance-notes.md) lists the open problems, best first, with
pointers into the code. [docs/architecture.md](docs/architecture.md) describes the crates.

Big files to know:
- `crates/victory-gpu/src/host.rs`: the submitting thread, refreshes, GPU copies, the frame line;
- `crates/victory-shader/src/emit/lower.rs`: the GFX10 to DXIL translator;
- `crates/victory-gpu/src/shadow.rs`: GPU copies of title memory;
- `crates/victory-gpu/src/watch.rs`: the write watch;
- `crates/victory-gpu/src/host/menu.rs`: the F1 menu;
- `apps/victory/src/play.rs`: the launcher and its defaults.

## Agents

AI coding agents read [AGENTS.md](AGENTS.md); Claude Code reads it through `CLAUDE.md`.
Personal notes go in the untracked `CLAUDE.local.md`.
