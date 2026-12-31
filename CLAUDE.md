# Interiors

GTA VI script mod (VISE, Luau): shows and opens the doors around you.

## Backup rules (set by the user, always follow them)

- **Every change:** commit it and push it to GitHub right away, with a short message in plain words. Do not wait to be asked.
- **Every finished version:** update the version number in the code and in `README.txt`, commit, tag it (`v1.2`), push the tag, and make a GitHub release with an installable `.zip` attached. A version that is not tested or not finished is released as a pre-release.
- **Never upload** passwords, keys, tokens or sign-in files, or original game files. Look through `git status` and `git diff --staged` before every commit. If something like that shows up, stop and tell the user.
- The repository is **public** (set by the user on 2026-12-31): every commit, push and release is visible to anyone, so keep personal data out too. Never change that, never force-push and never delete tags or releases unless the user asks for it.
- To go back to an older version, never rewrite history: bring the old files back with `git restore --source=<tag> -- scripts` and commit that as a new change.
- Keep `README.txt` correct: what it is, how to install it, how to use it.

## Working on it

- The game folder is `Desktop\LarpMoreBetter-0.9.1`. The files in `scripts/` here are the source; copy them there to install, with the game closed.
- Ask before loading a test script into the running game. Never use `vise.timecycle` (it froze the game once).
- `my-save/` is a copy of the user's own settings. Refresh it with each release. Never put it in a release zip.
- Versions 1.0 and 1.1 lagged and crashed the game. 1.2 has not been tested in the game, so it is a pre-release until it has.
- Never go through the object pool to find doors: that crashed the game.
