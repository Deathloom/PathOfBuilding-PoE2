# Fork changelog
<!-- cspell:ignore Deathloom Orbhoarder -->

Changes in this fork compared with [Path of Building Community (PoE2)](https://github.com/PathOfBuildingCommunity/PathOfBuilding-PoE2). Upstream's own changes are in `CHANGELOG.md` / `changelog.txt`. Those files are left as upstream has them.

This fork is the PoE2 twin of [Deathloom/PathOfBuilding](https://github.com/Deathloom/PathOfBuilding) (the PoE1 fork) and is used by Orbhoarder ([Deathloom/awakened-poe-trade](https://github.com/Deathloom/awakened-poe-trade)) for PoE2. Licence: MIT, upstream's `LICENSE.md` unchanged.

**How to maintain:** every PR adds a line under **Unreleased**. Files shared with the PoE1 fork (ImpactServer.lua, SyncServer.lua, the BuildSync modules, PoBHeadless.exe) are ported by hand: say which PoE1 fork commit they came from ("ported from PoB1 fork at `<sha>`"). Once the fork has its own releases (the `master` release branch), rename **Unreleased** to the release version and date, and start a new empty section.

**Branches:** `dev` = upstream `dev` + our PRs. `master` = release mirror (dev + a regenerated `manifest.xml`), force-pushed by the *Release PoB-PoE2 (master)* workflow. PRs go to `dev` only. Nothing is ever pushed or PR'd to the upstream project.

## [Unreleased]

### Added
- **Orbhoarder headless set** (fork plan step 2), ported from the PoB1 fork at `93934b8` (same code Orbhoarder pins as POB2_HELPER at `ac788f1`; only `cspell:ignore` comment lines added): `src/ImpactServer.lua` (build impact, gear, gems, tree, tree map, levelling plan, edit, equipped-from-file for Orbhoarder's PoE2 Build tab and price check), `src/SyncServer.lua` + `src/Modules/BuildSync*.lua` (headless build sharing, PoE2 root `poe2`), `runtime/PoBHeadless.exe` (console host). The PoE2-compat branches in ImpactServer stay as they are for now; they can be simplified later now that the file is native here.
- **Manifest lists the headless files:** `manifest.cfg` no longer excludes `HeadlessWrapper.lua` and `_SimpleGraphic.def.lua`, so the next `manifest.xml` (made by *Release PoB-PoE2 (master)*) lists HeadlessWrapper.lua, `_SimpleGraphic.def.lua`, ImpactServer.lua, SyncServer.lua, the BuildSync modules and PoBHeadless.exe. Fixes the Orbhoarder 1.0.100 gap ("cannot open HeadlessWrapper.lua": PoB-PoE2's manifest never shipped it) at the source.

### Added (CI)
- **Orbhoarder smoke test** (`fork-smoke.yml`, `tools/smoke/smoke_poe2.py` + `poe2.xml`): runs every headless command Orbhoarder sends in PoE2, plus an offline SyncServer check, on Windows for each PR into dev, each push to dev and the weekly upstream release branch. Ported from the PoB1 fork's `smoke-poe2` job; runs on this repo directly (no copying into an upstream checkout).

### Added (CI)
- **Fork files** (Orbhoarder PoB-PoE2 fork plan, step 1): this file; workflow *Release PoB-PoE2 (master)* (`fork-release.yml`: regenerates `manifest.xml`, checks the Orbhoarder headless files are in it, force-pushes `master`); workflow *Upstream release check* (`upstream-sync.yml`: weekly, opens a PR in this fork that merges the newest PathOfBuilding-PoE2 release into `dev`; never pushes to upstream). Ported from the PoB1 fork at `93934b8`.

### Changed
- **Updater points at this fork:** `manifest.xml` Source lines and `update_manifest.py` now use `raw.githubusercontent.com/Deathloom/PathOfBuilding-PoE2/{branch}/`.
