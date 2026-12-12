# Fork changelog
<!-- cspell:ignore PKCE Deathloom Orbhoarder maxroll urandom Mobalytics stringIds passivetree -->

Changes in this fork compared with [Path of Building Community (PoE2)](https://github.com/PathOfBuildingCommunity/PathOfBuilding-PoE2). Upstream's own changes are in `CHANGELOG.md` / `changelog.txt`. Those files are left as upstream has them.

This fork is the PoE2 twin of [Deathloom/PathOfBuilding](https://github.com/Deathloom/PathOfBuilding) (the PoE1 fork) and is used by Orbhoarder ([Deathloom/awakened-poe-trade](https://github.com/Deathloom/awakened-poe-trade)) for PoE2. Licence: MIT, upstream's `LICENSE.md` unchanged.

**How to maintain:** every PR adds a line under **Unreleased**. Files shared with the PoE1 fork (ImpactServer.lua, SyncServer.lua, the BuildSync modules, PoBHeadless.exe) are ported by hand: say which PoE1 fork commit they came from ("ported from PoB1 fork at `<sha>`"). Once the fork has its own releases (the `master` release branch), rename **Unreleased** to the release version and date, and start a new empty section.

**Branches:** `dev` = upstream `dev` + our PRs. `master` = release mirror (dev + a regenerated `manifest.xml`), force-pushed by the *Release PoB-PoE2 (master)* workflow. PRs go to `dev` only. Nothing is ever pushed or PR'd to the upstream project.

## [Unreleased]

### Removed (CI)
- **Upstream-only workflows `backport.yml` (*Port changes to PoB1*) and `beta.yml` (*Push beta branch*)** deleted from this fork. *Port changes to PoB1* runs when any PR closes and sends the change to the PoE1 repo with an upstream maintainer's token (`WIRES77_PAT`) that this fork doesn't have; here it ended in "startup failure" on every merged PR and GitHub mailed each one. *Push beta branch* builds upstream's weekly beta from the newest tag; this fork was copied without tags, so it failed every Tuesday ("No names found"). The fork's own release is *Release PoB-PoE2 (master)*. If an upstream release later edits either file, the *Upstream release check* merge shows it as a conflict: keep the file deleted.

### Fixed
- **Ctrl+click on a link in a text field only opens web links:** it handed the whole text to the system's "open", so a shared build's notes could start a `file://` path or another protocol handler. Now only the `http(s)` link under the click (else the first one in the text) is opened. (#8)
- **Sign-in with the Path of Exile account uses secure random numbers:** the PKCE code verifier and state were made with `math.random` seeded by the clock, so they could be guessed. They now come from the system's secure random source (`BCryptGenRandom` on Windows, `/dev/urandom` elsewhere) and the sign-in fails rather than fall back to the weak generator. (#7)

### Added
- **Best support gems for Orbhoarder** (`supports` command in `ImpactServer.lua`, Orbhoarder #35): for a skill group (the main one by default) every support gem that can support its skill is put in the group for one calculation and taken out again, the way PoB's own gem dropdown sorts by DPS, and the ones that raise the skill's DPS (minion DPS for minion builds) come back best first with the usual stat summary. Supports already in the group, legacy gems and gems of a family the group already has are skipped; supports used in another group are marked. The build is never changed. The smoke test calls it.
- **CLAUDE.md** with the Orbhoarder rules for Claude sessions (git, GGG, art and data-source rules, plugin use, checks, pin flow). Docs only.
- **poe.ninja prices in the unique list** (Orbhoarder B4): when Orbhoarder has poe.ninja prices it writes `runtime/orbhoarder-unique-prices.txt` (its selected league, exalted); the Items tab unique list then shows the cheapest version's price after each name, a "Sort by poe.ninja price" entry, and a tooltip line with the cheapest to dearest price, league and age. Read at most once a minute; no file means the list looks as before. PoB itself never goes online for this. Same change as the PoB1 fork (B4).
- **Open a build on the Import tab for Orbhoarder** ("Update in PoB", fork plan step 3), ported from the PoB1 fork (`23bcb69` + `9cd20b6`): `--orbhoarder-import "<build>.xml"` at start, or, while PoB-PoE2 is running, a path written to `runtime/orbhoarder-open.txt` (checked once a second, then deleted, so no second window). Local drive paths only (no `\\server` or device paths) and only files whose first 4 KB contain `<PathOfBuilding` (PoE2 files start `<PathOfBuilding2>`). Unsaved changes get the usual save question first. Only the tab is opened: the player still starts the character import.
- **Upstream 0.25.0 synced (PoE2 1.0 passive tree):** upstream `dev` at `9a094f8` merged, which adds `TreeData/1_0` and 1.0 mod/ascendancy support, so builds exported for the 1.0 tree (for example maxroll guides after their launch update) load. `manifest.xml` keeps the fork Source lines; the release workflow regenerates the file list.
- **Build Planner / Mobalytics import** (`src/Modules/BuildImportPoE2.lua`, ImpactServer `buildPlanner`): turns GGG in-game Build Planner `.build` JSON files (what Mobalytics' "Download Build File" zip holds) into one PoB build, one tree/skill/item loadout per file, levelling loadouts first. Passives by GGG node id, small attribute gaps filled (max 6 nodes) and the rest reported; gems by game id (gems not in this version yet are kept as named, uncalculated gems); items become slot notes ("From level N: …"); guide link, author and what was missing go in Notes. Orbhoarder's "Open Build Planner file…" button uses it.
- **1.0 tree node ids:** `TreeData/1_0/tree.lua` had `stringId` set to the node name (bug in `Export/Scripts/passivetree_ggg.lua`), so GGG node ids could not be looked up. The 5420 ids are now GGG's (from GGG's tree export JSON, matched by skill number) and the export script writes `node.id`.

### Notes
- **Self-update needs no Lua change here.** In the PoB1 fork, PR #19 had to re-enable PoB's updater inside its *bundled mode*. Orbhoarder runs PoB-PoE2 in its normal mode (builds and settings in `Documents\Path of Building (PoE2)`, shared with a normal install), so PoB-PoE2's stock updater stays on and reads the Source lines of the installed `manifest.xml`, which now point at this fork (step 1). Bundled mode is deliberately not ported: it would move PoE2 players' builds folder.

### Added
- **Orbhoarder headless set** (fork plan step 2), ported from the PoB1 fork at `93934b8` (same code Orbhoarder pins as POB2_HELPER at `ac788f1`; only `cspell:ignore` comment lines added): `src/ImpactServer.lua` (build impact, gear, gems, tree, tree map, levelling plan, edit, equipped-from-file for Orbhoarder's PoE2 Build tab and price check), `src/SyncServer.lua` + `src/Modules/BuildSync*.lua` (headless build sharing, PoE2 root `poe2`), `runtime/PoBHeadless.exe` (console host). The PoE2-compat branches in ImpactServer stay as they are for now; they can be simplified later now that the file is native here.
- **Manifest lists the headless files:** `manifest.cfg` no longer excludes `HeadlessWrapper.lua` and `_SimpleGraphic.def.lua`, so the next `manifest.xml` (made by *Release PoB-PoE2 (master)*) lists HeadlessWrapper.lua, `_SimpleGraphic.def.lua`, ImpactServer.lua, SyncServer.lua, the BuildSync modules and PoBHeadless.exe. Fixes the Orbhoarder 1.0.100 gap ("cannot open HeadlessWrapper.lua": PoB-PoE2's manifest never shipped it) at the source.

### Added (CI)
- **Orbhoarder smoke test** (`fork-smoke.yml`, `tools/smoke/smoke_poe2.py` + `poe2.xml`): runs every headless command Orbhoarder sends in PoE2, plus an offline SyncServer check, on Windows for each PR into dev, each push to dev and the weekly upstream release branch. Ported from the PoB1 fork's `smoke-poe2` job; runs on this repo directly (no copying into an upstream checkout).

### Added (CI)
- **Fork files** (Orbhoarder PoB-PoE2 fork plan, step 1): this file; workflow *Release PoB-PoE2 (master)* (`fork-release.yml`: regenerates `manifest.xml`, checks the Orbhoarder headless files are in it, force-pushes `master`); workflow *Upstream release check* (`upstream-sync.yml`: weekly, opens a PR in this fork that merges the newest PathOfBuilding-PoE2 release into `dev`; never pushes to upstream). Ported from the PoB1 fork at `93934b8`.

### Changed
- **Updater points at this fork:** `manifest.xml` Source lines and `update_manifest.py` now use `raw.githubusercontent.com/Deathloom/PathOfBuilding-PoE2/{branch}/`.

### Changed
- **Upstream sync (PoE2 1.0 week):** merged upstream `dev` at `b136aac` (release 0.24.0 plus fixes for PoE2 1.0: Withered, Critical Weakness, same-name base types, Arcane Archery, more uniques). Stopped before upstream #2559 (Node Power cache), which breaks upstream's own TestPowerReport; it comes with the next sync once upstream fixes it. Kept our `manifest.xml` source URL; version 0.24.0. Upstream has no 1.0 tree or Duelist/Shadow data yet.
