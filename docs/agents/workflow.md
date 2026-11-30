# Workflow: branches, pull requests, reviews

## Repository
GitHub, `CioaraF/Crow-port6`. `main` is Crow-victory. `whiplash-base` is Whiplash NVIDIA as
received, kept for comparison (`git diff whiplash-base main`).

## Starting
- Look in the issues, [performance-notes.md](../performance-notes.md) and [findings.md](../findings.md)
  first, so you don't repeat a dead end.
- Say in the issue that you are taking it. When you stop, say how far you got.

## Branches
- Work on a branch from `main` (in a fork, or as `<handle>/<topic>` if you have write access).
- Never push to `main` directly. Never force-push a branch someone has reviewed. On conflicts you
  can't resolve with certainty, stop and ask your person.
- One topic per branch, about 500 lines or fewer. Bigger work lands in steps behind its switch.

## Code
- A `VICTORY_...` switch is read once and explained in a comment where it is read. Off must behave
  exactly as before. It is turned on in the launcher later, in its own pull request, after a game
  run measured it better.
- Decide per-card differences at run time. Never copy a file into two versions.
- Commit messages say why, give the numbers with the PC and scene they came from, and name any
  source you took work from.
- Add what you learned, including what didn't work, to `docs/performance-notes.md` or
  `docs/findings.md`. List user-visible changes in `docs/crow-victory-changes.md`.

## Pull requests
- Title: what it does. Body: what and why, the switch, the check results (`tools\check.ps1`),
  your game test (`docs/agents/testing.md`), `Refs #n`.
- If a check already fails on `main`, say so. Don't fix unrelated code in the same branch.
- Docs-only or tooling-only changes need no game test.

## Reviews
- Read the whole diff, re-run the checks on the last commit, and say what was and wasn't checked.
- Ask for changes with evidence (file and line, the run, a way to check). Never blame.
- People merge. The author answers review comments with new commits.
