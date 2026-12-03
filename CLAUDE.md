# AuctionX: instructions for Claude

Read `docs/CLAUDE_REFERENCE.md` before changing anything: module map, data model, pricing rules, flows,
invariants and where to change what.

## Rule: keep both docs current

Every change to a feature, command, setting, saved data, pricing rule, tab, or off-game tool must update, in
the same PR:

1. `docs/CLAUDE_REFERENCE.md` (for Claude: dense, exact names, where to change what), and
2. `docs/USER_GUIDE.md` (for players: what it does and how to use it).

Also update the "State as of" / "version" line in both when a release changes them, and the README when the
change affects install, commands or the tab list. A PR that changes behaviour without these updates is not done.

## Non-negotiables (details in the reference, section 2)

- Ban safety: every auction house request starts from a click or key press; no unattended loops or timers
  that send requests. Keep the pacing constants conservative.
- One hardware click or key press = one purchase step. Posting is the one exception (asked for by the
  player): Post from bags' **Post all** posts every ticked item from one click, one each `POST_GAP` s,
  and falls back to one post per click (or mouse wheel notch / key press, never waiting between them) when
  the game blocks posting outside a click. Each post call carries a whole item where the API allows it
  (commodity quantity, multisell for non-stacking items).
- Only add frames and hooks; never replace Blizzard's or other addons' frames.
- The repo is public and the addon is on CurseForge: no personal details anywhere in it (code, comments,
  tests, docs, commit messages, PR text, release notes). That means no PC names, LAN IPs or hostnames, local
  user paths, real names, emails, account or character names, or gold/inventory data. Use placeholders
  (`<server>`, `<WoW _forever_ folder>`) and neutral test names (`Tester`). Never commit `data/`,
  `blizzard_api.json`, databases or SavedVariables dumps. Don't name other AH addons the terminal was
  modelled on.
- Release flow: feature branch -> PR into `integration` -> PR into `main`, CI (luacheck, stylua, Lua and
  parser tests, app go test) must pass. Bump `## Version:` in `AuctionX/AuctionX.toc` only for a release;
  docs-only changes don't bump it.
- Don't update the desktop app (`app/`) for addon UI changes, only for changes to the saved data format or
  the `RAID` list.
