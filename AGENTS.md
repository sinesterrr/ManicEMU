# Manic EMU — Personal Fork Notes (sinesterrr/ManicEMU)

This repository is a personal fork of `Manic-EMU/ManicEMU` (AGPL-3.0).  `origin` is
`https://github.com/sinesterrr/ManicEMU`; `upstream` is
`https://github.com/Manic-EMU/ManicEMU`.  Manic EMU is an all-in-one retro game
emulator for iOS/iPadOS (and upstream also has watchOS/tvOS targets).  The owner only
wants the **SideloadJIT iOS IPA** (`ManicEmuSideload` scheme, `SideloadRelease`
configuration, bundle id `com.aoshuang.manicemu`); do not build or publish the watchOS
or tvOS variants.

## Fork feature: Force iPhone rumble

The GameSir X5 Lite has no vibration motors, but iOS reports controller haptics, so
rumble can be routed to the controller and the phone stays silent.  The fork adds a
global setting **Settings → Advanced → Force iPhone rumble** (stored as
`ExtraKey.forcePhoneRumble`).

### How it works

- Libretro cores already play rumble through the iPhone Taptic Engine in
  `Dependencies/Libretro/input/drivers_joypad/manic_joypad.m` (the `HAVE_COREMOTION`
  path creates a `CHHapticEngine` and builds patterns for strong/weak rumble).  That
  submodule file is upstream's phone-rumble path and is not modified by this fork.
- Native cores (notably Vita3K/SDL) use `GCController.haptics` /
  `GCHapticsLocalityLeftHandle` etc. and normally create controller
  `CHHapticEngine`s via `-[GCDeviceHaptics createEngineWithLocality:]`.
  `ManicEmu/ManicEmu/Sources/Base/ManicRumbleFallback.h/.m` swizzles that method
  while the fork setting is enabled:
  - `createEngineWithLocality:` returns a fresh iPhone
    `[[CHHapticEngine alloc] initAndReturnError:]` instead of a controller engine;
  - `supportedLocalities` is widened with `GCHapticsLocalityDefault`,
    `GCHapticsLocalityHandles` and `GCHapticsLocalityTriggers` so SDL reports rumble
    capability and actually creates/plays the phone engine;
  - when the setting is off, both methods call the original implementations.
  - tvOS builds get no-op stubs via `#if TARGET_OS_IOS`.
  - The header is imported in `ManicEmu/ManicEmu/Sources/Base/Bridging-Header.h`.
  - `ManicRumbleFallback.h/.m` are referenced in the Xcode project Base group and
    added to all app-target Sources phases (the project is hand-maintained; there is
    no XcodeGen here).
- `ManicEmu/ManicEmu/Sources/Business/Common/Models/ExtraKey.swift`:
  `case forcePhoneRumble`.
- `ManicEmu/ManicEmu/Sources/Business/Settings/Models/SettingItem.swift`:
  row type `forcePhoneRumble` with title **Force iPhone rumble**, detail explaining
  that game rumble plays on the iPhone Taptic Engine instead of a controller that
  reports haptics without motors (GameSir X5 Lite) and takes effect next game start;
  uses the existing rumble icon and green tint.  No new localized string keys were
  added; the row uses literal English strings like other cases (`Rumble`, `BIOS`).
- `ManicEmu/ManicEmu/Sources/Business/Settings/Views/SettingsListView.swift`:
  adds `.init(type: .forcePhoneRumble)` after `.rumble` on the iOS side-load and
  non-side-load Advanced lists; toggling calls `Settings.defalut.updateExtra(...)`
  and `manic_set_force_phone_rumble(value)`.  The tvOS list does not show the row.
- `ManicEmu/ManicEmu/Sources/Base/AppDelegate.swift`: applies the saved setting with
  `manic_set_force_phone_rumble(...)` before controller monitoring / game launch.
- `ManicEmu/ManicEmu/Sources/Business/Play/VIewControllers/PlayViewController.swift`:
  before configuring Libretro rumble, reads `forcePhoneRumble`, applies the swizzle
  flag, and forces `LibretroCore.sharedInstance().setEnableRumble(true)` when ON
  (unless `safeMode` is enabled, which still turns rumble off).  When OFF, the normal
  `Rumble` setting is used.
- The fork setting is global (not per-game) and applies to all game cores; it also
  enables the existing Libretro rumble switch automatically when ON.  For a normal
  controller with real motors, turn the setting off.

## Discover tab (WebDAV browser)

Personal fork feature added on 2026-12-25.  Home now has four tabs: Games, Discover,
Import, Settings (Discover sits next to Games; the custom `HomeTabBar` was made
width-aware for four bars and RTL order maps Games↔Settings, Discover↔Import).

- `Sources/Business/Discover/DiscoverModels.swift`: `DiscoverServer` snapshots an
  `ImportService` of type `.webdav` (including credentials), plus lightweight
  `DiscoverRemoteGame` (one version/file set), `DiscoverGameGroup` (all versions of
  the same normalized title + console), `DiscoverConsoleOption`, `DiscoverSourceFile`,
  `DiscoverMetadata`, `DiscoverEnrichment`.  Duplicate versions keep region/revision
  tags parsed from parenthesised filename text (`versionTags`).
- `DiscoverService.swift`:
  - `DiscoverPlatformResolver`: maps file extension via `GameType(fileExtension:)` and
    folder-name aliases for multi-platform extensions (`.iso`, `.chd`, `.bin`, `.zip`,
    etc.); cleans tags such as `(USA)`/`[!]` from titles; extracts parenthesised
    version tags; builds accent/case-insensitive grouping keys.  `.cue` files are
    primary cards and group sibling `.bin`/`.img`/audio tracks; `.m3u`/`.ccd`/`.sub`/
    `.sbi` are skipped.
  - `DiscoverGameGrouping` groups all scanned games by normalized title + console
    across servers/folders; `DiscoverVersionOrdering` puts the best default first
    (preferred region, revision, cue/disc image over plain track, then name/server).
  - `DiscoverArtwork.consoleBadge(for:)` renders the app's bundled console wordmark
    (`GameType.brandImage`, backed by `Assets.xcassets/Brand/*_group_brand`) into a
    small light capsule for console filter chips.  Existing cover-frame artwork lives
    in `Assets.xcassets/Cover/*_cover_v/h` via `GameCoverView.getPlatformImage`.
  - `DiscoverWebDAVScanner`: `@MainActor` sequential WebDAV scan using
    `WebDavKit.WebDAV.listFiles(atPath:)` over `ImportService` `.webdav` entries.
    No directory/game/depth caps: scans every non-skipped folder; skips hidden files
    and BIOS/save/system-like folders; emits each directory's parsed games through
    `DiscoverScanProgress.newGames`.  `DiscoverViewController` buffers incoming
    games and flushes every 160 games or 0.35 s, grouping and updating the grid
    progressively so the first cards appear while the scan continues; the final
    result replaces the streamed set.  No ROM bytes downloaded during scan.
    `DiscoverWebDAVScanner.downloadRequests` builds WebDAV `authorizedRequest`
    URLs/headers into a temp directory; Discover queues them through DownloadManager.
  - `DiscoverEnrichmentLoader`: metadata from bundled `GameMetadataKit.searchGameInfo`
    (by cleaned title, local SQLite) and one cover URL from
    `OnlineCoverManager.MatchOperation.searchCovers(..., persistentedTranslation:
    false)`; flash covers are skipped to avoid touching Realm off-main.
- `DiscoverGameCell.swift`: cover, two-line title, platform/year/genre meta,
  `N versions` badge top-right for duplicate groups, green check bottom-right for
  owned titles; no server or console label overlays on the cover; Kingfisher
  `DownsamplingImageProcessor`, lazy cover loading only when a visible cell has
  enrichment; `prepareForReuse` cancels the previous cover task.  All Discover cover
  and screenshot loads pass `.targetCache(DiscoverImageCache.shared)`: a dedicated
  `ImageCache(name: "DiscoverImages")` capped at **64 MB disk + 12 MB memory = 76 MB
  max**, never mutating the app-wide Kingfisher cache.  Images are cached post-
  downsampling only (no `.cacheOriginalImage`).
- `DiscoverViewController.swift`: same dark Manic EMU theme (`R.Color`, `R.Font`,
  SnapKit); header with refresh button, CONSOLE chips only (`All consoles` + each
  available console with count and bundled brand-logo capsule or dot fallback; no
  server filter section), search field, 2-column phone grid (4 columns on iPad/width > 600),
  empty/scanning states, focusable cells/collection for FocusKit.  Tapping a card
  opens its grouped versions; searches match titles, versions and paths.  Server
  names are not displayed in cards, status text, detail rows or Active Downloads.
  Metadata/cover lookups are grouped and queued with max 3 in flight and cache in
  `enrichments`; only visible cards request them.  `refreshIfNeeded()` is called
  from `HomeViewController` when the Discover tab is selected and compares server
  snapshots so tab switches don't rescan.
- `DiscoverDetailViewController.swift`: page-sheet detail (title, cover, platform,
  year, genre, developer/publisher, overview, metadata boxes) plus a lazy
  `SCREENSHOTS` horizontal strip above `CHOOSE VERSION`/Download & Import:
  `DiscoverEnrichmentLoader.loadScreenshots(group:)` calls
  `OnlineCoverManager.searchScreenshots(coverMatch:)`, which reuses the Libretro
  filename match and builds `Named_Snaps` (in-game) + `Named_Titles` (title
  screen) URLs; `MottoQuestforAdventure.gameplays` supplies its two gameplay JPGs.
  `OnlineCoverManager`'s proxy now handles all three thumbnail categories with
  jsDelivr→libretro.com fallback. Screenshot lookup starts only when the detail
  sheet opens (never during grid scans), is processed/downsampled to 480×320, and
  uses the dedicated Discover cache. Missing/failed screenshot URLs remove their
  card; if none remain the section stays hidden. Then a `CHOOSE
  VERSION` list for duplicate groups: each `DiscoverVersionRow` shows filename/
  region tags, BEST MATCH tag on the default, format, size and path;
  tapping selects one.  `Download & Import` uses only the selected version.  Tapping it builds WebDAV
  authorized URLs/headers (`DiscoverWebDAVScanner.downloadRequests`), queues them
  through the shared `DownloadManager` so the files appear in Active Downloads and
  are imported automatically by DownloadManager's completion handler, dismisses the
  sheet and shows an `Added to active downloads.` toast.  Existing active task URLs
  are not queued twice.  `DiscoverLibraryIndex.snapshot()` scans non-deleted library
  `Game` rows on the main thread into title+console group keys and filename+console
  version keys; cards show a green checkmark overlay, the detail header/version rows
  show `In Library`/`IN LIBRARY`, and the Download button is disabled (`✓ In Library`)
  for owned titles.  Discover observes Realm `Game` changes to refresh checkmarks.
- Files are in the Xcode group `Business/Discover` and all seven app targets
  (Simulator, Sideload, Release, Debug, SideloadWithWatch, TV, TVSideload).
- No new localization keys: Discover UI strings are English literals in this fork.
- Known limits: WebDAV scan is manual/on-first-tab-open + refresh (no background or
  scheduled rescan); metadata/cover matching is filename-based until import; no
  streaming (downloads first); unknown-platform disc files rely on folder aliases;
  screenshot galleries are limited to Libretro's one in-game `Named_Snaps` + one
  `Named_Titles` image (plus two Motto gameplay JPGs); SteamGridDB has no screenshot
  type and MobyGames HTML returns Cloudflare 403 from this network, so multi-shot
  galleries would need a keyed API (IGDB/RAWG/MobyGames API) if wanted later;
  scan caps may skip huge per-game-folder trees; `PurchaseManager.isMember` gating
  only exists in the existing Import flow; Discover reads configured services
  directly; duplicate grouping currently expects parenthesised region/rev tags and
  groups by title + console (same title on different consoles stays separate).

## Background downloads (iOS notch / Dynamic Island)

- `ManicEmu/ManicEmu/Sources/Tools/Others/DownloadBackground.swift` is compiled into
  all 7 app targets that compile `DownloadManager.swift`; its iOS implementation is
  inside `#if os(iOS)` and tvOS gets a no-op shim.
- `Info.plist` declares `BGTaskSchedulerPermittedIdentifiers` =
  `$(PRODUCT_BUNDLE_IDENTIFIER).download.*`, and `UIBackgroundModes` includes
  `audio` for the fallback.
- On iOS 26+, `DownloadBackground` registers and submits a
  `BGContinuedProcessingTask` (identifier suffix `queue`, title `Downloading <file>`,
  subtitle `Manic EMU download`) when `DownloadManager.currentBackgroundDownload`
  reports an active Tiercel or Archive.org download. Progress bytes drive the
  system notch/Dynamic Island progress UI and expiration handler.
- When continued processing is unavailable/expired, a silent `AVAudioPlayer`
  (generated 8 kHz mono WAV) plus a `UIApplication.beginBackgroundTask` token keeps
  the queue running for up to 60 minutes, then pauses it and posts a local
  notification. The audio session uses `.playback` + `.mixWithOthers`; it stops when
  the app becomes active.
- Pausing for background only suspends/stops tasks that were active
  (`DownloadManager.pauseForBackground()` and
  `ArchiveDownloadCenter.pauseForBackground()`); returning active resumes only those
  tasks (`resumeAfterBackground()`); manual pauses stay paused.
- Wiring: `AppDelegate.didFinishLaunching` calls `DownloadBackground.shared.start()`;
  `DownloadManager` progress/success/failure/downloads and
  `ArchiveDownloadCenter` progress/pause/resume notify `requestSync()`;
  `DownloadManageView` calls it after manual actions.

## Fork CI, releases and SideStore

- `fork-vX.Y.Z` release tags (never `v*`, to avoid upstream tag semantics).  The fork
  version is a patch bump above max(upstream `APP_VERSION` in
  `ManicEmu/ManicEmu/Resources/Config-Base.xcconfig`, latest `fork-v` release);
  `APP_BUILD_VERSION` becomes a monotonic number
  `max(upstream build, major*10000 + minor*100 + patch + 1)`.
- `.github/workflows/fork-build.yml` on `xcode-27`:
  - checkout with `submodules: recursive`, `lfs: true`, then explicitly
    `git lfs pull` (the project has LFS-tracked `Cores/` frameworks, `System.core`
    assets and Watch app files; Xcode's `Verify LFS` build phase fails on pointers);
  - edits `Config-Base.xcconfig` for the runner version (not committed to main);
  - runs `xcodebuild archive` for scheme `ManicEmuSideload`, configuration
    `SideloadRelease`, generic iOS destination (do NOT pass `-sdk iphoneos`: the
    R.swift build plugin then fails with `Unable to resolve module dependency:
    'RswiftResources'`), with
    `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
    DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER=""`,
    `-skipPackagePluginValidation -skipMacroValidation` (R.swift plugin);
  - rejects any Watch/tvOS payload in the archived app, then ad-hoc signs the app
    (and nested frameworks/extension) with `/usr/bin/codesign --force --deep --sign -
    --timestamp=none`, verifies with `codesign --verify --deep --strict`, checks
    `CFBundleIdentifier` (`com.aoshuang.manicemu`) and `CFBundleShortVersionString`
    (`FORK_VERSION`);
  - copies `Payload/ManicEmuSideload.app` and zips
    `ManicEMU.v<fork version>.SideloadJIT.ipa` + `.sha256`; publishes/updates GitHub
    release `fork-v<version>`;
  - runs `Scripts/fork-update-source.py` to add the version to the fork's
    `sidestore` branch `apps.json`;
  - refreshes the combined source by SSH-cloning `sinesterrr/sidestore`, running
    `merge_sources.py`, committing/pushing `apps.json` with the
    `SIDESTORE_DEPLOY_KEY` repo secret (separate write deploy key on
    `sinesterrr/sidestore`; private key deleted locally).
- `.github/workflows/fork-sync.yml`: every 6h (`23 */6 * * *`) or manual dispatch,
  merges `Manic-EMU/ManicEMU` main into fork main with `git merge -X ours`
  (conflicts retain the fork patch; non-conflicting upstream changes still merge),
  pushes main, then explicitly dispatches `fork-build.yml` (a push with
  `GITHUB_TOKEN` alone does not trigger another workflow).  If upstream refactors
  the patched files or project, the kept-ours merge can break the build; fix
  manually and rerun.
- `.github/workflows/fork-retry.yml`: reruns `Fork Build ManicEMU` when a run is not
  successful, all jobs executed zero steps (GitHub `xcode-27` queue timeout, which
  can report `failure` or `cancelled`), the run SHA is `main` or an ancestor of
  `main` (so `[skip ci]` docs commits don't block retry), no active build exists for
  current main, and fewer than 8 runs exist for that main SHA.  Real failures with
  executed steps are not retried.  Runs on `workflow_run` plus `workflow_dispatch`
  and a `*/10 * * * *` schedule backup: GitHub suppresses `workflow_run` after a
  retry dispatched by `GITHUB_TOKEN`, so the schedule scans the newest unsuccessful
  completed build for main and retries it when eligible.
- Personal fork `sidestore` branch contains only `apps.json` (backend data; never
  merge into main; GitHub's recent-push PR banner is harmless).  Combined personal
  source is in `sinesterrr/sidestore`:
  `https://raw.githubusercontent.com/sinesterrr/sidestore/main/apps.json`
  (merge_sources.py adds `com.aoshuang.manicemu` when a version with a real
  `downloadURL` exists; until then the entry is hidden).
- Upstream repo has no GitHub build workflow; the fork workflow is the build path.
  Only `ManicEmuSideload` is built.  Do not add watchOS/tvOS assets to the release.

## Current state / history (2026-12-24)

- Fork created from upstream `Manic-EMU/ManicEMU` main `3a65aa18` (v2.1.0) via GitHub
  fork API; local sparse checkout at `/home/ubuntu/IOS/ManicEMU`; submodules DeltaCore
  and StikJIT initialized locally; Cores/System.core remain LFS in CI.
- Added Force iPhone rumble setting/implementation and Xcode project entries; added
  `Scripts/fork-update-source.py`, fork-build/fork-sync/fork-retry workflows, fork
  `sidestore` branch app source, new combination-source deploy key, and central
  `merge_sources.py` entry.  First fork build not yet run at the time of writing; no
  `fork-v` release yet; combined source hides Manic EMU until a version exists.
  Attempt 1 (`51663611637`, `383d36a`) failed in `xcodebuild archive` because
  `-sdk iphoneos` broke R.swift/RswiftResources; fixed in `d61aa33`.  Attempt 2
  (`51666746666`, `d61aa33`) reached Swift compile and failed on
  `SettingsListView.swift:560` (optional `Bool?` passed to
  `manic_set_force_phone_rumble`); fixed to `value ?? false` in `2dd6bf3`.
  Attempt 3 (`51718155032`, `2dd6bf3`) **build, ad-hoc signing, packaging and
  release all succeeded**: release `fork-v2.1.1` published at 2026-12-25 04:08 UTC
  with `ManicEMU.v2.1.1.SideloadJIT.ipa` (322,942,527 bytes, sha256
  `803b5be55758aedbf52988efc63d4fa79acdf6e2569635e55d3a65b8892af7c6`) and
  `.sha256`.  Its post-build step 8 failed only because `Scripts/` is ignored by
  upstream `.gitignore`, so `Scripts/fork-update-source.py` was not tracked; fixed
  by force-adding the script (`2c838ed`, `[skip ci]`), and the step was run
  manually to add 2.1.1 to fork `sidestore`.  Central `Update SideStore source`
  dispatch `51725452960` then put `Manic EMU 2.1.1` into the combined source with
  download URL:
  `https://github.com/sinesterrr/ManicEMU/releases/download/fork-v2.1.1/ManicEMU.v2.1.1.SideloadJIT.ipa`.
  Fork Sync Upstream manual dispatch `51718110058` succeeded; upstream main
  (`3a65aa1`) was already contained in fork main.  Owner still needs to test
  Force iPhone rumble on device.
- Release `fork-v2.1.2` published after the launch-crash fix (moved
  `Settings.defalut` read after `Database.setup` in `ApplicationSceneDelegate`).
- `fork-v2.1.3` published 2026-12-25 11:58 UTC from successful Fork Build run
  `51776745360` on `db75a9d5`: first Discover-tab IPA; combined SideStore source
  lists Manic EMU 2.1.3.
- `47cf835f` adds duplicate version grouping, per-version chooser in the detail
  sheet, console filter chips with bundled `GameType.brandImage` logos, and removes
  the `All servers` chip.  Build run `51786242715` was cancelled intentionally at
  the owner's request to stop iterative publishing; Fork Build, Fork Build Retry
  and Fork Sync Upstream workflows were disabled manually.
- Local commit `1f9696ab` finalizes console-logo/dot fallback chips, active-download
  queue integration and library checkmarks/no-redownload detail state; not pushed
  or published yet.  When approved, re-enable workflows, push, and dispatch exactly
  one build.

## Validation notes

- Linux cannot build Manic EMU (macOS + Xcode 27 + iOS SDK + LFS cores required).
  Use the `Fork Build ManicEMU` workflow; do not attempt a local full build here.
- Before pushing changes, check workflow YAML and `python3 -m py_compile
  Scripts/fork-update-source.py`; keep `git status` free of LFS pointers/build output.
- AGPL-3.0: keep fork source public and retain license/notices.  No games, BIOS,
  firmware or keys are included.
- Local agent edits: do not push or publish releases without an explicit user
  request; CI auto-builds/publishes on main pushes and sync as requested by the
  owner.  Read the parent `/home/ubuntu/IOS/AGENTS.md` and sibling repo AGENTS.md
  files for shared conventions.
