## 📜 CHANGELOG.md

All notable changes to the `consld8-auto` script will be documented in this file.

---

## [6.0.6] (Latest)

### ✨ Added
-   **`-D` (Disk Migration mode) is now fully arrow-key driven**, no typed argument required — just run `-D` and pick the source disk to drain with the same arrow-key single-select used elsewhere, then the target disk(s) with the same Spacebar multi-select the `-C` per-share disk picker uses. Verified on a real pty: selected a real disk as source and another as target, both landed correctly, plan generated correctly.

### 🐛 Fixed
-   While building the above, found the three arrow-key widgets' (single-select, multi-select, the folder picker) main per-keypress `read` had no EOF guard — same class of bug fixed several times earlier in this script: if stdin ever closed while a picker was waiting on a key (dropped SSH session, closed terminal), it would crash the whole script instead of just exiting the picker. Guarded all three.

---

## [6.0.5]

### ✨ Added
-   **Safety margins can now be a percent of each disk's own total capacity**, not just a fixed GB number. Both `-s` and the archive-disk margin configured via `-C` accept either form — a plain number is still GB exactly as before (fully backward compatible with existing configs), a number with `%` (e.g. `10%`) reserves that percent of each disk's own total capacity. A fixed GB margin means the same reserve on a small pool as on the biggest array disk; percent scales naturally per disk instead. Verified live against a real disk: a 1% margin passed moves through normally, a 95% margin correctly rejected every one for lack of room.

---

## [6.0.4]

### ✨ Added
-   **New `-D <source>:<target1,target2,...>` flag: Disk Migration mode.** Moves a share's folders off one named disk onto one or more named target disks, round-robin, fully consolidating each folder as it moves. Built for manually draining/rebalancing a disk — clearing one before removing it, or spreading out shows that piled onto one disk. The safety margin and any configured per-share disk exclusions are still enforced (a target without room, or excluded for the share, is skipped in favor of the next in rotation); archive-disk preference is intentionally skipped here since the named target always wins. Verified live against real disks: real folders found on the source, an excluded target correctly skipped every round, and genuine round-robin alternation confirmed across two valid targets.

### 🔧 Internal
-   Factored the near-identical confirm+execute+notify block that Interactive and Auto mode each had their own copy of into one shared `confirm_and_execute_plan()`, now used by all three modes.

---

## [6.0.3]

### ✨ Added
-   **Round-robin tie-break on destination disk picks.** Disk selection always used free space as its final tie-break, which tends to pick the exact same single disk for every folder in a run once others are tied (most commonly: several active folders all freed off an archive disk at once, none of them holding any existing files on any normal disk yet). Piling many different active shows onto one disk works against how many can stream from it concurrently. The real efficiency signal — a disk already holding most of a folder's files — still wins outright, since that only ties when every candidate is equally fresh; when disks are genuinely tied, picks now rotate through them instead of always taking the emptiest. Applies to both Interactive and Auto mode.

---

## [6.0.2]

### 🐛 Fixed
Two related ownership bugs found live on the same real folder:
-   **New destination folders could end up owned by `root` instead of `nobody:users`.** `execute_move()` ran `mkdir -p` to create the top-level destination folder before rsync, but never set its ownership — rsync preserves ownership on everything it *transfers*, but a trailing slash on both source and destination makes it treat an already-existing top-level dest folder as out of scope for its own metadata. So that one folder ended up owned by whoever happened to invoke the script (root over SSH/screen, `nobody` via the User Scripts plugin) instead of matching the rest of the share. Now explicitly `chown nobody:users` / `chmod 777` right after creating it, every time.
-   **An interrupted or failed rsync (confirmed live: ran out of disk space mid-transfer) left empty season folders behind owned by `root:root`, mode `700`.** rsync creates directories restrictively while it's still populating them and only relaxes them to match the source once that directory's own transfer finishes — an interrupted one gets stuck mid-state, invisible/inaccessible to Sonarr/Radarr running as a different user. Both the interrupted-signal and generic-failure paths in `execute_move()` now run a recursive ownership/permission cleanup over the destination folder before giving up.

---

## [6.0.1]

### 🐛 Fixed
-   **A real force run filled an archive disk to 0 bytes free despite the safety margin**, in both Interactive and Auto mode. The plan is built from one free-space snapshot taken before any moves run; on a long run, real usage can drift before a given move's turn comes up (another share's own run, new downloads landing on the same disk, anything else writing there during the window) and the stale plan never re-checks. Added a live re-check right before each individual move executes — if the margin's gone by then, that one move is skipped with a clear message instead of running anyway. Confirmed live: a disk already at 0 free is now correctly excluded as a planning candidate entirely.

---

## [6.0.0]

### ✨ Added
-   **Archive disks are now per-share**, not one global list — configured together with disk exclusions in `-C`: pick a share, pick its archive disks, pick its excluded disks (a disk in both is treated as excluded, with a warning), then set the archive safety margin if any were picked. `TVSHOWS` and `MOVIES` can each have their own archive disks now.
-   **`-C` rebuilt as an arrow-key menu** (Up/Down + Enter): choose what to configure (Pushover, Email, TMDB, Per-Share Disks), make the change, land back on the menu, `Exit` or `Ctrl+C` when done — instead of the old fixed sequence of y/n prompts.
-   Per-share disk selection uses the same arrow-key + Spacebar multi-select widget the folder picker already used, with current settings pre-selected when you reopen a share.
-   Existing single-global-list configs auto-migrate to the `TVSHOWS` share the first time v6.0.0 loads them — no manual steps needed.

### 🐛 Fixed
-   **Archive disks all piling onto one disk.** The auto-planner (`-a`) took one free-space snapshot before planning and never updated it, so every off-air folder in a run independently scored against the same stale numbers and "won" the same single emptiest archive disk — confirmed live: a 600+ folder plan put nearly everything on one of six archive disks while the other five sat with terabytes free. Fixed by projecting each planned move's size onto its chosen disk immediately after picking it, so later folders in the same pass see it as less free. Confirmed live afterward: a comparable run spread 64-119 folders across all six archive disks instead of dumping ~500 onto one.
-   A `read -p "Press Enter..."` in the new `-C` menu loop had no `|| true` guard, so EOF (piped/non-interactive input running out, e.g. during scripted testing) killed the whole script under `set -e` instead of returning to the menu.

---

## [5.7.1]

### ✨ Added
-   Scan phases now print a random on-theme quip, Sonarr/Radarr-loading-screen style (`Reticulating fragmented splines...`, `Asking disk9 nicely to make some room...`, etc.) alongside the existing `"Scanning..."`/`"Generating Consolidation Plan..."` lines. Purely cosmetic, no behavior change.

---

## [5.7.0]

### ✨ Added
-   **`-X` now asks about unmatched shows at the end of the run.** A folder with a TVDB tag that TMDB couldn't resolve gets collected during the scan (untagged folders are excluded from this — nothing to key an override against). If any turned up, `-X` offers to resolve them one at a time: mark Active, mark Off-air, or skip (asked again next run).
-   A manual classification is written as `ManualActive`/`ManualOffair` in the cache and treated as **settled** going forward — never re-queried against TMDB, same as a real `Ended`/`Canceled` result, so it's only ever asked once per show.
-   Verified live end to end with a real unmatched tvdb id: collected, asked, marked off-air, correctly classified afterward, and correctly skipped (not re-asked) on a second `-X` run.

---

## [5.6.1]

### 🩹 Fixed
-   **Critical: the `-C` wizard's Archive Disks prompt had no y/n gate like every other section**, and a blank Enter there meant "clear it." Running `-C` to touch something else (Pushover, mail, TMDB) and just pressing through wiped the saved archive disk list and margin. Now matches the same "Configure/update? (y/n)" pattern as the other sections — skip leaves it untouched, only an explicit yes lets blank mean clear.

### ✨ Added
-   Interactive Mode's folder-filter prompt (fragmented-only vs. show-all) now defaults to fragmented-only on a bare Enter, matching its own "(Recommended)" label.

---

## [5.6.0]

### ✨ Added
-   **Fragmentation stats in the interactive picker.** Each folder now shows disk count + % fragmented to the right, e.g. `5 disks, 3% frag`. The percentage is the share of bytes *not* on whichever disk already holds the most — a folder spread across 5 disks but 97% consolidated onto one of them reads as low-fragmentation, not alarming. Precomputed once up front alongside size/status, so redraws stay instant. Verified against real TVSHOWS data (a 5-disk show that was actually only 3% fragmented, mostly stray leftover files).

### 🩹 Fixed
-   The `●`/`◐` status icons in the interactive picker were backwards relative to their own legend — a genuinely fragmented folder showed the "already on one disk" icon and vice versa. Fixed the assignment logic to match the legend.

---

## [5.5.0]

### ✨ Added
-   **Archive rebalancing is bidirectional again, proactively.** An active show sitting on an archive disk (revived after being archived, or just predating the feature) now gets freed back off it automatically, same as off-air shows get moved onto one. Runs on every normal scan — in practice this only ever touches the rare folder actually on the wrong side of the boundary, not the whole active library. (Supersedes the one-directional-only decision in 5.4.0.)
-   **Off-air folders now fall back to a normal disk if no archive disk has room**, instead of being skipped entirely. Archive disks are a preference, not a hard requirement — an off-air show still gets consolidated somewhere even when archive space is tight.
-   Verified live: an active (uncached) folder planted directly on an archive disk was correctly freed onto a normal disk.

---

## [5.4.1]

### 🩹 Fixed
-   **Critical: `-X` died mid-scan the moment any folder's TVDB tag had no corresponding TMDB match.** `tmdb_find_by_tvdb()`'s pipeline ended in `grep`, and grep exits 1 on no-match — not an error, just an empty result, but under `set -e` it killed the whole cache refresh instantly. Confirmed live on a real `-X` run partway through 907 folders. Guarded with `|| true` so a no-match now correctly falls through to the existing "no TMDB match" handling instead of aborting.

---

## [5.4.0]

### ✨ Added
-   **Archive rebalancing.** A folder already on a single disk used to be invisible to the scanner ("already consolidated, nothing to do") even if that disk was wrong for it. Now an off-air show sitting on a normal disk (not yet on an archive disk) gets picked back up and replanned onto an archive disk, same as any fragmented folder.
-   Deliberately **one-directional**: active shows already on an archive disk are never chased back off — too much churn for too little benefit across a large active library. Prevention is left to unRAID's own native per-share **Excluded Disks** setting: exclude the archive disk from any share with active content, so new/active writes never land there in the first place. This script's off-air routing still reaches the disk directly, bypassing the share-level exclusion on purpose.
-   Verified live: seeded a cached "Ended" status for a test folder sitting on a normal disk, ran a real consolidation, confirmed it was picked up and moved onto the archive disk.

---

## [5.3.1]

### 🩹 Fixed
-   **TMDB classification only accepted a classic v3 API key.** A v4 Read Access Token (the long JWT TMDB's own site shows first now) was sent the same way (`?api_key=`) and rejected with `"Invalid API key"`. Now auto-detects the token's shape (a JWT contains two literal dots) and uses an `Authorization: Bearer` header for v4 tokens automatically — both formats work with no user-facing config difference. Verified live against the real TMDB API with an actual v4 token.

---

## [5.3.0]

### ✨ Added
-   **Configured Options summary.** Every run now prints what's loaded from `.consld8.conf` right after the version banner — Pushover/mail/TMDB configured status, archive disks + margin, and every per-share disk exclusion currently set. Silently skipped when no config file exists yet. Shown in every mode, before any scanning begins.

### 🧪 Verified
-   Ran a full dry-run across all 907 real TVSHOWS folders (no letter filter): completed cleanly, zero errors, 354 folders identified as needing consolidation.

---

## [5.2.0]

### ✨ Added
-   **Move-time estimate.** Before executing a plan, both modes now print the total data size across every folder being moved. During execution, each folder's move is timed (no blind upfront guessing) and the running observed throughput prints a live "Estimated time remaining" after every completed folder, calibrated to the actual measured speed on this run/these disks. Dry runs skip the live ETA (nothing real to time) but still show the plan size total.
-   Verified live with a real multi-disk test move: correct per-folder duration and overall totals.

---

## [5.1.1]

### 🩹 Fixed
-   **Critical: the bare `rsync` call in `execute_move()` was never guarded.** Under `set -e`, *any* nonzero rsync exit — not just a signal interruption, but network blips, permission errors, a full disk — killed the whole script instantly via the generic `[FATAL]` trap. The intended `"WARNING: Rsync failed, skipping cleanup"` branch was unreachable dead code; confirmed live when rsync was interrupted mid-transfer by an external signal while running under `screen`.
-   Now captures rsync's real exit status explicitly: `0` still runs cleanup as before; any other real failure prints the warning and continues to the next fragment/folder as originally intended; exit `20` (rsync's own code for "received SIGINT, SIGTERM, or SIGHUP") stops cleanly with a clear message instead of a scary FATAL dump — confirms already-copied files were safely removed from source, the in-flight file at interruption time was not, and that re-running is safe.

---

## [5.1.0]

### ✨ Added
-   **Off-air show classification + archive disks.** Folders with a Sonarr-style TVDB tag (`Name (Year) {tvdb-NNNNN}`) can now be checked against TMDB's real show status (`Returning Series`/`Ended`/`Canceled`) via a new `-X` cache-refresh pass. Configure a TMDB API key and tag specific disks as "archive" via `-C`.
-   Archive disks become the **exclusive** destination for off-air (ended/canceled) folders, with a smaller, separately configurable safety margin so they get packed tighter. Still-airing folders are excluded from archive disks entirely, keeping room to grow elsewhere.
-   No TMDB key / no archive disks configured = **zero behavior change** from v5.0.0 — fully opt-in.
-   Classification is **cache-only** during normal `-a`/`-I` runs (no network calls) — only `-X` talks to TMDB, and it skips shows already cached as terminal (Ended/Canceled never gets re-checked), so repeated refreshes stay cheap and fast.
-   Verified live against a real 907-folder TVSHOWS share: TVDB-tag extraction matched 905/907 folders, and archive-disk routing correctly excluded the configured archive disk for every active folder while still completing a normal plan on other disks.

---

## [5.0.0]

Version bump marking the current stable release after the full v4.x fix/feature series (multi-pool support, read-only share config check, letter filter, disk exclusions, Pushover/email reports, arrow-key folder picker, and the tput/`set -e` crash fixes). No functional changes from v4.3.1. Canonical script file renamed `consld8-auto-v4.sh` → `consld8-auto-v5.sh`; old file moved to `archive/`.

---

## [4.3.1]

### 🩹 Fixed
-   **Critical: the arrow-key folder picker could crash on open.** `tput lines` can exit non-zero (e.g. an unrecognized `$TERM` in some SSH/User Scripts sessions) — confirmed live on a real run, right after `"Scanning for subfolders..."`. Under `set -e` this killed the script the instant the picker opened. Guarded the assignment so a failing `tput` falls back to a 24-line default instead of aborting.

### ✨ Added
-   **Version banner** now prints first, in every mode (including `-C`), before anything else.

---

## [4.3.0]

### ✨ Added
-   **Arrow-key folder picker.** Interactive Mode's folder selection is now a real TUI: Up/Down moves a highlighted cursor, Space toggles the highlighted folder, Enter confirms. Typed input (`1-6`, `1,3,5`, `A`, `D`) still works exactly as before — start typing a digit/comma/dash and it switches to line-entry mode until Enter.
-   Runs in the terminal's alternate screen buffer with a scrolling viewport (`N more above/below`), so a 600-folder list redraws in place instead of flooding scrollback.
-   Folder size and fragmented/consolidated status are computed once up front and cached — redraws are instant instead of re-running `du`/`find` on every keypress.
-   Status icon per folder (`●` fragmented vs `◐` already on one disk) and unicode box-drawing borders around the picker panel.

---

## [4.2.1]

### 🩹 Fixed
-   **Additional named pools (e.g. a second pool called `zrust`) were invisible.** `get_disk_paths()` only ever checked `/mnt/disk*` and a single hardcoded `/mnt/cache` — any other configured pool was never scanned as a source of existing fragments and could never be chosen as a consolidation destination. Now discovers every configured pool read-only from `/boot/config/pools/*.cfg`, falling back to `/mnt/cache` alone if that directory isn't present (older unRAID releases pre-multi-pool).

---

## [4.2.0]

### ✨ Added
-   **"Try to consolidate?" confirm:** Interactive Mode now asks `Try to consolidate N folder(s) to one drive?` right after you pick folders, before any disk scanning begins (Enter = Yes; No cancels cleanly, separate from the later final move confirmation).
-   **Read-only unRAID share config check:** both modes now read the share's actual config (`/boot/config/shares/<Share>.cfg`) and print its real Allocation Method + Split Level, warning (never blocking) when they're not set to resist re-fragmentation (Allocation isn't `High-water`, or Split Level is `0`/unset) — the exact settings called out in the Cause/Fix section above.

---

## [4.1.0]

### ✨ Added
-   **Letter filter (`-n <spec>`):** restrict which folders are listed/planned by first letter, in both Interactive and Automatic mode. Accepts single letters, ranges, and comma lists: `A-C`, `A,B,D`, mixed `A-C,F`. Use `#` to include/exclude names that don't start with `A-Z`. Prompts interactively when not passed and not running fully non-interactively.
-   **Per-share disk exclusions:** configured via `-C`, mirroring unRAID's own per-share Included/Excluded disks setting. A disk marked excluded for a share is never chosen as a *new* destination — existing fragments already sitting on it are still merged off of it onto an allowed disk, same as unRAID's own exclusion semantics. Stored in `.consld8.conf` as `EXCLUDE_DISKS__<SHARE>`.

### 📝 Note on unRAID share settings
This script only controls where **existing** fragments get consolidated to. It does not change your share's own unRAID configuration, so for consolidation to actually stick, set each share's **Allocation method** to **High-water** and **Split level** to at least **1** in unRAID's own Shares settings:
-   **High-water** keeps new writes landing on the disk with the most free space until a threshold, rather than unRAID's default most-free-first behavior scattering files evenly across every disk — fewer new fragments to begin with.
-   **Split level 1** stops unRAID's own allocator from splitting a single top-level folder (e.g. `TVSHOWS/Breaking Bad/`) across multiple disks on new writes — without it, unRAID can re-fragment a folder this script just consolidated the next time a new episode/file is added to it. Split level 2 additionally protects the next directory level down (e.g. season subfolders) if you care about that too.

---

## [4.0.0]

### 🩹 Fixed
-   **Critical: silent script death during Automatic Mode scans.** Several `[ cond ] && cmd` statements were the last command executed in a loop/function body. On some bash builds (confirmed on bash 5.3) this silently triggers `set -e` and kills the script with no error message, right after `"Scanning initial disk state..."` — no files moved, no error shown. Converted every such statement to an explicit `if` block.
-   Added `set -o errtrace` plus a global `ERR` trap so any future failure prints the exact line, command, and exit code instead of dying silently.

### ✨ Added
-   **Startup banner:** every run now prints the full usage/flags list and states its current mode (dry-run vs. force) with a Ctrl+C-to-cancel reminder before any scanning begins.
-   **Interactive multi-select:** folder selection now accepts ranges and comma lists in one entry (`1-6`, `1,3,5`, or mixed `1-3,6`), toggling all of them at once instead of one screen redraw per selection — much faster with large folder counts.
-   **Confirmation defaults to Yes:** the `Proceed with consolidation?` prompt now accepts a bare Enter as Yes.
-   **Positional base-share path:** a trailing path argument now works as a shorthand for `-L` (e.g. `consld8-auto -a -f /mnt/user/TVSHOWS`), handy for User Scripts/cron one-liners.
-   **Pushover & email reports:** new `-C` one-time setup wizard configures Pushover push notifications and/or an email report recipient (with a live test send), saved to a local `.consld8.conf` (`chmod 600`). New `-p` / `-m` flags send a report after a completed (non-dry-run) run listing every folder moved + its destination disk, plus each disk's free space before vs. after.

---

## [3.0.0]

### ✨ Added
-   **Interactive Mode multi-folder toggle selection:** toggle individual folders by number, press `A` to toggle all/none, `D` when done. Auto-selects the best destination disk per folder using the same scoring as Auto Mode (file count priority, then free space fallback). Displays the full plan for review before any files move.
-   Extracted `init_disk_state()` and `find_best_disk_for_folder()` helpers, shared between Interactive and Auto modes.

---

## [2.2.0]

### 🩹 Fixed
-   **Comprehensive fix for folder names containing spaces.** Replaced all brace-expanded disk loops (`/mnt/{disk*,cache}`) with a helper function (`get_disk_paths`) that returns a pre-built array, ensuring variable expansion with spaces is always safe. Replaced all `find | while read` patterns with `find -print0 | while IFS= read -r -d ""` throughout. Ensured all path variables used in commands are consistently quoted.

---

## [2.1.1]

### 🩹 Fixed
-   Corrected a syntax error in the `is_consolidated` function where an `if` statement was not closed with `fi`, causing the script to fail on execution.

---

## [2.1.0]

### ✨ Added
-   Added flag `-s <GB>` to non-interactively set the minimum free space Safety Buffer in Gigabytes, overriding the default. Input validation ensures a positive integer is provided.

---

## [2.0.0]

### ✨ Added
-   **Major release: full support for non-interactive execution (Cron/Automation).** New flag `-L <path>` to non-interactively set the base share path (e.g., `/mnt/user/TVSHOWS`). When both `-a` (Automatic Mode) and `-L` are provided, the script now bypasses all interactive prompts (Share Selection, Safety Margin, and Scan Verbosity), using script defaults for true non-interactive execution.

---

## [1.2.2] - 2025-12-03

### 🩹 Fixed
-   Fixed a **color error** in 'Progress Only' (Mode 3) scan output where the ANSI reset code (`\033[0m`) was printing literally due to incorrect `printf` formatting. The progress line is now correctly formatted and displayed.

---

## [1.2.1]

### ✨ Added
-   Implemented the **'Progress Only' (Mode 3)** scan verbosity option for Automatic Mode. This mode displays only a real-time folder count during the scan phase, hiding detailed planning output for cleaner console operation.

---

## [1.1.0]

### 🩹 Fixed & Improved
-   **Dry Run Clarity:** Enhanced the `[DRY RUN]` message within the `execute_move` function to explicitly remind the user that the `-f` flag is required at script start to perform actual file movement.
-   Corrected the `shopt s nullglob` syntax in the script's header to `shopt -s nullglob` for robust operation.

---

## [1.0.3]

### ✨ Added
-   **Interactive Verbosity Prompt (Automatic Mode):** Added a new interactive step in Automatic Mode to prompt the user on how much detail to display during the planning phase (e.g., whether to show skipped, already-consolidated folders).
-   **Safety Margin Configuration:** The script now prompts the user to set the **minimum required free space** (safety margin, default 200 GB) in GB before running the automated scan. This value is used in planning to prevent overfilling target disks.

### 🩹 Fixed & Improved
-   **Share Selection Robustness:** Corrected a syntax error in the `select_base_share` function that caused an unexpected script termination (`unexpected EOF error`) under certain conditions.
-   Minor code refactoring and improved color-coded prompts for better terminal readability.

---

## [1.0.2] - Initial Feature Release

### ✨ Added
-   **Interactive Mode (`-I`):** Implemented a full interactive workflow allowing manual selection of the base share, the specific fragmented folder, and the final destination disk.
-   **Automated Mode (`-a`):** Implemented the core auto-planning logic based on maximizing existing data to minimize I/O:
    -   Calculates the required space for full consolidation.
    -   Filters out disks that would violate the Safety Margin (using a fixed default of 200GB).
    -   Prioritizes the safe disk with the **highest existing file count** for the specific folder.
-   **Pre-Consolidation Check:** Added the `is_consolidated` function to efficiently skip folders that already reside on a single disk.
