#!/bin/bash
set -e # Exit immediately if a command exits with a non-zero status.
set -o errtrace # Propagate the ERR trap into functions/subshells so failures aren't silent.
# consld8-auto - Fully Automated or Interactive Consolidation for unRAID (v6.0.6)
VERSION="6.0.6"
# --- Version Notes ---
# v6.0.6: FEATURE - -D (Disk Migration mode) is now fully arrow-key driven
#         instead of requiring a typed '<source>:<target1,target2,...>'
#         argument - run -D alone and pick the source disk to drain with the
#         same arrow_single_select used elsewhere, then the target disk(s)
#         with the same arrow_multi_select (Spacebar to toggle, Enter to
#         confirm) used by the -C per-share disk picker. Verified correct on
#         a real pty (not piped stdin, which has its own key-timing quirks
#         unrelated to real terminal use): selected disk8 as source and disk6
#         as target, both landed correctly, plan generated correctly.
#         FIX - While testing this, found the three arrow-key widgets'
#         (single-select, multi-select, the folder picker) main per-keypress
#         `read -rsn1` had no EOF guard - same class of bug fixed several
#         times earlier in this file (grep, rsync, the -C "Press Enter"
#         prompts): if stdin ever closes while a picker is waiting on a key
#         (dropped SSH session, closed terminal), it would crash the whole
#         script under `set -e` instead of just exiting the picker. Guarded
#         all three with `|| break`.
#
# v6.0.5: FEATURE - Safety margins (-s and the archive margin set via -C) can
#         now be a percent of each disk's own total capacity (e.g. '10%'),
#         not just a fixed GB number. A fixed GB margin means the same
#         reserve on a 2TB pool as on a 7.3TB array disk; percent scales
#         naturally per disk instead. Plain numbers still mean GB exactly as
#         before - fully backward compatible with existing configs. New
#         resolve_margin_kb() resolves a margin spec to a KB amount for one
#         specific disk (percent has to be resolved per-disk, not once
#         globally, since the same "10%" is a different absolute amount on
#         different-sized disks); replaces the old single precomputed
#         ACTIVE_MIN_FREE_KB/ARCHIVE_MIN_FREE_KB globals at every margin
#         check site in all three modes (Interactive, Auto, Disk Migration).
#         init_disk_state() now also tracks each disk's total capacity
#         (DISK_TOTAL_KB) alongside free space to support this. Verified
#         live against a real disk: 1% margin passed moves through, 95%
#         margin correctly rejected every one for lack of room.
#
# v6.0.4: FEATURE - New -D <source>:<target1,target2,...> flag: Disk Migration
#         mode. Moves a share's folders off one named disk onto one or more
#         named target disks, round-robin (folder 1 -> first target, folder 2
#         -> next, etc), fully consolidating each folder as it moves via the
#         same execute_move() every other mode uses. Built for manually
#         draining/rebalancing a disk - e.g. clearing one before removing it,
#         or spreading a pile of shows that landed on one disk back out.
#         Archive-disk preference is intentionally skipped here (the named
#         target always wins, since the user chose it explicitly), but the
#         safety margin and any configured per-share disk exclusions are
#         still enforced - a target without room, or excluded for the share,
#         is skipped in favor of the next one in rotation. Verified live:
#         real folders found on a real source disk, an excluded target
#         correctly skipped every round, and genuine round-robin alternation
#         confirmed across two valid targets.
#         Also factored the near-identical confirm+execute+notify block that
#         Interactive and Auto mode each had their own copy of into one
#         shared confirm_and_execute_plan(), used by all three modes now.
#
# v6.0.3: FEATURE - Round-robin tie-break on destination disk picks. Disk
#         selection always preferred whichever qualifying disk had the most
#         free space as its final tie-break, which tends to pick the exact
#         same single disk for every folder in a run once others are tied
#         (most commonly: several active folders all freed off an archive
#         disk at once, where none of them have any existing files on any
#         normal disk yet). Piling many different active shows onto one disk
#         works against how many can stream from it at once. New
#         pick_best_candidate() keeps the real efficiency signal - a disk
#         already holding most of a folder's files always wins outright,
#         since that only ties when every candidate is equally fresh - but
#         when disks are genuinely tied, rotates through them instead of
#         always taking the emptiest. Replaces the plain sort+head used in
#         both Interactive and Auto mode (and the unused dead-code twin).
#
# v6.0.2: FIX - Two related ownership bugs found live on the same real folder.
#         (1) execute_move() created the new top-level destination folder with
#         `mkdir -p` before rsync ran, but never set its ownership. rsync -a
#         preserves ownership on everything it transfers, but a trailing
#         slash on both source and destination makes rsync treat the
#         top-level dest folder as already-existing and never touch its own
#         metadata - so that one folder ended up owned by whoever happened to
#         invoke the script (root over SSH/screen, nobody via User Scripts
#         plugin). Now explicitly chown nobody:users / chmod 777 right after
#         mkdir, every time.
#         (2) An interrupted/failed rsync (confirmed live: ran out of disk
#         space mid-transfer) left empty season folders behind owned by
#         root:root, mode 700 - rsync creates directories restrictively while
#         still populating them and only relaxes them to match the source
#         once that directory's own transfer finishes, so an interrupted one
#         gets stuck mid-state, invisible/inaccessible to Sonarr/Radarr
#         running as a different user. Both the interrupted-signal and
#         generic-failure branches now run a recursive chown/chmod cleanup
#         over the destination folder before giving up.
#
# v6.0.1: FIX - A real force run filled an archive disk to 0 bytes free despite
#         the safety margin, in both Interactive and Auto mode. The plan is
#         built from one free-space snapshot taken before any moves run; for a
#         long run (many large folders), real usage can drift before a given
#         move's turn comes up - another share's own run, new downloads
#         landing there, anything else writing to the same disk during the
#         window - and the stale plan never re-checks. Added
#         verify_move_still_safe(): right before each individual move
#         executes, live free space is checked again against the same margin
#         rule planning used; if it's gone, that one move is skipped with a
#         clear message instead of running anyway. Confirmed live: a disk at
#         0 free is now correctly excluded as a planning candidate entirely.
#
# v6.0.0: FEATURE - Archive Disks are now per-share instead of one global list,
#         matching how disk exclusions already worked (configured together in
#         -C: pick a share, then archive disks, then excluded disks, with
#         overlap resolved in favor of exclusion). Existing single-list configs
#         auto-migrate to the TVSHOWS share on first load, so nothing breaks.
#         -C itself is rebuilt as an arrow-key menu (Up/Down/Enter) instead of
#         a fixed sequence of y/n prompts - pick what to change, make the
#         change, land back on the menu, Exit or Ctrl+C when done. Disk
#         selection (archive/excluded) is the same arrow-key + Spacebar
#         multi-select widget the folder picker already used.
#         FIX - The auto-planner (-a) scored every folder against a single
#         free-space snapshot taken before planning started and never updated
#         it, so an entire run's worth of off-air folders all independently
#         "won" the same single emptiest archive disk and piled onto it -
#         confirmed live (600+ plan, nearly all landing on one of 6 archive
#         disks despite the other 5 having terabytes free). Fixed by
#         projecting each planned move's size onto its chosen disk immediately
#         after picking it, so later folders in the same pass see reduced free
#         space there - confirmed live afterward: a comparable run spread
#         64-119 folders across all 6 archive disks instead of dumping ~500
#         onto one.
#         Also fixed, same class of bug as before: a bare `read -p "Press
#         Enter..."` in the new -C menu loop had no `|| true` guard, so EOF
#         (piped/non-interactive input running out) killed the whole script
#         under `set -e` instead of just returning to the menu.
#
# v5.7.1: FEATURE - Scan phases now print a random on-theme quip, Sonarr/
#         Radarr-loading-screen style ("Reticulating fragmented splines...",
#         "Asking disk9 nicely to make some room...", etc.) alongside the
#         existing "Scanning..."/"Generating Consolidation Plan..." lines.
#         Purely cosmetic - picked from SCAN_QUIPS, no behavior change.
#
# v5.7.0: FEATURE - -X now asks about unmatched shows at the end of the run.
#         A folder with a TVDB tag that TMDB couldn't resolve gets collected
#         during the scan (untagged folders are skipped from this - nothing
#         to key an override against); if any turned up, -X offers to
#         resolve them one at a time: mark Active, mark Off-air, or skip
#         (asked again next run). A manual classification is written as
#         ManualActive/ManualOffair in the cache and is treated as settled
#         going forward - never re-queried against TMDB, same as a real
#         Ended/Canceled result, so it's only ever asked once per show.
#         Verified live with a real unmatched tvdb id end to end: collected,
#         asked, marked off-air, correctly classified afterward, and
#         correctly skipped (not re-asked) on a second -X run.
#
# v5.6.1: FIX - The -C wizard's Archive Disks prompt had no y/n gate like
#         every other section, and a blank Enter there meant "clear it" -
#         running -C to touch something else and just pressing through
#         wiped the saved archive disk list and margin. Now matches the
#         same "Configure/update? (y/n)" pattern as Pushover/Mail/TMDB:
#         skip leaves it untouched, only an explicit yes lets blank mean
#         clear.
#         FEATURE - Interactive Mode's folder-filter prompt (fragmented-
#         only vs. show-all) now defaults to fragmented-only on a bare
#         Enter, matching its own "(Recommended)" label.
#
# v5.6.0: FEATURE - Interactive picker now shows disk count + % fragmented
#         to the right of each folder, e.g. "5 disks, 3% frag" - % is the
#         share of bytes NOT on whichever disk already holds the most, so
#         a folder spread across many disks but 95% consolidated onto one
#         of them reads as low-fragmentation, not alarming. Precomputed
#         once up front alongside size/status, same as those.
#         FIX - The ●/◐ status icons were backwards relative to their own
#         legend: a truly fragmented folder showed the "already on one
#         disk" icon and vice versa. Fixed the assignment to match the
#         legend instead of changing the legend.
#
# v5.5.0: FEATURE - Archive rebalancing is bidirectional again, proactively:
#         an active show sitting on an archive disk (revived after being
#         archived, or just predating the feature) now gets freed back off
#         it automatically, same as off-air shows get moved onto one. Runs
#         on every normal scan, not just under space pressure - in practice
#         this only ever touches the rare folder that's actually on the
#         wrong side of the boundary, not the whole active library.
#         FEATURE - Off-air folders now fall back to a normal disk if no
#         archive disk has room, instead of being skipped entirely. Archive
#         disks are a preference, not a hard requirement - an off-air show
#         still gets consolidated somewhere even when archive space is
#         tight (e.g. because active content is squatting on it until the
#         rebalance above catches up).
#         Verified live: an active (uncached) folder planted directly on
#         an archive disk was correctly freed onto a normal disk.
#
# v5.4.1: FIX - Critical: -X died mid-scan the moment any folder's TVDB tag
#         had no corresponding TMDB match. tmdb_find_by_tvdb()'s pipeline
#         ended in 'grep', and grep exits 1 on no-match - not an error, just
#         an empty result, but under 'set -e' it killed the whole cache
#         refresh instantly. Confirmed live on a real -X run partway through
#         907 folders. Guarded with '|| true' so a no-match now correctly
#         falls through to the existing "no TMDB match" handling instead of
#         aborting.
#
# v5.4.0: FEATURE - Archive rebalancing. A folder already on a single disk
#         used to be invisible to the scanner ("already consolidated,
#         nothing to do") even if that disk was wrong for it. Now an
#         off-air show sitting on a normal disk (not yet on an archive
#         disk) gets picked back up and replanned onto an archive disk,
#         same as any fragmented folder. Deliberately one-directional:
#         active shows already on an archive disk are never chased back
#         off - that's left to unRAID's own native per-share Excluded
#         Disks setting (exclude the archive disk from any share with
#         active content, so new/active writes never land there to begin
#         with; this script's off-air routing still reaches it directly,
#         bypassing the share-level exclusion on purpose).
#
# v5.3.1: FIX - TMDB classification only accepted a classic v3 API key
#         (?api_key= query param). A v4 Read Access Token (the long JWT
#         TMDB's own site now shows first) was sent the same way and
#         rejected with "Invalid API key". Now auto-detects token shape
#         (a JWT contains two literal dots) and uses an Authorization:
#         Bearer header for v4 tokens automatically - both formats work
#         with no user-facing config difference. Verified live against
#         the real TMDB API with an actual v4 token.
#
# v5.3.0: FEATURE - Every run now prints a "Configured Options" summary
#         right after the version banner (when .consld8.conf exists):
#         Pushover/mail/TMDB configured status, archive disks + margin,
#         and every per-share disk exclusion currently set. Silently
#         skipped when no config file exists yet. Shown in every mode,
#         before any scanning begins.
#
# v5.2.0: FEATURE - Move-time estimate. Before executing a plan, both modes
#         now print the total data size across every folder being moved.
#         During execution, each folder's move is timed (no blind upfront
#         guessing) and the running observed throughput is used to print a
#         live "Estimated time remaining" after every completed folder,
#         based on actual measured speed on this run/these disks. Dry runs
#         skip the live ETA (nothing real to time) but still show the plan
#         size total. Verified live: real multi-disk test move showed
#         correct per-folder duration and overall totals.
#
# v5.1.1: FIX - Critical: the bare `rsync ...` call in execute_move() was
#         never guarded, so under 'set -e' ANY nonzero rsync exit (not just
#         a signal interruption - network blips, permission errors, a full
#         disk) killed the whole script instantly via the generic FATAL
#         trap. The intended "WARNING: Rsync failed, skipping cleanup" else
#         branch was unreachable dead code. Captured rsync's real exit
#         status explicitly: 0 still runs cleanup as before; any other
#         real failure now prints the warning and continues to the next
#         fragment/folder as originally intended; exit 20 specifically
#         (rsync's own code for "received SIGINT, SIGTERM, or SIGHUP") now
#         stops cleanly with a clear message instead of a scary FATAL dump
#         - confirms already-copied files were safely removed from source,
#         the in-flight file at interruption time was not, and that
#         re-running is safe (rsync skips what's already copied).
#
# v5.1.0: FEATURE - Off-air show classification + archive disks. Folders with
#         a Sonarr-style TVDB tag ('Name (Year) {tvdb-NNNNN}') get checked
#         against TMDB's show status (Returning Series/Ended/Canceled) via a
#         new -X cache-refresh pass, configured through -C along with a
#         TMDB API key. Disks tagged "archive" (also via -C) then become the
#         exclusive destination for off-air folders and get a smaller,
#         separately configurable safety margin (packed tighter); still-airing
#         folders are excluded from archive disks entirely, keeping room to
#         grow elsewhere. No TMDB key / no archive disks configured = zero
#         behavior change from v5.0.0. Classification is cache-only during
#         normal runs (no network calls), so -a/-I stay fast and offline-safe;
#         only -X talks to TMDB, and skips shows already cached as terminal.
#
# v5.0.0: Version bump marking the current stable release after the full
#         v4.x fix/feature series (multi-pool support, read-only share
#         config check, letter filter, disk exclusions, Pushover/email
#         reports, arrow-key folder picker, and the tput/set-e crash
#         fixes). No functional changes from v4.3.1.
#
# v4.3.1: FIX - `tput lines` can exit non-zero (e.g. unrecognized $TERM in
#         some SSH/User-Scripts sessions), which under 'set -e' killed the
#         script the instant the arrow-key folder picker opened. Guarded
#         the assignment so a failing tput falls back to a 24-line default
#         instead of aborting.
#         FEATURE - Version banner now prints on every run, in every mode
#         (including -C), before anything else.
#
# v4.3.0: FEATURE - Interactive folder picker is now a real arrow-key UI:
#         Up/Down moves a highlighted cursor, Space toggles the highlighted
#         folder, Enter confirms. Typed input (numbers/ranges/lists/A/D)
#         still works exactly as before — just start typing a digit, comma,
#         or dash and it switches to line-entry mode until you press Enter.
#         Runs in the terminal's alternate screen buffer so a 600-folder
#         list redraws in place instead of flooding scrollback, with a
#         scrolling viewport ("N more above/below") sized to the terminal.
#         Folder size and fragmented/consolidated status are now computed
#         once up front and cached, instead of re-running du/find on every
#         single keypress — redraws are instant even on large shares.
#         Added a status icon per folder (fragmented vs. already on one
#         disk) and unicode box-drawing borders around the picker panel.
#
# v4.2.1: FIX - get_disk_paths() only ever checked /mnt/disk* and the single
#         hardcoded /mnt/cache, so any additional named pool (e.g. a second
#         pool called "zrust") was invisible: never scanned as a source of
#         existing fragments, never usable as a consolidation destination.
#         Now discovers every configured pool read-only from
#         /boot/config/pools/*.cfg, falling back to /mnt/cache alone if that
#         directory isn't present (older unRAID releases pre-multi-pool).
#
# v4.2.0: FEATURE - Interactive Mode now asks "Try to consolidate N folder(s)
#         to one drive?" right after folder selection, before any disk
#         scanning begins (Enter = Yes; No cancels cleanly).
#         FEATURE - Both modes now read unRAID's own share config
#         (/boot/config/shares/<Share>.cfg, read-only) and print the
#         share's actual Allocation Method + Split Level, warning (never
#         blocking) if they're not set to resist re-fragmentation
#         (Allocation != High-water, or Split Level 0/unset).
#
# v4.1.0: FEATURE - New -n <spec> flag (and an interactive prompt when not
#         passed) restricts which folders are listed/planned by first letter.
#         Accepts single letters, ranges, and comma lists: 'A-C', 'A,B,D',
#         mixed 'A-C,F'. Use '#' to include/exclude names that don't start
#         with A-Z. Works in both Interactive and Automatic modes.
#         FEATURE - Per-share disk exclusions, configured via -C, mirroring
#         unRAID's own per-share Included/Excluded disks: a disk marked
#         excluded for a share is never chosen as a NEW destination, but
#         fragments already sitting on it are still merged off of it onto an
#         allowed disk. Stored in .consld8.conf as EXCLUDE_DISKS__<SHARE>.
#
# v4.0.0: FIX - Critical: several '[ cond ] && cmd' statements were the last
#         command run in a loop/function body. On some bash builds (confirmed
#         on bash 5.3) this silently triggers 'set -e' and kills the script
#         with no error message, right after "Scanning initial disk state...".
#         Converted every such statement to an explicit if-block, and added
#         'set -o errtrace' plus a global ERR trap so any future failure
#         prints the exact line/command/exit code instead of dying silently.
#         FEATURE - Startup banner: every run now prints the full usage/flags
#         list and states its current mode (dry-run vs force) with a
#         Ctrl+C-to-cancel reminder before any scanning begins.
#         FEATURE - Interactive folder selection now accepts ranges and comma
#         lists in one entry (e.g. '1-6', '1,3,5', or mixed '1-3,6'), toggling
#         all of them at once instead of one redraw per selection.
#         FEATURE - The 'Proceed with consolidation?' confirmation now
#         defaults to Yes on a bare Enter.
#         FEATURE - A trailing positional path argument now works as a
#         shorthand for -L (e.g. 'consld8-auto -a -f /mnt/user/TVSHOWS').
#         FEATURE - Added -C (one-time setup wizard), -p (Pushover push
#         notification), and -m (email report) flags. On a completed
#         (non-dry-run) move, the report lists every folder moved and its
#         destination disk, plus each disk's free space before vs. after.
#         Settings are saved to a local .consld8.conf (chmod 600).
#
# v3.0.0: FEATURE - Interactive Mode now supports multi-folder toggle selection.
#         - Toggle individual folders by number; press A to toggle all/none.
#         - Press D when done selecting.
#         - Auto-selects best destination disk per folder (same scoring as Auto Mode:
#           file count priority, then free space fallback).
#         - Displays full plan for review before any files move.
#         - Extracted init_disk_state() and find_best_disk_for_folder() helpers,
#           shared between Interactive and Auto modes.
#
# v2.2.0: FIX - Comprehensive fix for folder names containing spaces.
#         - Replaced all brace-expanded disk loops (/mnt/{disk*,cache}) with a
#           helper function (get_disk_paths) that returns a pre-built array,
#           ensuring variable expansion with spaces is always safe.
#         - Replaced all 'find | while read' patterns with 'find -print0 | while
#           IFS= read -r -d ""' to safely handle spaces and special characters
#           in folder names throughout the script.
#         - Ensured all path variables used in commands are consistently quoted.
#
# v2.1.1: FIX - Corrected a syntax error (line 170) in the 'is_consolidated'
#         function where the 'if' statement was not closed with 'fi', causing
#         the script to fail on execution.
#
# v2.1.0: ENHANCEMENT - Added flag -s <GB> to non-interactively set the minimum
#         free space Safety Buffer in Gigabytes, overriding the default. Input
#         validation ensures a positive integer is provided.
#
# v2.0.0: MAJOR RELEASE - Added full support for non-interactive execution (Cron/Automation).
#         - New Flag: -L <path> to non-interactively set the base share path (e.g., /mnt/user/TVSHOWS).
#         - Logic Update: When both -a (Automatic Mode) and -L are provided, the script
#           now bypasses all interactive prompts (Share Selection, Safety Margin, and
#           Scan Verbosity), using script defaults for true non-interactive execution.
#
# v1.2.2: Fixed a color error in 'Progress Only' (Mode 3) scan output where the
#         ANSI reset code ('\033[0m') was printing literally due to incorrect
#         printf formatting. The progress line is now correctly formatted.
#
# v1.2.1: Implemented the 'Progress Only' (Mode 3) scan verbosity option for
#         Automatic Mode, which displays only a real-time folder count during
#         the scan phase, hiding detailed planning output.
#
# v1.1.0: Enhanced the Dry Run Clarity message in execute_move to explicitly
#         remind the user that the -f flag is required at script start to
#         perform actual file movement. Also corrected the 'shopt -s nullglob'
#         syntax in the script's header.
#
# v1.0.3: Minor bug fixes for handling base share paths with trailing slashes.
#
# v1.0.2: Minor logic updates and cleanup, ensuring better robustness in find/du commands.
#
# v1.0.1: Initial release with Interactive (-I) and Auto Planning (-a) modes.
# -------------------
# --- Configuration & Constants ---
# Default settings
DEFAULT_SAFETY_BUFFER_GB="200"
BASE_SHARE="/mnt/user/TVSHOWS"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/.consld8.conf"
TMDB_CACHE_FILE="$SCRIPT_DIR/.consld8_tmdb_cache"
DEFAULT_ARCHIVE_SAFETY_BUFFER_GB="50"
# ---------------------------------
# --- ANSI Color Definitions ---
RESET='\033[0m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BLUE='\033[0;34m'
# ------------------------------

# --- Helper: Build disk path array ---
# Populates a nameref array with all array disks (/mnt/disk*) plus every configured
# pool (cache, and any additional named pool like /mnt/zrust), discovered read-only
# from /boot/config/pools/*.cfg so custom pool names beyond "cache" are never missed.
# Falls back to just /mnt/cache if the pools config dir isn't present/readable.
# Usage: get_disk_paths my_array
get_disk_paths() {
    local -n _out_array="$1"
    _out_array=()
    local d_path

    for d_path in /mnt/disk{1..99}; do
        if [ -d "$d_path" ]; then
            _out_array+=("$d_path")
        fi
    done

    local pool_cfg pool_name found_pool_cfg=false
    if [ -d /boot/config/pools ]; then
        for pool_cfg in /boot/config/pools/*.cfg; do
            [ -e "$pool_cfg" ] || continue
            found_pool_cfg=true
            pool_name=$(basename "$pool_cfg" .cfg)
            d_path="/mnt/$pool_name"
            if [ -d "$d_path" ]; then
                _out_array+=("$d_path")
            fi
        done
    fi

    if [ "$found_pool_cfg" = false ] && [ -d /mnt/cache ]; then
        _out_array+=("/mnt/cache")
    fi
}

usage(){
cat << EOF
consld8-auto v$VERSION
usage: consld8-auto [options:-h|-t|-f|-v|-a|-I|-L <path>|-s <GB>|-n <spec>|-p|-m|-C|-X|-D] [base_share_path]
This script has three modes:
1. Interactive Mode (Requires -I flag): Toggle-select folders; auto-picks best destination disk per folder.
2. Automatic Mode (Requires -a flag): Scans all folders and generates an optimized move plan.
3. Disk Migration (Requires -D flag): Arrow-key pick a source disk to drain and one or more
   target disk(s) for a share, then move every folder found there, round-robin.
options:
  -h      Display this usage information.
  -t      Perform a test run (Dry Run). No files will be moved.
  -f      Override test mode and force valid moves to be performed.
  -v      Print more information (recommended for auto mode).
  -a      *** Run in FULL AUTOMATIC PLANNING MODE ***
  -I      *** Run in INTERACTIVE MODE (Explicitly selected) ***
  -L <path> Set the base share path (e.g., /mnt/user/TVSHOWS) non-interactively.
            REQUIRED for non-interactive cron execution with -a.
            (A trailing positional path argument, e.g. '-a -f /mnt/user/TVSHOWS', works the same way.)
  -s <GB|N%> Sets the required minimum Safety Buffer, as a fixed number of Gigabytes (GB)
            or a percent of each disk's own total capacity (e.g. '10%'). Overrides
            default (${DEFAULT_SAFETY_BUFFER_GB} GB).
  -n <spec> Restrict folders by first letter, non-interactively. Accepts single letters,
            ranges, and '#' for names not starting A-Z, comma-separated (e.g. 'A-C', 'A,B,D', 'A-C,#').
  -p        Send a Pushover notification report when the run finishes moving files.
  -m        Send an email report when the run finishes moving files.
  -C        One-time setup wizard: configure Pushover/email report settings, per-share
            disk exclusions, and/or TMDB off-air classification + archive disks, then exit.
  -X        Refresh the off-air classification cache for the base share, then exit.
            Requires TMDB classification to be configured first via -C.
  -D        Disk Migration mode: arrow-key pick a source disk to drain and one or more
            target disk(s) (Spacebar to toggle, Enter to confirm), then every folder
            found on the source for the base share moves onto the targets, round-robin
            (folder 1 -> first target, folder 2 -> next target, etc.), fully
            consolidating each folder as it moves. Still respects the safety margin
            and any configured disk exclusions - a target without room, or excluded
            for this share, is skipped in favor of the next one in the list.
EOF
}
# Set shell options
shopt -s nullglob
if [ ${DEBUG:=0} -gt 0 ]; then set -x; fi

# Trap any command that triggers 'set -e' so a failure is never silent.
trap 'printf "%b\n" "${RED}[FATAL] Aborted at line ${LINENO}: command \"${BASH_COMMAND}\" exited with status $?.${RESET}" >&2' ERR

# Always restore the terminal (cursor visible, back out of any alternate screen buffer)
# on exit, even if the arrow-key folder picker below is interrupted mid-draw.
trap 'printf "\033[?25h\033[?1049l" 2>/dev/null' EXIT
# --- Variables ---
verbose=1
dry_run=true      # Default to safety (Test mode)
auto_mode=false
mode_set_by_arg=false
share_set_by_arg=false
safety_set_by_arg=false
SAFETY_BUFFER_GB="${DEFAULT_SAFETY_BUFFER_GB}"
SCRIPT_VERSION="$VERSION"
send_pushover=false
send_mail=false
run_setup_wizard=false
run_tmdb_refresh=false
LETTER_FILTER_SPEC=""
letter_filter_set_by_arg=false
drain_mode=false
DRAIN_SOURCE_DISK=""
DRAIN_TARGET_DISKS=()
# -------------------
# --- Argument Parsing ---
while getopts "htfvaIL:s:n:pmCXD" opt; do
  case "$opt" in
    h)
      usage
      exit 0
      ;;
    t)
      dry_run=true
      ;;
    f)
      dry_run=false
      ;;
    v)
      verbose=$((verbose + 1))
      ;;
    a)
      auto_mode=true
      mode_set_by_arg=true
      ;;
    I)
      auto_mode=false
      mode_set_by_arg=true
      ;;
    L)
      if [ -d "$OPTARG" ]; then
          BASE_SHARE="${OPTARG%/}"
          share_set_by_arg=true
      else
          printf "%b\n" "${RED}Error: Path provided with -L ('$OPTARG') is not a valid directory. Exiting.${RESET}" >&2
          exit 1
      fi
      ;;
    s)
      if [[ "$OPTARG" =~ ^[0-9]+$ ]] && (( OPTARG > 0 )); then
          SAFETY_BUFFER_GB="$OPTARG"
          safety_set_by_arg=true
      elif [[ "$OPTARG" =~ ^[0-9]+%$ ]] && (( ${OPTARG%\%} > 0 )) && (( ${OPTARG%\%} < 100 )); then
          SAFETY_BUFFER_GB="$OPTARG"
          safety_set_by_arg=true
      else
          printf "%b\n" "${RED}Error: -s flag requires a positive integer number of GB, or a percent like '10%%' (1-99). Exiting.${RESET}" >&2
          exit 1
      fi
      ;;
    n)
      LETTER_FILTER_SPEC="$OPTARG"
      letter_filter_set_by_arg=true
      ;;
    p)
      send_pushover=true
      ;;
    m)
      send_mail=true
      ;;
    C)
      run_setup_wizard=true
      ;;
    X)
      run_tmdb_refresh=true
      ;;
    D)
      drain_mode=true
      mode_set_by_arg=true
      ;;
    *)
      printf "%b\n" "${YELLOW}Unknown option (ignored): -$OPTARG${RESET}" >&2
      ;;
  esac
done
shift $((OPTIND-1))

# Allow a trailing positional path as a shorthand for -L (e.g. 'consld8-auto -a -f /mnt/user/TVSHOWS').
if [ "$share_set_by_arg" = false ] && [ $# -ge 1 ]; then
    if [ -d "$1" ]; then
        BASE_SHARE="${1%/}"
        share_set_by_arg=true
    else
        printf "%b\n" "${RED}Error: Path argument '$1' is not a valid directory. Exiting.${RESET}" >&2
        exit 1
    fi
fi

# Load saved Pushover/email settings, if configured via -C.
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
fi

# One-time migration: pre-v6.0.0 configs had a single global ARCHIVE_DISKS
# applying to every share. Assign it to TVSHOWS specifically so existing
# setups keep working unchanged; -C now manages archive disks per share.
if [ -n "${ARCHIVE_DISKS:-}" ] && [ -z "${ARCHIVE_DISKS__TVSHOWS:-}" ]; then
    declare -g "ARCHIVE_DISKS__TVSHOWS=$ARCHIVE_DISKS"
fi

# Version banner: always prints first, in every mode (including -C), before anything else.
printf "%b\n" "${CYAN}consld8-auto v${VERSION}${RESET}"

# Configured options: show what's loaded from .consld8.conf, every run, every mode.
if [ -f "$CONFIG_FILE" ]; then
    printf "%b\n" "${CYAN}--- Configured Options (from $CONFIG_FILE) ---${RESET}"
    if [ -n "${PUSHOVER_USER_KEY:-}" ] && [ -n "${PUSHOVER_API_TOKEN:-}" ]; then
        printf "%b\n" "  Pushover: ${GREEN}configured${RESET}"
    else
        printf "%b\n" "  Pushover: ${YELLOW}not set${RESET}"
    fi
    if [ -n "${MAIL_TO:-}" ]; then
        printf "%b\n" "  Mail reports: ${GREEN}${MAIL_TO}${RESET}"
    else
        printf "%b\n" "  Mail reports: ${YELLOW}not set${RESET}"
    fi
    if [ -n "${TMDB_API_KEY:-}" ]; then
        printf "%b\n" "  TMDB classification: ${GREEN}configured${RESET}"
    else
        printf "%b\n" "  TMDB classification: ${YELLOW}not set${RESET}"
    fi
    cfg_arch_any=false
    for cfg_arch_var in $(compgen -v "ARCHIVE_DISKS__" 2>/dev/null | sort); do
        cfg_arch_val="${!cfg_arch_var}"
        if [ -n "$cfg_arch_val" ]; then
            printf "%b\n" "  Archive disks (${BLUE}${cfg_arch_var#ARCHIVE_DISKS__}${RESET}): ${GREEN}${cfg_arch_val}${RESET} (margin: ${BLUE}$(margin_display_string "${ARCHIVE_SAFETY_BUFFER_GB:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}")${RESET})"
            cfg_arch_any=true
        fi
    done
    if [ "$cfg_arch_any" = false ]; then
        printf "%b\n" "  Archive disks: ${YELLOW}none${RESET}"
    fi
    cfg_excl_any=false
    for cfg_excl_var in $(compgen -v "EXCLUDE_DISKS__" 2>/dev/null | sort); do
        cfg_excl_val="${!cfg_excl_var}"
        if [ -n "$cfg_excl_val" ]; then
            printf "%b\n" "  Disk exclusion (${BLUE}${cfg_excl_var#EXCLUDE_DISKS__}${RESET}): ${GREEN}${cfg_excl_val}${RESET}"
            cfg_excl_any=true
        fi
    done
    if [ "$cfg_excl_any" = false ]; then
        printf "%b\n" "  Disk exclusions: ${YELLOW}none${RESET}"
    fi
    printf "%b\n" "${CYAN}----------------------------------------------${RESET}"
fi

# --- Startup Banner: show usage and current run mode before any scanning (skipped for -C/-X) ---
if [ "$run_setup_wizard" = false ] && [ "$run_tmdb_refresh" = false ]; then
    usage
    echo ""
    if [ "$dry_run" = true ]; then
        printf "%b\n" "${YELLOW}>> Running in PLAN ONLY mode (dry run). No files will move.${RESET}"
        printf "%b\n" "${YELLOW}>> To let it continue as a plan-only run, do nothing — it proceeds automatically.${RESET}"
        printf "%b\n" "${YELLOW}>> To execute moves instead: press Ctrl+C now, then relaunch with the -f flag.${RESET}"
    else
        printf "%b\n" "${GREEN}>> Running with -f: moves WILL be executed on disk.${RESET}"
        printf "%b\n" "${YELLOW}>> To cancel: press Ctrl+C now, then relaunch without -f (or with -t) for a plan-only run.${RESET}"
    fi
    echo ""
fi

# --- Helper Functions ---

# --- One-time wizard: configure Pushover and/or email report settings ---
# --- Write .consld8.conf from explicit args + current global ARCHIVE_DISKS__*/EXCLUDE_DISKS__* vars ---
write_consld8_config() {
    local w_pushover_user="$1" w_pushover_token="$2" w_mail_to="$3" w_tmdb_key="$4" w_archive_margin="$5"
    {
        echo "# consld8-auto config - generated by -C setup"
        echo "PUSHOVER_USER_KEY=\"${w_pushover_user}\""
        echo "PUSHOVER_API_TOKEN=\"${w_pushover_token}\""
        echo "MAIL_TO=\"${w_mail_to}\""
        echo "TMDB_API_KEY=\"${w_tmdb_key}\""
        echo "ARCHIVE_SAFETY_BUFFER_GB=\"${w_archive_margin}\""
        echo ""
        echo "# Per-share archive disks (key = sanitized share folder name)"
        local wv
        for wv in $(compgen -v "ARCHIVE_DISKS__" 2>/dev/null | sort); do
            printf '%s="%s"\n' "$wv" "${!wv}"
        done
        echo ""
        echo "# Per-share disk exclusions (key = sanitized share folder name)"
        for wv in $(compgen -v "EXCLUDE_DISKS__" 2>/dev/null | sort); do
            printf '%s="%s"\n' "$wv" "${!wv}"
        done
    } > "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
}

configure_notifications() {
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}   consld8-auto Setup    ${RESET}"
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"
    echo "Settings are saved to: $CONFIG_FILE"
    echo ""

    local cfg_pushover_user="" cfg_pushover_token="" cfg_mail_to="" cfg_tmdb_api_key="" cfg_archive_safety_gb=""
    if [ -f "$CONFIG_FILE" ]; then
        # shellcheck disable=SC1090
        source "$CONFIG_FILE"
        cfg_pushover_user="${PUSHOVER_USER_KEY:-}"
        cfg_pushover_token="${PUSHOVER_API_TOKEN:-}"
        cfg_mail_to="${MAIL_TO:-}"
        cfg_tmdb_api_key="${TMDB_API_KEY:-}"
        cfg_archive_safety_gb="${ARCHIVE_SAFETY_BUFFER_GB:-}"
    fi

    while true; do
        local pushover_status mail_status tmdb_status per_share_status
        if [ -n "$cfg_pushover_user" ]; then pushover_status="configured"; else pushover_status="not set"; fi
        if [ -n "$cfg_mail_to" ]; then mail_status="$cfg_mail_to"; else mail_status="not set"; fi
        if [ -n "$cfg_tmdb_api_key" ]; then tmdb_status="configured"; else tmdb_status="not set"; fi
        per_share_status="not set"
        local ps_check_var
        for ps_check_var in $(compgen -v "ARCHIVE_DISKS__" 2>/dev/null) $(compgen -v "EXCLUDE_DISKS__" 2>/dev/null); do
            if [ -n "${!ps_check_var}" ]; then per_share_status="configured"; break; fi
        done

        local menu_items=(
            "Pushover Notifications        [${pushover_status}]"
            "Email Reports                 [${mail_status}]"
            "TMDB Off-air Classification   [${tmdb_status}]"
            "Per-Share Disks (archive + exclusions)   [${per_share_status}]"
            "Exit"
        )
        local menu_choice
        arrow_single_select menu_items "consld8-auto Setup — choose what to configure (Ctrl+C anytime to abort)" menu_choice

        case "$menu_choice" in
            0)
                printf "%b\n" "${CYAN}--- Pushover (current: ${BLUE}${pushover_status}${RESET}${CYAN}) ---${RESET}"
                read -r -p "Configure/update Pushover? (y/n): " setup_pushover_choice || true
                case "$setup_pushover_choice" in
                    [Yy]*)
                        read -r -p "Pushover User Key: " cfg_pushover_user || true
                        read -r -p "Pushover API/App Token: " cfg_pushover_token || true
                        if [ -n "$cfg_pushover_user" ] && [ -n "$cfg_pushover_token" ]; then
                            printf "%b\n" "${CYAN}Sending test Pushover notification...${RESET}"
                            local test_resp
                            test_resp=$(curl -s --form-string "token=$cfg_pushover_token" --form-string "user=$cfg_pushover_user" --form-string "title=consld8-auto" --form-string "message=Test notification - setup successful." https://api.pushover.net/1/messages.json)
                            if [[ "$test_resp" == *'"status":1'* ]]; then
                                printf "%b\n" "${GREEN}Pushover test sent successfully.${RESET}"
                            else
                                printf "%b\n" "${RED}Pushover test failed. Response: $test_resp${RESET}"
                            fi
                        fi
                        ;;
                esac
                write_consld8_config "$cfg_pushover_user" "$cfg_pushover_token" "$cfg_mail_to" "$cfg_tmdb_api_key" "$cfg_archive_safety_gb"
                echo ""
                read -r -p "Press Enter to return to the menu..." _dummy || true
                ;;
            1)
                printf "%b\n" "${CYAN}--- Email Reports (current: ${BLUE}${mail_status}${RESET}${CYAN}) ---${RESET}"
                read -r -p "Configure/update email reports? (y/n): " setup_mail_choice || true
                case "$setup_mail_choice" in
                    [Yy]*)
                        read -r -p "Send report emails to address: " cfg_mail_to || true
                        if [ -n "$cfg_mail_to" ]; then
                            if command -v mail >/dev/null 2>&1; then
                                printf "%b\n" "${CYAN}Sending test email...${RESET}"
                                if echo "Test email - consld8-auto setup successful." | mail -s "consld8-auto: Test Email" "$cfg_mail_to"; then
                                    printf "%b\n" "${GREEN}Test email sent (check inbox/spam).${RESET}"
                                else
                                    printf "%b\n" "${RED}Test email failed to send via the 'mail' command.${RESET}"
                                fi
                            else
                                printf "%b\n" "${YELLOW}WARNING: 'mail' command not found on this system. Install mailx/ssmtp/msmtp for email reports to work. Saving address anyway.${RESET}"
                            fi
                        fi
                        ;;
                esac
                write_consld8_config "$cfg_pushover_user" "$cfg_pushover_token" "$cfg_mail_to" "$cfg_tmdb_api_key" "$cfg_archive_safety_gb"
                echo ""
                read -r -p "Press Enter to return to the menu..." _dummy || true
                ;;
            2)
                printf "%b\n" "${CYAN}--- Off-air Show Classification (current: ${BLUE}${tmdb_status}${RESET}${CYAN}) ---${RESET}"
                echo "Lets off-air (ended/canceled) shows get routed to dedicated 'archive' disk(s) and"
                echo "packed tighter, while still-airing shows keep extra room to grow elsewhere."
                echo "Requires a free TMDB API key (https://www.themoviedb.org/settings/api) and Sonarr-style"
                echo "folder names with a TVDB tag, e.g. 'Breaking Bad (2008) {tvdb-81189}'."
                read -r -p "Configure/update TMDB classification? (y/n): " setup_tmdb_choice || true
                case "$setup_tmdb_choice" in
                    [Yy]*)
                        read -r -p "TMDB API key (v3) or Read Access Token (v4 JWT) - either works: " cfg_tmdb_api_key || true
                        if [ -n "$cfg_tmdb_api_key" ]; then
                            printf "%b\n" "${CYAN}Testing TMDB API key...${RESET}"
                            local tmdb_test_resp
                            tmdb_test_resp=$(tmdb_api_get "/tv/1396" "$cfg_tmdb_api_key")
                            if [[ "$tmdb_test_resp" == *'"status"'* ]]; then
                                printf "%b\n" "${GREEN}TMDB API key works.${RESET}"
                            else
                                printf "%b\n" "${RED}TMDB API key test failed. Response: $tmdb_test_resp${RESET}"
                            fi
                        fi
                        ;;
                esac
                write_consld8_config "$cfg_pushover_user" "$cfg_pushover_token" "$cfg_mail_to" "$cfg_tmdb_api_key" "$cfg_archive_safety_gb"
                echo ""
                read -r -p "Press Enter to return to the menu..." _dummy || true
                ;;
            3)
                local share_list=()
                while IFS= read -r -d '' sh_name; do
                    share_list+=("$sh_name")
                done < <(find /mnt/user -maxdepth 1 -mindepth 1 -type d -not -name '@*' -printf '%P\0' 2>/dev/null | sort -z)

                if [ ${#share_list[@]} -eq 0 ]; then
                    printf "%b\n" "${RED}No shares found under /mnt/user.${RESET}"
                    read -r -p "Press Enter to return to the menu..." _dummy || true
                    continue
                fi

                local share_choice_idx
                arrow_single_select share_list "Choose a share to configure" share_choice_idx
                local chosen_share="${share_list[$share_choice_idx]}"
                local chosen_share_path="/mnt/user/${chosen_share}"

                local ps_avail_disks=() ps_avail_names=() ps_ad
                get_disk_paths ps_avail_disks
                for ps_ad in "${ps_avail_disks[@]}"; do ps_avail_names+=("${ps_ad#/mnt/}"); done

                local ps_key ps_archive_var ps_exclude_var ps_archive_current ps_exclude_current
                ps_key=$(get_exclude_key_for_share "$chosen_share_path")
                ps_archive_var="ARCHIVE_DISKS__${ps_key}"
                ps_exclude_var="EXCLUDE_DISKS__${ps_key}"
                ps_archive_current="${!ps_archive_var:-}"
                ps_exclude_current="${!ps_exclude_var:-}"

                local ps_archive_result=()
                arrow_multi_select ps_avail_names "Archive disks for ${chosen_share}" ps_archive_result "$ps_archive_current"

                local ps_exclude_result=()
                arrow_multi_select ps_avail_names "Excluded disks for ${chosen_share} (never used at all, for any folder)" ps_exclude_result "$ps_exclude_current"

                # Resolve overlap: exclusion wins over archive.
                local ps_final_archive=() ps_overlap=()
                local ps_a ps_e ps_in_excl
                for ps_a in "${ps_archive_result[@]}"; do
                    ps_in_excl=false
                    for ps_e in "${ps_exclude_result[@]}"; do
                        if [ "$ps_a" = "$ps_e" ]; then ps_in_excl=true; break; fi
                    done
                    if [ "$ps_in_excl" = true ]; then
                        ps_overlap+=("$ps_a")
                    else
                        ps_final_archive+=("$ps_a")
                    fi
                done
                if [ ${#ps_overlap[@]} -gt 0 ]; then
                    printf "%b\n" "${YELLOW}Warning: ${ps_overlap[*]} marked both archive and excluded for ${chosen_share} - exclusion wins, removed from archive.${RESET}"
                fi

                local ps_archive_joined ps_exclude_joined
                ps_archive_joined=$(IFS=,; echo "${ps_final_archive[*]}")
                ps_exclude_joined=$(IFS=,; echo "${ps_exclude_result[*]}")
                declare -g "$ps_archive_var=$ps_archive_joined"
                declare -g "$ps_exclude_var=$ps_exclude_joined"

                printf "%b\n" "${GREEN}${chosen_share}: archive=[${ps_archive_joined:-none}] excluded=[${ps_exclude_joined:-none}]${RESET}"

                if [ -n "$ps_archive_joined" ]; then
                    read -r -p "Archive disk safety margin - GB or a percent like '10%' (current: $(margin_display_string "${cfg_archive_safety_gb:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}"), blank = keep): " ps_margin_input || true
                    if [[ "$ps_margin_input" =~ ^[0-9]+$ ]]; then
                        cfg_archive_safety_gb="$ps_margin_input"
                    elif [[ "$ps_margin_input" =~ ^[1-9][0-9]*%$ ]] && (( ${ps_margin_input%\%} < 100 )); then
                        cfg_archive_safety_gb="$ps_margin_input"
                    elif [ -z "$cfg_archive_safety_gb" ]; then
                        cfg_archive_safety_gb="$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB"
                    fi
                fi

                write_consld8_config "$cfg_pushover_user" "$cfg_pushover_token" "$cfg_mail_to" "$cfg_tmdb_api_key" "$cfg_archive_safety_gb"
                echo ""
                read -r -p "Press Enter to return to the menu..." _dummy || true
                ;;
            4)
                break
                ;;
        esac
    done

    echo ""
    printf "%b\n" "${GREEN}Done. Settings saved to $CONFIG_FILE${RESET}"
    printf "%b\n" "${CYAN}Use -p on future runs to send Pushover notifications, and/or -m to send email reports.${RESET}"
    if [ -n "$cfg_tmdb_api_key" ]; then
        printf "%b\n" "${CYAN}Run -X <share path> to build/refresh the off-air classification cache before your next -a/-I run.${RESET}"
    fi
}

# --- Send a Pushover push notification. Requires PUSHOVER_USER_KEY/PUSHOVER_API_TOKEN from CONFIG_FILE. ---
send_pushover_notification() {
    local title="$1" message="$2"
    if [ -z "${PUSHOVER_USER_KEY:-}" ] || [ -z "${PUSHOVER_API_TOKEN:-}" ]; then
        printf "%b\n" "${YELLOW}Pushover requested (-p) but not configured. Run with -C to set up.${RESET}" >&2
        return 1
    fi
    curl -s --form-string "token=$PUSHOVER_API_TOKEN" --form-string "user=$PUSHOVER_USER_KEY" \
        --form-string "title=$title" --form-string "message=$message" \
        https://api.pushover.net/1/messages.json > /dev/null
}

# --- Send an email report via the local 'mail' command. Requires MAIL_TO from CONFIG_FILE. ---
send_mail_report() {
    local subject="$1" body="$2"
    if [ -z "${MAIL_TO:-}" ]; then
        printf "%b\n" "${YELLOW}Mail report requested (-m) but not configured. Run with -C to set up.${RESET}" >&2
        return 1
    fi
    if ! command -v mail >/dev/null 2>&1; then
        printf "%b\n" "${YELLOW}Mail report requested (-m) but the 'mail' command was not found.${RESET}" >&2
        return 1
    fi
    echo "$body" | mail -s "$subject" "$MAIL_TO"
}

# --- Single-select arrow-key menu: Up/Down to move, Enter to pick. ---
# Usage: arrow_single_select items_array_name "Title text" result_varname
# Writes the chosen index (0-based) into result_varname. Items array is a
# plain nameref of strings; no pagination (callers use this for short lists:
# menus, share names, disk names).
arrow_single_select() {
    local -n _as_items="$1"
    local as_title="$2"
    local -n _as_result="$3"
    local as_total=${#_as_items[@]}
    local as_cursor=0

    printf '\033[?1049h\033[?25l'
    while true; do
        printf '\033[H\033[2J'
        printf "%b\n" "${CYAN}╭─ ${as_title} ─╮${RESET}"
        printf "%b\n" "${CYAN}│${RESET} ${GREEN}↑/↓${RESET} move   ${GREEN}Enter${RESET} select"
        echo ""
        local as_i
        for (( as_i=0; as_i<as_total; as_i++ )); do
            local as_mark=" "
            if [ "$as_i" -eq "$as_cursor" ]; then as_mark="${YELLOW}▶${RESET}"; fi
            printf "%b\n" " $as_mark ${_as_items[$as_i]}"
        done
        local as_key
        IFS= read -rsn1 as_key || break
        case "$as_key" in
            "")
                break
                ;;
            $'\x1b')
                local as_seq2 as_seq3
                IFS= read -rsn1 -t 0.05 as_seq2
                if [ "$as_seq2" = "[" ]; then
                    IFS= read -rsn1 -t 0.05 as_seq3
                    case "$as_seq3" in
                        A) as_cursor=$((as_cursor-1)); if [ "$as_cursor" -lt 0 ]; then as_cursor=$((as_total-1)); fi ;;
                        B) as_cursor=$((as_cursor+1)); if [ "$as_cursor" -ge "$as_total" ]; then as_cursor=0; fi ;;
                    esac
                fi
                ;;
        esac
    done
    printf '\033[?25h\033[?1049l'
    _as_result="$as_cursor"
}

# --- Multi-select arrow-key list: Up/Down to move, Space to toggle, A for
# all/none, Enter to confirm. ---
# Usage: arrow_multi_select items_array_name "Title text" result_array_name [preselected_csv]
# Writes the selected item strings (not indices) into result_array_name.
# preselected_csv is an optional comma-separated list of item strings to
# start pre-checked (e.g. the share's currently-saved disk list).
arrow_multi_select() {
    local -n _am_items="$1"
    local am_title="$2"
    local -n _am_result="$3"
    local am_preselect="${4:-}"
    local am_total=${#_am_items[@]}
    local am_cursor=0
    local am_toggled=()
    local am_i
    for (( am_i=0; am_i<am_total; am_i++ )); do am_toggled[$am_i]="false"; done

    if [ -n "$am_preselect" ]; then
        local am_pre_tok am_pre_tokens=()
        IFS=',' read -r -a am_pre_tokens <<< "$am_preselect"
        for am_pre_tok in "${am_pre_tokens[@]}"; do
            for (( am_i=0; am_i<am_total; am_i++ )); do
                if [ "${_am_items[$am_i]}" = "$am_pre_tok" ]; then am_toggled[$am_i]="true"; fi
            done
        done
    fi

    printf '\033[?1049h\033[?25l'
    while true; do
        printf '\033[H\033[2J'
        printf "%b\n" "${CYAN}╭─ ${am_title} ─╮${RESET}"
        printf "%b\n" "${CYAN}│${RESET} ${GREEN}↑/↓${RESET} move  ${GREEN}Space${RESET} toggle  ${GREEN}A${RESET} all/none  ${GREEN}Enter${RESET} confirm"
        echo ""
        for (( am_i=0; am_i<am_total; am_i++ )); do
            local am_mark=" " am_box="[ ]"
            if [ "$am_i" -eq "$am_cursor" ]; then am_mark="${YELLOW}▶${RESET}"; fi
            if [ "${am_toggled[$am_i]}" = "true" ]; then am_box="${GREEN}[x]${RESET}"; fi
            printf "%b\n" " $am_mark $am_box ${_am_items[$am_i]}"
        done
        local am_key
        IFS= read -rsn1 am_key || break
        case "$am_key" in
            "")
                break
                ;;
            " ")
                if [ "${am_toggled[$am_cursor]}" = "true" ]; then am_toggled[$am_cursor]="false"; else am_toggled[$am_cursor]="true"; fi
                ;;
            $'\x1b')
                local am_seq2 am_seq3
                IFS= read -rsn1 -t 0.05 am_seq2
                if [ "$am_seq2" = "[" ]; then
                    IFS= read -rsn1 -t 0.05 am_seq3
                    case "$am_seq3" in
                        A) am_cursor=$((am_cursor-1)); if [ "$am_cursor" -lt 0 ]; then am_cursor=$((am_total-1)); fi ;;
                        B) am_cursor=$((am_cursor+1)); if [ "$am_cursor" -ge "$am_total" ]; then am_cursor=0; fi ;;
                    esac
                fi
                ;;
            [Aa])
                local am_all_on=true
                for (( am_i=0; am_i<am_total; am_i++ )); do
                    if [ "${am_toggled[$am_i]}" = "false" ]; then am_all_on=false; break; fi
                done
                if [ "$am_all_on" = true ]; then
                    for (( am_i=0; am_i<am_total; am_i++ )); do am_toggled[$am_i]="false"; done
                else
                    for (( am_i=0; am_i<am_total; am_i++ )); do am_toggled[$am_i]="true"; done
                fi
                ;;
        esac
    done
    printf '\033[?25h\033[?1049l'

    _am_result=()
    for (( am_i=0; am_i<am_total; am_i++ )); do
        if [ "${am_toggled[$am_i]}" = "true" ]; then _am_result+=("${_am_items[$am_i]}"); fi
    done
}

# --- Format a duration in seconds as "Xh Ym", "Ym Zs", or "Zs" ---
format_duration() {
    local total_seconds="$1"
    if [ "$total_seconds" -lt 0 ]; then total_seconds=0; fi
    local h=$((total_seconds / 3600))
    local m=$(((total_seconds % 3600) / 60))
    local s=$((total_seconds % 60))
    if [ "$h" -gt 0 ]; then
        printf "%dh %dm" "$h" "$m"
    elif [ "$m" -gt 0 ]; then
        printf "%dm %ds" "$m" "$s"
    else
        printf "%ds" "$s"
    fi
}

# --- Scan-phase quips, Sonarr/Radarr-loading-screen style but on-theme ---
SCAN_QUIPS=(
    "Herding fragmented episodes into one disk-shaped pen..."
    "Asking disk9 nicely to make some room..."
    "Negotiating a peace treaty between disk4 and disk7..."
    "Counting bytes you'll probably never actually rewatch..."
    "Untangling fourteen seasons of soap opera continuity..."
    "Politely asking rsync not to judge your backlog..."
    "Reticulating fragmented splines..."
    "Checking if Walter White ever actually left..."
    "Spinning up disks that would rather be sleeping..."
    "Bribing the array controller with free electrons..."
    "Consulting the ancient scrolls of /mnt/user..."
    "Making sure Breaking Bad isn't secretly scattered across 6 disks..."
    "Asking TMDB if that show got cancelled again..."
    "Pretending du -s is instant..."
    "Scanning... definitely not judging your taste in shows..."
    "Convincing disk1 it has room for one more season..."
    "Calculating how many seasons of The Office this really is..."
    "Double-checking nobody is still watching on disk8..."
    "Summoning the ghost of trinapicot's original diskmv..."
    "Measuring fragmentation in units of pure disappointment..."
)

# Prints one random scan-phase quip, in a playful color.
print_scan_quip() {
    local idx=$((RANDOM % ${#SCAN_QUIPS[@]}))
    printf "%b\n" "${YELLOW}${SCAN_QUIPS[$idx]}${RESET}"
}

# --- Snapshot free space (KB) per disk into the nameref array passed as $1 ---
snapshot_disk_free() {
    local -n _snap="$1"
    _snap=()
    local snap_paths=()
    get_disk_paths snap_paths
    local p dname free
    for p in "${snap_paths[@]}"; do
        dname="${p#/mnt/}"
        free=$(df -P "$p" 2>/dev/null | tail -1 | awk '{ print $4 }')
        if ! [[ "$free" =~ ^[0-9]+$ ]]; then free=0; fi
        _snap["$dname"]="$free"
    done
}

# --- Build REPORT_SUMMARY (short, Pushover) and REPORT_FULL (detailed, email) from a completed move plan ---
# Args: $1=nameref pre-move free-space assoc array, $2=nameref post-move free-space assoc array,
#       $3=nameref plan array ("share_component|disk" entries), $4=mode label string
build_move_report() {
    local -n _pre="$1"
    local -n _post="$2"
    local -n _plan="$3"
    local mode_label="$4"

    REPORT_FULL="consld8-auto Report (${mode_label})"$'\n'
    REPORT_FULL+="Base Share: $BASE_SHARE"$'\n'
    REPORT_FULL+="Folders moved: ${#_plan[@]}"$'\n\n'
    REPORT_FULL+="--- Moves ---"$'\n'

    local item src dest
    for item in "${_plan[@]}"; do
        src="${item%|*}"
        dest="${item#*|}"
        REPORT_FULL+="  $src -> $dest"$'\n'
    done

    REPORT_FULL+=$'\n'"--- Free Space (Before -> After) ---"$'\n'
    local dname pre_kb post_kb pre_fmt post_fmt
    for dname in "${!_pre[@]}"; do
        pre_kb="${_pre[$dname]:-0}"
        post_kb="${_post[$dname]:-0}"
        pre_fmt=$(numfmt --to=iec --from-unit=1K "$pre_kb")
        post_fmt=$(numfmt --to=iec --from-unit=1K "$post_kb")
        REPORT_FULL+="  $dname: $pre_fmt -> $post_fmt"$'\n'
    done

    REPORT_SUMMARY="consld8-auto: ${#_plan[@]} folder(s) moved on $BASE_SHARE."
}

# --- Fire configured notification channels (-p / -m) after a real (non-dry-run) move run ---
send_run_notifications() {
    local subject="$1"
    if [ "$send_pushover" = true ]; then
        send_pushover_notification "$subject" "$REPORT_SUMMARY"
    fi
    if [ "$send_mail" = true ]; then
        send_mail_report "$subject" "$REPORT_FULL"
    fi
}

# --- Read-only check of unRAID's own share config (/boot/config/shares/<Share>.cfg) ---
# Looks up Allocation method + Split Level for the share BASE_SHARE belongs to, and warns
# (never blocks) if they're not set to protect against re-fragmentation after this script runs.
check_unraid_share_config() {
    local share_path="$1"
    local share_name cfg_path
    share_name=$(basename "$share_path")
    cfg_path="/boot/config/shares/${share_name}.cfg"

    if [ ! -f "$cfg_path" ]; then
        cfg_path=$(find /boot/config/shares -maxdepth 1 -iname "${share_name}.cfg" 2>/dev/null | head -n 1)
    fi

    if [ -z "$cfg_path" ] || [ ! -r "$cfg_path" ]; then
        return 0
    fi

    local allocator split_level
    allocator=$(grep -m1 '^shareAllocator=' "$cfg_path" 2>/dev/null | cut -d'"' -f2)
    split_level=$(grep -m1 '^shareSplitLevel=' "$cfg_path" 2>/dev/null | cut -d'"' -f2)

    printf "%b\n" "${CYAN}--- unRAID Share Settings: ${BLUE}${share_name}${RESET}${CYAN} (read-only check) ---${RESET}"
    printf "%b\n" "  Allocation Method: ${BLUE}${allocator:-not set}${RESET}"
    printf "%b\n" "  Split Level: ${BLUE}${split_level:-0 / unrestricted}${RESET}"

    local warned=false
    if [ "$allocator" != "highwater" ]; then
        printf "%b\n" "  ${YELLOW}WARNING: Allocation method is not 'High-water'. New writes may scatter across disks instead of filling one at a time.${RESET}"
        warned=true
    fi
    if [ -z "$split_level" ] || [ "$split_level" = "0" ]; then
        printf "%b\n" "  ${YELLOW}WARNING: Split Level is unrestricted — unRAID can re-split a folder this script just consolidated the next time a file is added to it.${RESET}"
        warned=true
    fi
    if [ "$warned" = true ]; then
        printf "%b\n" "  ${YELLOW}Recommended: set Allocation=High-water and Split Level>=1 for this share in unRAID's own Share settings.${RESET}"
    else
        printf "%b\n" "  ${GREEN}Looks good — this share is configured to resist re-fragmentation.${RESET}"
    fi
    echo ""
}

# --- Letter filter: restrict which folders are listed/planned by first letter ---
# Spec syntax: single letters, ranges, and '#' (for names not starting A-Z), comma-separated.
# Examples: "A-C", "A,B,D", "A-C,F,#". Empty spec = no filtering.
LETTER_FILTER_ENABLED=false
declare -A LETTER_FILTER_SET=()

parse_letter_filter() {
    local spec="$1"
    LETTER_FILTER_SET=()
    if [ -z "$spec" ]; then
        LETTER_FILTER_ENABLED=false
        return 0
    fi

    local upper_spec
    upper_spec=$(echo "$spec" | tr '[:lower:]' '[:upper:]')
    local tokens=()
    IFS=',' read -r -a tokens <<< "$upper_spec"

    local token had_valid=false
    for token in "${tokens[@]}"; do
        if [ "$token" = "#" ]; then
            LETTER_FILTER_SET["#"]=1
            had_valid=true
        elif [[ "$token" =~ ^([A-Z])-([A-Z])$ ]]; then
            local start_ord end_ord c o
            start_ord=$(printf "%d" "'${BASH_REMATCH[1]}")
            end_ord=$(printf "%d" "'${BASH_REMATCH[2]}")
            if [ "$start_ord" -gt "$end_ord" ]; then
                local _swap="$start_ord"; start_ord="$end_ord"; end_ord="$_swap"
            fi
            for (( o=start_ord; o<=end_ord; o++ )); do
                c=$(printf "\\$(printf '%03o' "$o")")
                LETTER_FILTER_SET["$c"]=1
            done
            had_valid=true
        elif [[ "$token" =~ ^[A-Z]$ ]]; then
            LETTER_FILTER_SET["$token"]=1
            had_valid=true
        else
            printf "%b\n" "${RED}Warning: ignoring invalid letter filter token '$token'.${RESET}" >&2
        fi
    done

    LETTER_FILTER_ENABLED="$had_valid"
}

# Returns 0 (match) if folder_name passes the active letter filter, or if no filter is active.
folder_matches_letter_filter() {
    local folder_name="$1"
    if [ "$LETTER_FILTER_ENABLED" != true ]; then
        return 0
    fi
    local first_char="${folder_name:0:1}"
    first_char=$(echo "$first_char" | tr '[:lower:]' '[:upper:]')
    if ! [[ "$first_char" =~ ^[A-Z]$ ]]; then
        first_char="#"
    fi
    if [ -n "${LETTER_FILTER_SET[$first_char]:-}" ]; then
        return 0
    fi
    return 1
}

# Interactive prompt to configure the letter filter when not set via -n.
prompt_for_letter_filter() {
    printf "%b\n" "${CYAN}--- Letter Filter ---${RESET}"
    echo "Restrict folders by first letter? (e.g. 'A-C', 'A,B,D', 'A-C,#' for non-letter names too)"
    read -r -p "Enter a filter, or press Enter to show all: " LETTER_FILTER_INPUT
    parse_letter_filter "$LETTER_FILTER_INPUT"
    if [ "$LETTER_FILTER_ENABLED" = true ]; then
        printf "%b\n" "${YELLOW}Letter filter set: ${LETTER_FILTER_INPUT}${RESET}"
    else
        printf "%b\n" "${YELLOW}No letter filter — showing all folders.${RESET}"
    fi
    echo ""
}

# --- Per-share disk exclusions (configured via -C), similar to unRAID's own Included/Excluded disks ---
# Stored in CONFIG_FILE as EXCLUDE_DISKS__<KEY>="disk1,disk2" where KEY is the sanitized share folder name.
# Excluded disks are never chosen as a NEW destination; existing fragments already on one are still
# merged off of it onto an allowed disk (same as unRAID's own exclusion semantics).
get_exclude_key_for_share() {
    local name
    name=$(basename "$1")
    printf '%s' "$name" | tr '[:lower:]' '[:upper:]' | tr -c 'A-Z0-9' '_'
}

# Returns 0 if disk_name is excluded for share_path, 1 otherwise.
is_disk_excluded_for_share() {
    local disk_name="$1" share_path="$2"
    local key varname list
    key=$(get_exclude_key_for_share "$share_path")
    varname="EXCLUDE_DISKS__${key}"
    list="${!varname:-}"
    if [ -z "$list" ]; then
        return 1
    fi
    local d
    local IFS=','
    for d in $list; do
        if [ "$d" = "$disk_name" ]; then
            return 0
        fi
    done
    return 1
}

# --- Off-air classification via TVDB tag in folder name + TMDB show status (cached) ---
# Folder names carry a TVDB id tag when Sonarr is configured to include it, e.g.
# "Breaking Bad (2008) {tvdb-81189}". Extracts that id, or echoes nothing if absent.
extract_tvdb_id() {
    local folder_name="$1"
    if [[ "$folder_name" =~ \{tvdb-([0-9]+)\} ]]; then
        echo "${BASH_REMATCH[1]}"
    fi
}

# GET a TMDB v3 API path, auto-detecting auth style: a v4 Read Access Token (JWT,
# contains two literal dots, e.g. 'eyJ...') uses an Authorization: Bearer header;
# a classic v3 API key uses the ?api_key= query param. Takes the given key as $1.
tmdb_api_get() {
    local path_and_query="$1"
    local key="$2"
    if [[ "$key" == *.*.* ]]; then
        curl -s -H "Authorization: Bearer ${key}" "https://api.themoviedb.org/3${path_and_query}" 2>/dev/null
    else
        local sep="?"
        [[ "$path_and_query" == *\?* ]] && sep="&"
        curl -s "https://api.themoviedb.org/3${path_and_query}${sep}api_key=${key}" 2>/dev/null
    fi
}

# Resolve a TVDB id to a TMDB show id via TMDB's external-id lookup. Echoes the TMDB id, or nothing on failure.
tmdb_find_by_tvdb() {
    local tvdb_id="$1"
    local resp
    resp=$(tmdb_api_get "/find/${tvdb_id}?external_source=tvdb_id" "$TMDB_API_KEY")
    echo "$resp" | grep -o '"id":[0-9]*' | head -n1 | grep -o '[0-9]*' || true
}

# Fetch a TMDB show's status string (e.g. "Returning Series", "Ended", "Canceled"). Echoes it, or nothing on failure.
tmdb_get_status() {
    local tmdb_id="$1"
    local resp
    resp=$(tmdb_api_get "/tv/${tmdb_id}" "$TMDB_API_KEY")
    echo "$resp" | grep -o '"status":"[^"]*"' | head -n1 | cut -d'"' -f4
}

# Returns 0 if a TMDB status string counts as "off-air" (won't grow further).
status_is_offair() {
    case "$1" in
        Ended|Canceled|ManualOffair) return 0 ;;
        *) return 1 ;;
    esac
}

# Returns 0 if a cached status should never be re-checked against TMDB again.
# Broader than status_is_offair() - ManualActive is a terminal state too (the
# user already answered for it), even though it isn't off-air.
status_is_settled() {
    case "$1" in
        Ended|Canceled|ManualOffair|ManualActive) return 0 ;;
        *) return 1 ;;
    esac
}

# Look up a cached line for a tvdb_id: "tmdb_id|status|checked_epoch". Echoes nothing if not cached.
load_tmdb_cache_line() {
    local tvdb_id="$1"
    [ -f "$TMDB_CACHE_FILE" ] || return 0
    grep "^${tvdb_id}|" "$TMDB_CACHE_FILE" 2>/dev/null | tail -n1 | cut -d'|' -f2-
}

# Returns 0 if folder_name is classified off-air per the cache (fails open to "active" when unknown/uncached).
folder_is_offair() {
    local folder_name="$1"
    local tvdb_id cached_line cached_status
    tvdb_id=$(extract_tvdb_id "$folder_name")
    [ -z "$tvdb_id" ] && return 1
    cached_line=$(load_tmdb_cache_line "$tvdb_id")
    [ -z "$cached_line" ] && return 1
    cached_status=$(echo "$cached_line" | cut -d'|' -f2)
    [ -z "$cached_status" ] && return 1
    status_is_offair "$cached_status"
}

# Returns 0 if disk_name is tagged as an archive disk for share_path (ARCHIVE_DISKS__<share> config).
is_archive_disk() {
    local disk_name="$1" share_path="$2"
    local key varname list
    key=$(get_exclude_key_for_share "$share_path")
    varname="ARCHIVE_DISKS__${key}"
    list="${!varname:-}"
    if [ -z "$list" ]; then
        return 1
    fi
    local d
    local IFS=','
    for d in $list; do
        if [ "$d" = "$disk_name" ]; then
            return 0
        fi
    done
    return 1
}

# Returns 0 if share_path has any archive disks configured at all (feature-enabled check).
share_has_archive_disks() {
    local share_path="$1"
    local key varname
    key=$(get_exclude_key_for_share "$share_path")
    varname="ARCHIVE_DISKS__${key}"
    [ -n "${!varname:-}" ]
}

# Refresh the TMDB status cache for every tagged folder under share_path. Skips folders
# already cached as terminal (Ended/Canceled) - those never need re-checking. Re-checks
# everything else (new, or still active last time) since status can change.
refresh_tmdb_cache() {
    local share_path="$1"

    if [ -z "${TMDB_API_KEY:-}" ]; then
        printf "%b\n" "${RED}TMDB API key not configured. Run -C to set it up first.${RESET}" >&2
        exit 1
    fi

    printf "%b\n" "${CYAN}--- Refreshing TMDB status cache for ${BLUE}$share_path${RESET}${CYAN} ---${RESET}"

    local folders=()
    while IFS= read -r -d '' folder_name; do
        folders+=("$folder_name")
    done < <(find "$share_path" -mindepth 1 -maxdepth 1 -type d -printf '%f\0' 2>/dev/null)

    local new_cache_file
    new_cache_file=$(mktemp)
    if [ -f "$TMDB_CACHE_FILE" ]; then
        cp "$TMDB_CACHE_FILE" "$new_cache_file"
    fi

    local checked=0 skipped=0 unmatched=0
    local unmatched_folders=() unmatched_tvdb_ids=()
    local folder_name tvdb_id cached_line cached_status existing_tmdb_id tmdb_id status
    for folder_name in "${folders[@]}"; do
        tvdb_id=$(extract_tvdb_id "$folder_name")
        if [ -z "$tvdb_id" ]; then
            unmatched=$((unmatched+1))
            continue
        fi

        cached_line=$(load_tmdb_cache_line "$tvdb_id")
        cached_status=$(echo "$cached_line" | cut -d'|' -f2)
        if [ -n "$cached_status" ] && status_is_settled "$cached_status"; then
            skipped=$((skipped+1))
            continue
        fi

        existing_tmdb_id=$(echo "$cached_line" | cut -d'|' -f1)
        if [ -n "$existing_tmdb_id" ]; then
            tmdb_id="$existing_tmdb_id"
        else
            tmdb_id=$(tmdb_find_by_tvdb "$tvdb_id")
        fi

        if [ -z "$tmdb_id" ]; then
            printf "%b\n" "  ${YELLOW}No TMDB match for '${folder_name}' (tvdb-$tvdb_id).${RESET}"
            unmatched=$((unmatched+1))
            unmatched_folders+=("$folder_name")
            unmatched_tvdb_ids+=("$tvdb_id")
            continue
        fi

        status=$(tmdb_get_status "$tmdb_id")
        if [ -z "$status" ]; then
            printf "%b\n" "  ${YELLOW}Could not fetch status for '${folder_name}'.${RESET}"
            continue
        fi

        grep -v "^${tvdb_id}|" "$new_cache_file" > "${new_cache_file}.tmp" 2>/dev/null || true
        mv "${new_cache_file}.tmp" "$new_cache_file"
        printf "%s|%s|%s|%s\n" "$tvdb_id" "$tmdb_id" "$status" "$(date +%s)" >> "$new_cache_file"

        checked=$((checked+1))
        if status_is_offair "$status"; then
            printf "%b\n" "  ${GREEN}$folder_name${RESET} -> ${YELLOW}$status${RESET} (off-air)"
        else
            printf "%b\n" "  ${GREEN}$folder_name${RESET} -> ${BLUE}$status${RESET} (active)"
        fi
    done

    mv "$new_cache_file" "$TMDB_CACHE_FILE"
    chmod 600 "$TMDB_CACHE_FILE"

    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    printf "%b\n" "Checked: ${BLUE}$checked${RESET}  Skipped (already settled): ${BLUE}$skipped${RESET}  No tag/match: ${BLUE}$unmatched${RESET}"

    if [ ${#unmatched_folders[@]} -gt 0 ]; then
        echo ""
        printf "%b\n" "${YELLOW}${#unmatched_folders[@]} show(s) had a TVDB tag but no TMDB match.${RESET}"
        read -r -p "Resolve them now by manually marking Active/Off-air? (y/n): " resolve_choice
        case "$resolve_choice" in
            [Yy]*)
                local um_idx
                for (( um_idx=0; um_idx<${#unmatched_folders[@]}; um_idx++ )); do
                    local um_folder="${unmatched_folders[$um_idx]}"
                    local um_tvdb="${unmatched_tvdb_ids[$um_idx]}"
                    echo ""
                    printf "%b\n" "${CYAN}${um_folder}${RESET}"
                    read -r -p "  1) Mark Active   2) Mark Off-air   3) Skip (ask again next time): " um_choice
                    case "$um_choice" in
                        1)
                            printf "%s|manual|ManualActive|%s\n" "$um_tvdb" "$(date +%s)" >> "$TMDB_CACHE_FILE"
                            printf "%b\n" "  ${GREEN}Marked Active.${RESET}"
                            ;;
                        2)
                            printf "%s|manual|ManualOffair|%s\n" "$um_tvdb" "$(date +%s)" >> "$TMDB_CACHE_FILE"
                            printf "%b\n" "  ${GREEN}Marked Off-air.${RESET}"
                            ;;
                        *)
                            printf "%b\n" "  ${YELLOW}Skipped - will ask again next -X run.${RESET}"
                            ;;
                    esac
                done
                ;;
            *)
                ;;
        esac
    fi
}

# Function to check if a share component is consolidated (exists on 1 or fewer disks)
# Argument 1: The share component path (e.g., TVSHOWS/ShowName) — may contain spaces
is_consolidated() {
    local share_component="$1"
    local consolidated_disk_count=0
    local disk_paths=()
    get_disk_paths disk_paths

    for d_path in "${disk_paths[@]}"; do
        if [ -d "$d_path/$share_component" ]; then
            if [ -n "$(find "$d_path/$share_component" -mindepth 1 -type f 2>/dev/null | head -n 1)" ]; then
                consolidated_disk_count=$((consolidated_disk_count + 1))
            fi
        fi
    done

    if [ "$consolidated_disk_count" -le 1 ]; then
        return 0 # Consolidated (True)
    else
        return 1 # Not consolidated (False)
    fi
}

# Returns 0 if an already-consolidated (single-disk) folder is an off-air show
# that isn't on an archive disk yet, OR an active show parked on an archive
# disk that should be freed back up for archival content. Both directions are
# proactive: this runs on every normal scan, not just when space is tight.
# Only call this once is_consolidated has already confirmed a single disk holds it.
needs_archive_rebalance() {
    local share_component="$1"
    if ! share_has_archive_disks "$BASE_SHARE"; then
        return 1
    fi

    local disk_paths=()
    get_disk_paths disk_paths
    local current_disk="" d_path
    for d_path in "${disk_paths[@]}"; do
        if [ -d "$d_path/$share_component" ]; then
            if [ -n "$(find "$d_path/$share_component" -mindepth 1 -type f 2>/dev/null | head -n 1)" ]; then
                current_disk="${d_path#/mnt/}"
                break
            fi
        fi
    done
    if [ -z "$current_disk" ]; then
        return 1
    fi

    local offair=false
    if folder_is_offair "$(basename "$share_component")"; then offair=true; fi
    local on_archive=false
    if is_archive_disk "$current_disk" "$BASE_SHARE"; then on_archive=true; fi

    if [ "$offair" = true ] && [ "$on_archive" = false ]; then
        return 0
    fi
    if [ "$offair" = false ] && [ "$on_archive" = true ]; then
        return 0
    fi
    return 1
}

# Function to display fragmentation information for a selected folder
display_folder_fragmentation_info() {
    local share_component="$1"
    local total_size=0
    local fragment_count=0
    local disk_paths=()
    get_disk_paths disk_paths

    printf "%b\n" "${CYAN}--- Current Fragmentation Status ---${RESET}"

    for d_path in "${disk_paths[@]}"; do
        local disk_name="${d_path#/mnt/}"
        local full_path="$d_path/$share_component"

        if [ -d "$full_path" ]; then
            local folder_size_kb
            folder_size_kb=$(du -s "$full_path" 2>/dev/null | cut -f 1)

            if [ -n "$folder_size_kb" ] && [ "$folder_size_kb" -gt 0 ]; then
                local formatted_size
                formatted_size=$(numfmt --to=iec --from-unit=1K "$folder_size_kb")
                printf "%b\n" "  -> ${GREEN}$disk_name${RESET} (${BLUE}$full_path${RESET}): ${YELLOW}$formatted_size${RESET}"
                total_size=$((total_size + folder_size_kb))
                fragment_count=$((fragment_count + 1))
            fi
        fi
    done

    if [ "$fragment_count" -eq 0 ]; then
        printf "%b\n" "${YELLOW}Folder appears empty or consolidated to a location not checked.${RESET}"
    else
        local formatted_total_size
        formatted_total_size=$(numfmt --to=iec --from-unit=1K "$total_size")
        printf "%b\n" "${CYAN}Total Size across $fragment_count fragments: ${YELLOW}$formatted_total_size${RESET}"
    fi
    printf "%b\n" "${CYAN}------------------------------------${RESET}"
    echo ""
}

# Re-verify a planned move is still safe right before it actually runs. Plans are built
# from a single free-space snapshot taken at the start of a (possibly long) run; by the
# time a given folder's turn comes up, a concurrent writer - another share's consolidation
# run, Sonarr/Radarr grabbing new episodes, anything else landing on the same disk - can
# have already eaten the margin the plan was counting on. Checks real, live free space
# (not the stale snapshot) against the same margin rule planning used.
# Returns 0 if still safe to proceed, 1 if the disk no longer has room.
verify_move_still_safe() {
    local disk_name="$1" share_component="$2" planned_size_kb="$3"
    local current_on_dest_kb=0
    if [ -d "/mnt/$disk_name/$share_component" ]; then
        current_on_dest_kb=$(du -s "/mnt/$disk_name/$share_component" 2>/dev/null | cut -f 1)
    fi
    local required_kb=$((planned_size_kb - ${current_on_dest_kb:-0}))
    if [ "$required_kb" -lt 0 ]; then required_kb=0; fi

    local live_free_kb
    live_free_kb=$(df -P "/mnt/$disk_name" 2>/dev/null | tail -1 | awk '{ print $4 }')
    live_free_kb="${live_free_kb:-0}"

    local margin_spec="$SAFETY_BUFFER_GB"
    if is_archive_disk "$disk_name" "$BASE_SHARE"; then margin_spec="${ARCHIVE_SAFETY_BUFFER_GB:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}"; fi
    local margin_kb
    margin_kb=$(resolve_margin_kb "$margin_spec" "$disk_name")

    if [ "$((live_free_kb - required_kb))" -lt "$margin_kb" ]; then
        return 1
    fi
    return 0
}

# Function to safely execute rsync move
execute_move() {
    local src_dir_name="$1"
    local dest_disk="$2"
    local disk_paths=()
    get_disk_paths disk_paths

    printf "%b\n" "${CYAN}>> Preparing to move '${src_dir_name}' to disk '$dest_disk'...${RESET}"

    local dest_path="/mnt/$dest_disk/$src_dir_name"

    if [ "$dry_run" = true ]; then
        printf "%b\n" "   ${YELLOW}[DRY RUN] Would consolidate all fragments of '$src_dir_name' to '$dest_path'.${RESET}"
        printf "%b\n" "   ${YELLOW}[DRY RUN] Would use rsync to move and remove source files. Use the -f flag at script start to perform actual moves.${RESET}"
        return 0
    fi

    mkdir -p "$dest_path"
    # mkdir -p creates this top-level folder owned by whoever is running the script
    # (root over SSH/screen, nobody via the User Scripts plugin, etc). rsync below
    # preserves ownership on everything it transfers, but a trailing slash on both
    # sides means it treats dest_path itself as already-existing and never touches
    # its ownership - so without this, the top folder's owner depends on how the
    # script happened to be invoked instead of matching the rest of the share.
    chown nobody:users "$dest_path" 2>/dev/null || true
    chmod 777 "$dest_path" 2>/dev/null || true

    for d in "${disk_paths[@]}"; do
        local source_path="$d/$src_dir_name"

        if [ -d "$source_path" ] && [ "/mnt/$dest_disk" != "$d" ]; then
            if [ $verbose -gt 0 ]; then printf "%b\n" "   Merging data from ${BLUE}$d${RESET}..."; fi
            # Trailing slash on source copies *contents* of the directory
            local rsync_exit=0
            rsync -avh --remove-source-files "$source_path/" "$dest_path/" || rsync_exit=$?

            if [ "$rsync_exit" -eq 0 ]; then
                find "$source_path" -type d -empty -delete
                rmdir "$source_path" 2>/dev/null || true
            elif [ "$rsync_exit" -eq 20 ]; then
                printf "%b\n" "${RED}   INTERRUPTED: rsync for '$source_path' received a termination signal (Ctrl+C, or something externally sent SIGINT/SIGTERM/SIGHUP).${RESET}" >&2
                printf "%b\n" "${YELLOW}   Files already fully copied in this transfer were removed from the source as designed; the file in progress at the moment of interruption was NOT removed from the source. Safe to re-run — rsync will skip anything already copied.${RESET}" >&2
                # rsync creates directories restrictively (root-owned, mode 700) while
                # it's still populating them, and only relaxes them to match the source
                # once that directory's transfer finishes - an interrupted directory is
                # left stuck in that intermediate state otherwise. Confirmed live: an
                # out-of-space rsync left empty root:root/700 season folders behind.
                chown -R nobody:users "$dest_path" 2>/dev/null || true
                chmod -R ugo+rwX "$dest_path" 2>/dev/null || true
                exit 130
            else
                printf "%b\n" "${RED}   WARNING: Rsync failed from '$source_path' (exit $rsync_exit). Skipping cleanup.${RESET}" >&2
                # Same fix-up as the interrupted case above - a failure (e.g. the
                # destination running out of space mid-transfer) leaves the same kind
                # of restrictively-owned partial directories behind.
                chown -R nobody:users "$dest_path" 2>/dev/null || true
                chmod -R ugo+rwX "$dest_path" 2>/dev/null || true
            fi
        fi
    done
    printf "%b\n" "${GREEN}Move execution complete for '$src_dir_name'.${RESET}"
}

# Function for manual path entry
configure_manual_base_share() {
    while true; do
        local prompt_str
        printf -v prompt_str "Enter the base share path (e.g., /mnt/user/TVSHOWS). Current: %b: " "${BLUE}$BASE_SHARE${RESET}"
        read -r -p "$prompt_str" NEW_BASE_SHARE_INPUT

        if [ -z "$NEW_BASE_SHARE_INPUT" ]; then
            printf "%b\n" "Using current base share: ${BLUE}$BASE_SHARE${RESET}"
            break
        fi

        if [ -d "$NEW_BASE_SHARE_INPUT" ]; then
            BASE_SHARE="${NEW_BASE_SHARE_INPUT%/}"
            printf "%b\n" "Base Share set to: ${BLUE}$BASE_SHARE${RESET}"
            break
        else
            printf "%b\n" "${RED}Error: '$NEW_BASE_SHARE_INPUT' is not a valid directory. Please try again.${RESET}" >&2
        fi
    done
}

# --- Share Selection Logic ---
select_base_share() {
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}       Select Base Share for Consolidation       ${RESET}"
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"

    local shares=()
    # Use -print0 / read -d '' to safely handle share names with spaces
    while IFS= read -r -d '' share_name; do
        shares+=("$share_name")
    done < <(find /mnt/user -maxdepth 1 -mindepth 1 -type d -not -name '@*' -printf '%P\0' 2>/dev/null | sort -z)

    if [ ${#shares[@]} -eq 0 ]; then
        printf "%b\n" "${YELLOW}WARNING: No user shares found in /mnt/user/. Proceeding with manual input.${RESET}"
        configure_manual_base_share
        return 0
    fi

    echo "Available Shares in /mnt/user/:"
    local i=1
    for share_name in "${shares[@]}"; do
        printf "%b\n" "  ${GREEN}$i${RESET}) $share_name"
        i=$((i + 1))
    done
    printf "%b\n" "  ${GREEN}L${RESET}) Enter a custom path manually."

    while true; do
        local prompt_str
        printf -v prompt_str "Enter number of share or 'L' for custom path: "
        read -r -p "$prompt_str" SELECTION

        if [[ "$SELECTION" == "L" || "$SELECTION" == "l" ]]; then
            configure_manual_base_share
            break
        fi
        if [[ "$SELECTION" =~ ^[0-9]+$ ]] && [ "$SELECTION" -ge 1 ] && [ "$SELECTION" -le ${#shares[@]} ]; then
            SELECTED_SHARE_NAME="${shares[$((SELECTION - 1))]}"
            BASE_SHARE="/mnt/user/$SELECTED_SHARE_NAME"
            printf "%b\n" "Base Share set to: ${BLUE}$BASE_SHARE${RESET}"
            break
        else
            printf "%b\n" "${RED}Invalid selection. Please enter a number between 1 and ${#shares[@]}, or 'L'.${RESET}" >&2
        fi
    done
    echo ""
}

# Function to prompt the user for the minimum free space safety margin in GB
prompt_for_min_free_space() {
    local default_spec="$SAFETY_BUFFER_GB"

    printf "%b\n" "${CYAN}--- Safety Margin Configuration ---${RESET}"
    printf "%b\n" "The current default minimum free space safety margin is ${BLUE}$(margin_display_string "$default_spec")${RESET}."
    printf "%b\n" "This script will ensure the destination disk has at least this much free space AFTER the move."

    while true; do
        local prompt_str
        printf -v prompt_str "Enter a new minimum free space amount - a number of GB, or a percent like '10%%' - or press Enter to use the default of %b: " "${GREEN}$(margin_display_string "$default_spec")${RESET}"
        read -r -p "$prompt_str" USER_INPUT_SPEC

        if [ -z "$USER_INPUT_SPEC" ]; then
            printf "%b\n" "Using current safety margin: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
            return 0
        fi
        if [[ "$USER_INPUT_SPEC" =~ ^[1-9][0-9]*$ ]]; then
            SAFETY_BUFFER_GB="$USER_INPUT_SPEC"
            printf "%b\n" "Safety margin set to: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
            return 0
        elif [[ "$USER_INPUT_SPEC" =~ ^[1-9][0-9]*%$ ]] && (( ${USER_INPUT_SPEC%\%} < 100 )); then
            SAFETY_BUFFER_GB="$USER_INPUT_SPEC"
            printf "%b\n" "Safety margin set to: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
            return 0
        else
            printf "%b\n" "${RED}Invalid input. Please enter a positive whole number of GB, a percent like '10%%' (1-99), or press Enter.${RESET}" >&2
        fi
    done
}

# --- Helper: Populate DISK_FREE, DISK_TOTAL_KB, and DISK_SHARE_USAGE associative arrays ---
# Declares all three as global (-gA) so child functions can write to them reliably.
# Uses global BASE_SHARE.
init_disk_state() {
    declare -gA DISK_FREE=()
    declare -gA DISK_TOTAL_KB=()
    declare -gA DISK_SHARE_USAGE=()
    local disk_paths=()
    get_disk_paths disk_paths
    local share_path_relative="${BASE_SHARE#/mnt/user/}"

    printf "%b\n" "Scanning initial disk state..."
    print_scan_quip
    for d_path in "${disk_paths[@]}"; do
        local disk_name="${d_path#/mnt/}"
        local current_free current_total
        read -r current_total current_free < <(df -P "$d_path" 2>/dev/null | tail -1 | awk '{ print $2, $4 }')

        if ! [[ "$current_free" =~ ^[0-9]+$ ]]; then
            current_free=0
            printf "%b\n" "${YELLOW}  WARNING: Failed to read free space for $disk_name. Assuming 0KB free.${RESET}"
        fi
        if ! [[ "$current_total" =~ ^[0-9]+$ ]]; then
            current_total=0
        fi

        DISK_FREE["$disk_name"]="$current_free"
        DISK_TOTAL_KB["$disk_name"]="$current_total"

        local current_share_usage=0
        if [ -d "$d_path/$share_path_relative" ]; then
            current_share_usage=$(du -s "$d_path/$share_path_relative" 2>/dev/null | cut -f 1)
        fi
        DISK_SHARE_USAGE["$disk_name"]="${current_share_usage:-0}"

        if [ $verbose -gt 1 ]; then
            printf "%b\n" "  $disk_name: Free=${BLUE}$(numfmt --to=iec --from-unit=1K ${DISK_FREE[$disk_name]})${RESET}, ShareUsed=${BLUE}$(numfmt --to=iec --from-unit=1K ${DISK_SHARE_USAGE[$disk_name]})${RESET}"
        fi
    done
}

# Resolves a margin spec ("200" = fixed GB, "10%" = percent of that disk's own total
# capacity) to a concrete KB amount for one specific disk. Percent has to be resolved
# per-disk rather than once globally, since the same "10%" means a different KB amount
# on a 2TB pool vs a 7.3TB array disk. Falls back to a live `df` call for total capacity
# if DISK_TOTAL_KB (populated by init_disk_state) doesn't have this disk yet - keeps
# this safe to call from verify_move_still_safe, which runs after planning without
# re-scanning disk state.
resolve_margin_kb() {
    local margin_spec="$1" disk_name="$2"

    if [[ "$margin_spec" =~ ^([0-9]+)%$ ]]; then
        local pct="${BASH_REMATCH[1]}"
        local total_kb="${DISK_TOTAL_KB[$disk_name]:-}"
        if [ -z "$total_kb" ] || [ "$total_kb" -eq 0 ]; then
            total_kb=$(df -P "/mnt/$disk_name" 2>/dev/null | tail -1 | awk '{ print $2 }')
            total_kb="${total_kb:-0}"
        fi
        echo $(( total_kb * pct / 100 ))
    else
        echo $(( margin_spec * 1024 * 1024 ))
    fi
}

# Human-readable form of a margin spec for banners/summaries, since a percent-based
# margin resolves to a different absolute size per disk and can't be shown as one
# fixed GB figure the way the old plain-GB-only margin could.
margin_display_string() {
    local margin_spec="$1"
    if [[ "$margin_spec" =~ ^[0-9]+%$ ]]; then
        echo "${margin_spec} of each disk's total capacity"
    else
        echo "$(numfmt --to=iec --from-unit=1K $((margin_spec * 1024 * 1024)))"
    fi
}

# Picks the winning line from a scored candidate file (lines of
# archive_rank,file_count,free_kb,disk_name). The genuine efficiency signal - a disk
# already holding most of a folder's files - still wins outright, since candidates only
# tie on that once every disk is equally fresh/fragmented (e.g. a folder being freed off
# an archive disk, where no normal disk holds any of it yet). When several disks really
# are tied, rotates through them by round-robin instead of always taking whichever has
# the most free space - so a run placing many active folders doesn't pile them all onto
# whichever single disk happens to look emptiest, which matters for how many can stream
# from that disk at once. Result (one CSV line) written to nameref $2.
pick_best_candidate() {
    local candidates_file="$1"
    local -n _pick_out="$2"

    local best_rank
    best_rank=$(cut -d, -f1 "$candidates_file" | sort -n | head -n1)
    local tier1_file tier2_file
    tier1_file=$(mktemp)
    awk -F, -v r="$best_rank" '$1 == r' "$candidates_file" > "$tier1_file"

    local best_count
    best_count=$(cut -d, -f2 "$tier1_file" | sort -n | tail -n1)
    tier2_file=$(mktemp)
    awk -F, -v c="$best_count" '$2 == c' "$tier1_file" > "$tier2_file"

    local tier2_count
    tier2_count=$(wc -l < "$tier2_file")

    if [ "$tier2_count" -le 1 ]; then
        _pick_out=$(head -n1 "$tier2_file")
    else
        local tier2_sorted idx
        tier2_sorted=$(sort -t, -k4,4 "$tier2_file")
        idx=$(( ${ROUND_ROBIN_COUNTER:-0} % tier2_count ))
        ROUND_ROBIN_COUNTER=$(( ${ROUND_ROBIN_COUNTER:-0} + 1 ))
        _pick_out=$(echo "$tier2_sorted" | sed -n "$((idx + 1))p")
    fi

    rm -f "$tier1_file" "$tier2_file"
}

# --- Helper: Find best destination disk for a share component ---
# Uses DISK_FREE (pre-populated by init_disk_state) and SAFETY_BUFFER_GB/ARCHIVE_SAFETY_BUFFER_GB.
# Result written to nameref variable passed as $2.
# Returns 1 if no valid disk found.
find_best_disk_for_folder() {
    local share_component="$1"
    local -n _best_disk_result="$2"
    local disk_paths=()
    get_disk_paths disk_paths

    local TOTAL_FOLDER_SIZE=0
    for d_path in "${disk_paths[@]}"; do
        if [ -d "$d_path/$share_component" ]; then
            local frag_size
            frag_size=$(du -s "$d_path/$share_component" 2>/dev/null | cut -f 1)
            TOTAL_FOLDER_SIZE=$((TOTAL_FOLDER_SIZE + ${frag_size:-0}))
        fi
    done

    local TEMP_CANDIDATES
    TEMP_CANDIDATES=$(mktemp)

    local folder_offair=false
    if folder_is_offair "$(basename "$share_component")"; then folder_offair=true; fi

    for d_path in "${disk_paths[@]}"; do
        local disk_name="${d_path#/mnt/}"

        if is_disk_excluded_for_share "$disk_name" "$BASE_SHARE"; then
            continue
        fi

        local disk_is_archive=false
        if is_archive_disk "$disk_name" "$BASE_SHARE"; then disk_is_archive=true; fi
        local archive_rank=0
        if share_has_archive_disks "$BASE_SHARE"; then
            if [ "$folder_offair" = false ] && [ "$disk_is_archive" = true ]; then continue; fi
            if [ "$folder_offair" = true ] && [ "$disk_is_archive" = false ]; then archive_rank=1; fi
        fi

        local current_folder_on_disk_size=0
        if [ -d "$d_path/$share_component" ]; then
            current_folder_on_disk_size=$(du -s "$d_path/$share_component" 2>/dev/null | cut -f 1)
        fi

        local REQUIRED_SPACE=$((TOTAL_FOLDER_SIZE - ${current_folder_on_disk_size:-0}))
        if [ "$REQUIRED_SPACE" -lt 0 ]; then REQUIRED_SPACE=0; fi

        local DFREE="${DISK_FREE[$disk_name]:-0}"
        local margin_spec="$SAFETY_BUFFER_GB"
        if [ "$disk_is_archive" = true ]; then margin_spec="${ARCHIVE_SAFETY_BUFFER_GB:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}"; fi
        local margin_kb
        margin_kb=$(resolve_margin_kb "$margin_spec" "$disk_name")
        if [ "$((DFREE - REQUIRED_SPACE))" -lt "$margin_kb" ]; then
            continue
        fi

        local CURRENT_FILE_COUNT=0
        if [ -d "$d_path/$share_component" ]; then
            CURRENT_FILE_COUNT=$(find "$d_path/$share_component" -type f 2>/dev/null | wc -l)
        fi

        printf "%s,%s,%s,%s\n" "$archive_rank" "$CURRENT_FILE_COUNT" "$DFREE" "$disk_name" >> "$TEMP_CANDIDATES"
    done

    _best_disk_result=""
    if [ -s "$TEMP_CANDIDATES" ]; then
        local TOP_CANDIDATE
        pick_best_candidate "$TEMP_CANDIDATES" TOP_CANDIDATE
        _best_disk_result=$(echo "$TOP_CANDIDATE" | cut -d, -f4)
    fi

    rm -f "$TEMP_CANDIDATES"

    if [ -z "$_best_disk_result" ]; then
        return 1
    fi
    return 0
}

# Shared execution step for every mode, once PLAN_ARRAY/PLAN_SIZES_KB are built.
# Caller is responsible for the empty-plan check and the dry-run message/return before
# calling this (wording differs slightly per mode) - this starts at the optional confirm.
# confirm_prompt: if non-empty, ask this Y/N question before executing (empty string
# skips confirmation entirely, used by Auto mode's unattended cron path).
# pre_disk_free_varname: name of an already-populated free-space assoc array to use as
# the "before" snapshot in the Pushover/email report (e.g. "DISK_FREE", "IC_DISK_FREE").
confirm_and_execute_plan() {
    local mode_label="$1" confirm_prompt="$2" pre_disk_free_varname="$3"

    if [ -n "$confirm_prompt" ]; then
        printf "%b\n" "${RED}This will MOVE files for ${#PLAN_ARRAY[@]} folder(s). THIS CANNOT BE UNDONE.${RESET}"
        printf "%b\n" "${CYAN}--------------------${RESET}"
        local CONFIRM
        while true; do
            read -r -p "$confirm_prompt" CONFIRM
            case "$CONFIRM" in
                ""|[Yy]|[Yy][Ee][Ss])
                    break
                    ;;
                [Nn]|[Nn][Oo])
                    printf "%b\n" "${YELLOW}Cancelled by user.${RESET}"
                    return 1
                    ;;
                *)
                    printf "%b\n" "${RED}Invalid input. Please answer 'yes' or 'no'.${RESET}"
                    ;;
            esac
        done
    fi

    local TOTAL_MOVES=${#PLAN_ARRAY[@]}
    local CURRENT_MOVE_INDEX=1

    local PLAN_TOTAL_KB=0
    local plan_size_item
    for plan_size_item in "${PLAN_SIZES_KB[@]}"; do PLAN_TOTAL_KB=$((PLAN_TOTAL_KB + plan_size_item)); done
    local MOVE_BYTES_DONE_KB=0
    local MOVE_SECONDS_DONE=0
    local plan_total_fmt
    plan_total_fmt=$(numfmt --to=iec --from-unit=1K "$PLAN_TOTAL_KB")

    printf "%b\n" "${CYAN}Total Folders to Move: ${BLUE}$TOTAL_MOVES${RESET} (${BLUE}${plan_total_fmt}${RESET} total)"

    for plan_item in "${PLAN_ARRAY[@]}"; do
        local SRCDIR="${plan_item%|*}"
        local DESTDISK="${plan_item#*|}"
        local item_size_kb="${PLAN_SIZES_KB[$((CURRENT_MOVE_INDEX-1))]:-0}"

        if [ "$dry_run" = false ] && ! verify_move_still_safe "$DESTDISK" "$SRCDIR" "$item_size_kb"; then
            printf "%b\n" "${RED}  [SKIP]: '${SRCDIR}' -> ${DESTDISK} no longer has the safety margin - disk usage changed since planning. Skipping this move.${RESET}"
            CURRENT_MOVE_INDEX=$((CURRENT_MOVE_INDEX + 1))
            continue
        fi

        printf "\n%b\n" "${CYAN}--------------------------------------------------------${RESET}"
        printf "%b\n" "${CYAN}[PROGRESS: ${CURRENT_MOVE_INDEX}/${TOTAL_MOVES}] Moving '${SRCDIR}' -> '${DESTDISK}'${RESET}"
        printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
        local move_start=$SECONDS
        execute_move "$SRCDIR" "$DESTDISK"
        local move_elapsed=$((SECONDS - move_start))
        printf "%b\n" "${GREEN}Move complete for '$SRCDIR'.${RESET} (${BLUE}$(format_duration "$move_elapsed")${RESET})"

        MOVE_BYTES_DONE_KB=$((MOVE_BYTES_DONE_KB + item_size_kb))
        MOVE_SECONDS_DONE=$((MOVE_SECONDS_DONE + move_elapsed))

        if [ "$dry_run" = false ] && [ "$MOVE_SECONDS_DONE" -gt 0 ] && [ "$CURRENT_MOVE_INDEX" -lt "$TOTAL_MOVES" ]; then
            local throughput_kb_s=$((MOVE_BYTES_DONE_KB / MOVE_SECONDS_DONE))
            if [ "$throughput_kb_s" -gt 0 ]; then
                local remaining_kb=$((PLAN_TOTAL_KB - MOVE_BYTES_DONE_KB))
                local eta_seconds=$((remaining_kb / throughput_kb_s))
                local rate_fmt eta_fmt
                rate_fmt=$(numfmt --to=iec --from-unit=1K "$throughput_kb_s")
                eta_fmt=$(format_duration "$eta_seconds")
                printf "%b\n" "${CYAN}  Observed rate: ${BLUE}${rate_fmt}/s${RESET}${CYAN}. Estimated time remaining: ${BLUE}${eta_fmt}${RESET}${CYAN} ($((TOTAL_MOVES - CURRENT_MOVE_INDEX)) folder(s) left).${RESET}"
            fi
        fi

        CURRENT_MOVE_INDEX=$((CURRENT_MOVE_INDEX + 1))
    done

    printf "%b\n" "${GREEN}ALL MOVES COMPLETE.${RESET}"

    if [ "$dry_run" = false ] && { [ "$send_pushover" = true ] || [ "$send_mail" = true ]; }; then
        declare -A POST_DISK_FREE
        snapshot_disk_free POST_DISK_FREE
        build_move_report "$pre_disk_free_varname" POST_DISK_FREE PLAN_ARRAY "$mode_label"
        send_run_notifications "consld8-auto: ${mode_label} run complete"
    fi
}

# --- Interactive Mode Logic ---
interactive_consolidation() {
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}     UnRAID Consolidation Script (Interactive)   ${RESET}"
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"

    if [ "$dry_run" = true ]; then
        printf "%b\n" ">> MODE: ${YELLOW}DRY RUN (Test mode). Add -f to execute moves.${RESET}"
    else
        printf "%b\n" ">> MODE: ${GREEN}FORCE (Execution mode). Files WILL be moved.${RESET}"
    fi
    echo ""

    check_unraid_share_config "$BASE_SHARE"

    # Safety margin
    if [ "$safety_set_by_arg" = false ]; then
        prompt_for_min_free_space
    else
        printf "%b\n" "Safety margin set by -s flag: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
    fi
    echo ""

    local filter_consolidated=false

    printf "%b\n" "${CYAN}--- Folder Filtering ---${RESET}"
    echo "Do you want to exclude folders that are already consolidated (only on one disk)?"
    printf "%b\n" "  ${GREEN}1${RESET}) Yes, only show fragmented folders (Recommended) [Enter = this]"
    printf "%b\n" "  ${GREEN}2${RESET}) No, show all folders (Consolidated and Fragmented)."

    while true; do
        read -r -p "Select filter option (1 or 2) [Enter = 1]: " FILTER_SELECTION
        case "$FILTER_SELECTION" in
            ""|1)
                filter_consolidated=true
                printf "%b\n" "${YELLOW}Filter set: Only Fragmented folders will be listed.${RESET}"
                break
                ;;
            2)
                filter_consolidated=false
                printf "%b\n" "${YELLOW}Filter set: All folders will be listed.${RESET}"
                break
                ;;
            *)
                printf "%b\n" "${RED}Invalid selection. Please enter 1 or 2.${RESET}"
                ;;
        esac
    done
    echo ""

    if [ "$letter_filter_set_by_arg" = true ]; then
        parse_letter_filter "$LETTER_FILTER_SPEC"
        if [ "$LETTER_FILTER_ENABLED" = true ]; then
            printf "%b\n" "Letter filter set by -n flag: ${BLUE}${LETTER_FILTER_SPEC}${RESET}"
        fi
    else
        prompt_for_letter_filter
    fi

    printf "%b\n" "Scanning for subfolders in ${BLUE}$BASE_SHARE${RESET}..."
    print_scan_quip

    local all_folders=()
    # Use -print0 / read -d '' to safely handle folder names with spaces
    while IFS= read -r -d '' folder_name; do
        all_folders+=("$folder_name")
    done < <(find "$BASE_SHARE" -mindepth 1 -maxdepth 1 -type d \
        -not -name '.trash' \
        -not -name '.recycle' \
        -not -name '.Recycle' \
        -printf '%P\0' | sort -z)

    if [ ${#all_folders[@]} -eq 0 ]; then
        printf "%b\n" "${RED}ERROR: No subdirectories found in '$BASE_SHARE'. Exiting.${RESET}" >&2
        exit 1
    fi

    # Apply letter + consolidated filters to build the display list
    local display_folders=()
    for folder_name in "${all_folders[@]}"; do
        if ! folder_matches_letter_filter "$folder_name"; then
            continue
        fi
        local share_component="${BASE_SHARE#/mnt/user/}/$folder_name"
        if [ "$filter_consolidated" = true ]; then
            if ! is_consolidated "$share_component" || needs_archive_rebalance "$share_component"; then
                display_folders+=("$folder_name")
            fi
        else
            display_folders+=("$folder_name")
        fi
    done

    if [ ${#display_folders[@]} -eq 0 ]; then
        printf "%b\n" "${GREEN}Success!${RESET} ${YELLOW}All folders are already consolidated. Nothing to do.${RESET}"
        return 0
    fi

    # --- Toggle Selection UI ---
    # toggled[i] = "true" | "false"
    local toggled=()
    for (( i=0; i<${#display_folders[@]}; i++ )); do
        toggled[$i]="false"
    done

    # Precompute size + consolidation-status + fragmentation stats per folder ONCE —
    # redraws just read these cached arrays instead of re-running du/find on every
    # arrow key press.
    local precompute_disk_paths=()
    get_disk_paths precompute_disk_paths
    local folder_size_fmt=() folder_status_icon=() folder_frag_info=()
    for (( i=0; i<${#display_folders[@]}; i++ )); do
        local folder="${display_folders[$i]}"
        local folder_size_kb
        folder_size_kb=$(du -s "$BASE_SHARE/$folder" 2>/dev/null | cut -f 1)
        folder_size_fmt[$i]=$(numfmt --to=iec --from-unit=1K "${folder_size_kb:-0}")
        local share_component="${BASE_SHARE#/mnt/user/}/$folder"

        local frag_total_kb=0 frag_max_kb=0 frag_disk_count=0
        local pc_d_path
        for pc_d_path in "${precompute_disk_paths[@]}"; do
            if [ -d "$pc_d_path/$share_component" ]; then
                if [ -n "$(find "$pc_d_path/$share_component" -mindepth 1 -type f 2>/dev/null | head -n1)" ]; then
                    local pc_disk_kb
                    pc_disk_kb=$(du -s "$pc_d_path/$share_component" 2>/dev/null | cut -f 1)
                    pc_disk_kb="${pc_disk_kb:-0}"
                    frag_total_kb=$((frag_total_kb + pc_disk_kb))
                    frag_disk_count=$((frag_disk_count + 1))
                    if [ "$pc_disk_kb" -gt "$frag_max_kb" ]; then frag_max_kb="$pc_disk_kb"; fi
                fi
            fi
        done

        if [ "$frag_disk_count" -le 1 ]; then
            folder_status_icon[$i]="${YELLOW}◐${RESET}"
            folder_frag_info[$i]="${BLUE}1 disk${RESET}"
        else
            folder_status_icon[$i]="${GREEN}●${RESET}"
            local frag_pct=0
            if [ "$frag_total_kb" -gt 0 ]; then
                frag_pct=$(( (frag_total_kb - frag_max_kb) * 100 / frag_total_kb ))
            fi
            folder_frag_info[$i]="${BLUE}${frag_disk_count} disks, ${frag_pct}% frag${RESET}"
        fi
    done

    local total=${#display_folders[@]}
    local cursor=0
    local window_start=0
    local term_lines
    term_lines=$(tput lines 2>/dev/null) || true
    [[ "$term_lines" =~ ^[0-9]+$ ]] || term_lines=24
    local viewport_size=$((term_lines - 9))
    if [ "$viewport_size" -lt 5 ]; then viewport_size=5; fi
    local typed_buffer=""
    local in_type_mode=false

    printf '\033[?1049h\033[?25l'   # enter alternate screen, hide cursor

    while true; do
        if [ "$cursor" -lt "$window_start" ]; then window_start=$cursor; fi
        if [ "$cursor" -ge $((window_start + viewport_size)) ]; then window_start=$((cursor - viewport_size + 1)); fi
        if [ "$window_start" -lt 0 ]; then window_start=0; fi

        local selected_count=0
        for (( i=0; i<total; i++ )); do
            if [ "${toggled[$i]}" = "true" ]; then selected_count=$((selected_count+1)); fi
        done

        printf '\033[H\033[2J'
        printf "%b\n" "${CYAN}╭─ Select Folders to Consolidate ${BLUE}($BASE_SHARE)${CYAN} ─╮${RESET}"
        printf "%b\n" "${CYAN}│${RESET} ${GREEN}↑/↓${RESET} move  ${GREEN}Space${RESET} toggle  ${GREEN}Enter${RESET} done  ${GREEN}A${RESET} all/none  |  or type ${GREEN}1-6${RESET} / ${GREEN}1,3,5${RESET} / ${GREEN}1-3,6${RESET} + Enter"
        printf "%b\n" "${CYAN}│${RESET} ${GREEN}●${RESET} fragmented   ${YELLOW}◐${RESET} already on one disk   ${BLUE}(disks, % frag)${RESET} shown on the right"
        echo ""

        local end=$(( window_start + viewport_size ))
        if [ "$end" -gt "$total" ]; then end="$total"; fi
        if [ "$window_start" -gt 0 ]; then
            printf "%b\n" "  ${BLUE}  ↑ ${window_start} more above${RESET}"
        fi
        for (( i=window_start; i<end; i++ )); do
            local marker cursor_mark
            if [ "${toggled[$i]}" = "true" ]; then marker="${GREEN}[x]${RESET}"; else marker="[ ]"; fi
            if [ "$i" -eq "$cursor" ]; then cursor_mark="${YELLOW}▶${RESET}"; else cursor_mark=" "; fi
            printf "%b\n" " $cursor_mark $marker ${folder_status_icon[$i]} ${GREEN}$((i+1))${CYAN}.${RESET} ${display_folders[$i]} ${BLUE}(${folder_size_fmt[$i]})${RESET}  ${folder_frag_info[$i]}"
        done
        if [ "$end" -lt "$total" ]; then
            printf "%b\n" "  ${BLUE}  ↓ $((total - end)) more below${RESET}"
        fi

        echo ""
        printf "%b\n" "${CYAN}╰─ Selected: ${BLUE}${selected_count}${RESET}${CYAN}/${total} ─ Row $((cursor+1))/${total} ─╯${RESET}"

        if [ "$in_type_mode" = true ]; then
            printf "%b" "${CYAN}Enter command: ${RESET}${typed_buffer}"
        fi

        local key
        IFS= read -rsn1 key || break

        if [ "$in_type_mode" = true ]; then
            case "$key" in
                "")
                    INPUT="$typed_buffer"
                    typed_buffer=""
                    in_type_mode=false
                    case "$INPUT" in
                        [Aa])
                            local all_on=true
                            for (( i=0; i<total; i++ )); do
                                if [ "${toggled[$i]}" = "false" ]; then all_on=false; break; fi
                            done
                            if [ "$all_on" = "true" ]; then
                                for (( i=0; i<total; i++ )); do toggled[$i]="false"; done
                            else
                                for (( i=0; i<total; i++ )); do toggled[$i]="true"; done
                            fi
                            ;;
                        [Dd])
                            : # fall through to the done check below
                            ;;
                        *)
                            if [[ "$INPUT" =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]]; then
                                local _tokens=()
                                IFS=',' read -r -a _tokens <<< "$INPUT"
                                local token
                                for token in "${_tokens[@]}"; do
                                    local range_start range_end
                                    if [[ "$token" =~ ^([0-9]+)-([0-9]+)$ ]]; then
                                        range_start="${BASH_REMATCH[1]}"
                                        range_end="${BASH_REMATCH[2]}"
                                        if [ "$range_start" -gt "$range_end" ]; then
                                            local _swap="$range_start"
                                            range_start="$range_end"
                                            range_end="$_swap"
                                        fi
                                    else
                                        range_start="$token"
                                        range_end="$token"
                                    fi
                                    local n
                                    for (( n=range_start; n<=range_end; n++ )); do
                                        if [ "$n" -ge 1 ] && [ "$n" -le "$total" ]; then
                                            local idx=$((n-1))
                                            if [ "${toggled[$idx]}" = "true" ]; then
                                                toggled[$idx]="false"
                                            else
                                                toggled[$idx]="true"
                                            fi
                                            cursor=$idx
                                        fi
                                    done
                                done
                            fi
                            ;;
                    esac
                    if [[ "$INPUT" =~ ^[Dd]$ ]]; then
                        local done_count=0
                        for (( i=0; i<total; i++ )); do
                            if [ "${toggled[$i]}" = "true" ]; then done_count=$((done_count+1)); fi
                        done
                        if [ "$done_count" -gt 0 ]; then break; fi
                    fi
                    ;;
                $'\x7f'|$'\x08')
                    typed_buffer="${typed_buffer%?}"
                    if [ -z "$typed_buffer" ]; then in_type_mode=false; fi
                    ;;
                *)
                    typed_buffer+="$key"
                    ;;
            esac
            continue
        fi

        case "$key" in
            "")
                if [ "$selected_count" -gt 0 ]; then break; fi
                ;;
            " ")
                if [ "${toggled[$cursor]}" = "true" ]; then toggled[$cursor]="false"; else toggled[$cursor]="true"; fi
                ;;
            $'\x1b')
                local seq2
                IFS= read -rsn1 -t 0.05 seq2
                if [ "$seq2" = "[" ]; then
                    local seq3
                    IFS= read -rsn1 -t 0.05 seq3
                    case "$seq3" in
                        A) cursor=$((cursor-1)); if [ "$cursor" -lt 0 ]; then cursor=$((total-1)); fi ;;
                        B) cursor=$((cursor+1)); if [ "$cursor" -ge "$total" ]; then cursor=0; fi ;;
                    esac
                fi
                ;;
            [Aa])
                local all_on=true
                for (( i=0; i<total; i++ )); do
                    if [ "${toggled[$i]}" = "false" ]; then all_on=false; break; fi
                done
                if [ "$all_on" = "true" ]; then
                    for (( i=0; i<total; i++ )); do toggled[$i]="false"; done
                else
                    for (( i=0; i<total; i++ )); do toggled[$i]="true"; done
                fi
                ;;
            [Dd])
                if [ "$selected_count" -gt 0 ]; then break; fi
                ;;
            [0-9]|,|-)
                in_type_mode=true
                typed_buffer="$key"
                ;;
            *)
                : # ignore unrecognized key
                ;;
        esac
    done

    printf '\033[?25h\033[?1049l'   # restore cursor, leave alternate screen

    # Build selected share components list
    local selected_components=()
    local i
    for (( i=0; i<${#display_folders[@]}; i++ )); do
        if [ "${toggled[$i]}" = "true" ]; then
            selected_components+=("${BASE_SHARE#/mnt/user/}/${display_folders[$i]}")
        fi
    done

    echo ""
    read -r -p "Try to consolidate ${#selected_components[@]} folder(s) to one drive? (Y/n) [Enter = Yes]: " TRY_CONSOLIDATE_CONFIRM
    case "$TRY_CONSOLIDATE_CONFIRM" in
        [Nn]*)
            printf "%b\n" "${YELLOW}Cancelled — no folders selected for planning.${RESET}"
            return 0
            ;;
    esac
    echo ""

    # --- Inline disk state scan (declare -A in same function scope avoids cross-function array issues) ---
    local ic_disk_paths=()
    get_disk_paths ic_disk_paths

    declare -A IC_DISK_FREE
    declare -A IC_DISK_SHARE_USAGE
    local ic_share_rel="${BASE_SHARE#/mnt/user/}"

    echo ""
    printf "%b\n" "Scanning disk state for planning..."
    local ic_d
    for ic_d in "${ic_disk_paths[@]}"; do
        local ic_dname="${ic_d#/mnt/}"
        local ic_free=0
        ic_free=$(df -P "$ic_d" 2>/dev/null | tail -1 | awk '{ print $4 }') || ic_free=0
        [[ "$ic_free" =~ ^[0-9]+$ ]] || ic_free=0
        IC_DISK_FREE["$ic_dname"]="$ic_free"
        local ic_usage=0
        if [ -d "$ic_d/$ic_share_rel" ]; then
            ic_usage=$(du -s "$ic_d/$ic_share_rel" 2>/dev/null | cut -f 1) || ic_usage=0
        fi
        IC_DISK_SHARE_USAGE["$ic_dname"]="${ic_usage:-0}"
    done

    # --- Build consolidation plan ---
    echo ""
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}              Consolidation Plan                        ${RESET}"
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"

    local PLAN_ARRAY=()
    local PLAN_SIZES_KB=()
    local IC_TEMP
    IC_TEMP=$(mktemp)

    local ic_sc
    for ic_sc in "${selected_components[@]}"; do
        # Total size of all fragments
        local ic_total=0
        for ic_d in "${ic_disk_paths[@]}"; do
            if [ -d "$ic_d/$ic_sc" ]; then
                local ic_frag=0
                ic_frag=$(du -s "$ic_d/$ic_sc" 2>/dev/null | cut -f 1) || ic_frag=0
                ic_total=$((ic_total + ${ic_frag:-0}))
            fi
        done

        > "$IC_TEMP"

        local ic_offair=false
        if folder_is_offair "$(basename "$ic_sc")"; then ic_offair=true; fi

        for ic_d in "${ic_disk_paths[@]}"; do
            local ic_dname="${ic_d#/mnt/}"

            if is_disk_excluded_for_share "$ic_dname" "$BASE_SHARE"; then
                continue
            fi

            local ic_is_archive=false
            if is_archive_disk "$ic_dname" "$BASE_SHARE"; then ic_is_archive=true; fi
            local ic_archive_rank=0
            if share_has_archive_disks "$BASE_SHARE"; then
                if [ "$ic_offair" = false ] && [ "$ic_is_archive" = true ]; then continue; fi
                if [ "$ic_offair" = true ] && [ "$ic_is_archive" = false ]; then ic_archive_rank=1; fi
            fi

            local ic_on_disk=0
            if [ -d "$ic_d/$ic_sc" ]; then
                ic_on_disk=$(du -s "$ic_d/$ic_sc" 2>/dev/null | cut -f 1) || ic_on_disk=0
            fi
            local ic_req=$((ic_total - ${ic_on_disk:-0}))
            if [ "$ic_req" -lt 0 ]; then ic_req=0; fi

            local ic_dfree="${IC_DISK_FREE[$ic_dname]:-0}"
            local ic_margin_spec="$SAFETY_BUFFER_GB"
            if [ "$ic_is_archive" = true ]; then ic_margin_spec="${ARCHIVE_SAFETY_BUFFER_GB:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}"; fi
            local ic_margin_kb
            ic_margin_kb=$(resolve_margin_kb "$ic_margin_spec" "$ic_dname")
            if [ "$((ic_dfree - ic_req))" -lt "$ic_margin_kb" ]; then continue; fi

            local ic_fcount=0
            if [ -d "$ic_d/$ic_sc" ]; then
                ic_fcount=$(find "$ic_d/$ic_sc" -type f 2>/dev/null | wc -l)
            fi
            printf "%s,%s,%s,%s\n" "$ic_archive_rank" "$ic_fcount" "$ic_dfree" "$ic_dname" >> "$IC_TEMP"
        done

        local ic_best=""
        if [ -s "$IC_TEMP" ]; then
            local ic_top
            pick_best_candidate "$IC_TEMP" ic_top
            ic_best=$(echo "$ic_top" | cut -d, -f4)
        fi

        if [ -n "$ic_best" ]; then
            PLAN_ARRAY+=("$ic_sc|$ic_best")
            local ic_sz=0
            ic_sz=$(du -s "$BASE_SHARE/$(basename "$ic_sc")" 2>/dev/null | cut -f 1) || ic_sz=0
            PLAN_SIZES_KB+=("${ic_sz:-0}")
            local ic_fmt
            ic_fmt=$(numfmt --to=iec --from-unit=1K "${ic_sz:-0}")
            printf "%b\n" "  ${GREEN}[PLAN]${RESET} '${ic_sc}' -> ${BLUE}$ic_best${RESET} (${YELLOW}$ic_fmt${RESET})"
        else
            printf "%b\n" "  ${RED}[SKIP]${RESET} '${ic_sc}' - No disk meets the safety margin."
        fi
    done

    rm -f "$IC_TEMP"
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"

    if [ "${#PLAN_ARRAY[@]}" -eq 0 ]; then
        printf "%b\n" "${YELLOW}Plan is empty. No valid moves possible with current safety margin.${RESET}"
        return 0
    fi

    echo ""
    if [ "$dry_run" = true ]; then
        printf "%b\n" "${YELLOW}DRY RUN: ${#PLAN_ARRAY[@]} move(s) planned. Rerun with -f to execute.${RESET}"
        return 0
    fi

    confirm_and_execute_plan "Interactive Mode" "Proceed with consolidation? (Y/n) [Enter = Yes]: " IC_DISK_FREE
}

# --- Core Logic for Automated Planning ---
auto_plan_and_execute() {
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}     Starting FULL AUTOMATED CONSOLIDATION PLANNER        ${RESET}"
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"

    local fully_automated_cron=false
    if [ "$auto_mode" = true ] && [ "$share_set_by_arg" = true ]; then
        fully_automated_cron=true
    fi

    # 1. Safety Margin Configuration
    if [ "$fully_automated_cron" = false ] && [ "$safety_set_by_arg" = false ]; then
        prompt_for_min_free_space
    else
        if [ "$safety_set_by_arg" = true ]; then
            printf "%b\n" "${YELLOW}Non-Interactive Mode: Using safety margin set by -s: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
        else
            printf "%b\n" "${YELLOW}Non-Interactive Mode: Using default safety margin: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
        fi
    fi

    printf "%b\n" "Base Share: ${BLUE}$BASE_SHARE${RESET}"
    printf "%b\n" "Safety Margin: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET} minimum free space"

    if [ "$dry_run" = true ]; then
        printf "%b\n" ">> MODE: ${YELLOW}DRY RUN (Planning Only, no files will move)${RESET}"
    else
        printf "%b\n" ">> MODE: ${GREEN}FORCE (Files WILL be moved)${RESET}"
    fi
    echo ""

    check_unraid_share_config "$BASE_SHARE"

    # 2. Scan Verbosity Configuration
    local scan_verbosity_mode=2

    if [ "$fully_automated_cron" = false ]; then
        printf "%b\n" "${CYAN}--- Scan Verbosity ---${RESET}"
        echo "How much detail do you want to see during the scanning and planning phase?"
        printf "%b\n" "  ${GREEN}1${RESET}) Verbose: Show detailed skip messages AND the full consolidation plan as it is generated."
        printf "%b\n" "  ${GREEN}2${RESET}) Minimal: Hide skip messages, but show the full consolidation plan as it is generated (Default)."
        printf "%b\n" "  ${GREEN}3${RESET}) Progress Only: Show a real-time folder count, but hide all plan output."

        while true; do
            local prompt_str
            printf -v prompt_str "Select display option (%b, %b, or %b): " "${GREEN}1${RESET}" "${GREEN}2${RESET}" "${GREEN}3${RESET}"
            read -r -p "$prompt_str" DISPLAY_SELECTION
            case "$DISPLAY_SELECTION" in
                1) scan_verbosity_mode=1; printf "%b\n" "${YELLOW}Scan set: Verbose mode.${RESET}"; break ;;
                2) scan_verbosity_mode=2; printf "%b\n" "${YELLOW}Scan set: Minimal mode.${RESET}"; break ;;
                3) scan_verbosity_mode=3; printf "%b\n" "${YELLOW}Scan set: Progress Only mode.${RESET}"; break ;;
                *) printf "%b\n" "${RED}Invalid selection. Please enter 1, 2, or 3.${RESET}" ;;
            esac
        done
        echo ""
    else
        printf "%b\n" "${YELLOW}Non-Interactive Mode: Scan verbosity set to Minimal (Mode 2).${RESET}"
    fi

    # 2b. Letter Filter Configuration
    if [ "$letter_filter_set_by_arg" = true ]; then
        parse_letter_filter "$LETTER_FILTER_SPEC"
        if [ "$LETTER_FILTER_ENABLED" = true ]; then
            printf "%b\n" "Letter filter set by -n flag: ${BLUE}${LETTER_FILTER_SPEC}${RESET}"
        fi
    elif [ "$fully_automated_cron" = false ]; then
        prompt_for_letter_filter
    else
        parse_letter_filter ""
    fi

    # 3. Build disk list once — reused throughout
    local disk_paths=()
    get_disk_paths disk_paths


    init_disk_state

    PLAN_ARRAY=()
    PLAN_SIZES_KB=()

    echo ""
    echo "Generating Consolidation Plan (Prioritizing File Count > Free Space Fallback)..."
    print_scan_quip

    local TEMP_CANDIDATES
    TEMP_CANDIDATES=$(mktemp)

    local FOLDER_COUNTER=0

    # Use -print0 / read -d '' so folder names with spaces are handled correctly
    while IFS= read -r -d '' full_src_path; do

        FOLDER_COUNTER=$((FOLDER_COUNTER + 1))
        local share_component="${full_src_path#/mnt/user/}"   # e.g., TVSHOWS/Show Name
        if [ -z "$share_component" ]; then continue; fi

        if ! folder_matches_letter_filter "$(basename "$full_src_path")"; then
            if [ "$scan_verbosity_mode" -eq 3 ]; then printf "\r%b" "${CYAN}Processing folders: ${BLUE}$FOLDER_COUNTER${RESET}"; fi
            continue
        fi

        local folder_size
        folder_size=$(du -s "$full_src_path" 2>/dev/null | cut -f 1)

        if [ "${folder_size:-0}" -lt 10 ]; then
            if [ "$scan_verbosity_mode" -eq 3 ]; then printf "\r%b" "${CYAN}Processing folders: ${BLUE}$FOLDER_COUNTER${RESET}"; fi
            continue
        fi

        # --- Check if folder is already consolidated ---
        if is_consolidated "$share_component" && ! needs_archive_rebalance "$share_component"; then
            if [ "$scan_verbosity_mode" -eq 1 ]; then
                printf "%b\n" "${YELLOW}  [SKIP]: '${share_component}' (Size: $(numfmt --to=iec --from-unit=1K $folder_size)) - Already consolidated.${RESET}"
            elif [ "$scan_verbosity_mode" -eq 3 ]; then
                printf "\r%b" "${CYAN}Processing folders: ${BLUE}$FOLDER_COUNTER${RESET}"
            fi
            continue
        elif [ "$scan_verbosity_mode" -ne 3 ]; then
            if is_consolidated "$share_component"; then
                if folder_is_offair "$(basename "$share_component")"; then
                    printf "%b\n" "${YELLOW}  [REBALANCE]: '${share_component}' is off-air and not yet on an archive disk - replanning.${RESET}"
                else
                    printf "%b\n" "${YELLOW}  [REBALANCE]: '${share_component}' is active but sitting on an archive disk - freeing it up.${RESET}"
                fi
            fi
        fi

        # Get total size across all disk fragments for this folder
        local TOTAL_FOLDER_SIZE=0
        for d_path in "${disk_paths[@]}"; do
            if [ -d "$d_path/$share_component" ]; then
                local frag_size
                frag_size=$(du -s "$d_path/$share_component" 2>/dev/null | cut -f 1)
                TOTAL_FOLDER_SIZE=$((TOTAL_FOLDER_SIZE + ${frag_size:-0}))
            fi
        done

        if [ "$TOTAL_FOLDER_SIZE" -eq 0 ]; then
            if [ "$scan_verbosity_mode" -ne 3 ]; then
                printf "%b\n" "${RED}  [SKIP]: '${share_component}' - No file fragments found. Skipping.${RESET}"
            else
                printf "\r%b" "${CYAN}Processing folders: ${BLUE}$FOLDER_COUNTER${RESET}"
            fi
            continue
        fi

        > "$TEMP_CANDIDATES"

        local folder_offair=false
        if folder_is_offair "$(basename "$share_component")"; then folder_offair=true; fi

        for d_path in "${disk_paths[@]}"; do
            local disk_name="${d_path#/mnt/}"

            if is_disk_excluded_for_share "$disk_name" "$BASE_SHARE"; then
                if [ $verbose -gt 2 ]; then printf "%b\n" "    ${YELLOW}$disk_name excluded for this share.${RESET}"; fi
                continue
            fi

            local disk_is_archive=false
            if is_archive_disk "$disk_name" "$BASE_SHARE"; then disk_is_archive=true; fi
            local archive_rank=0
            if share_has_archive_disks "$BASE_SHARE"; then
                if [ "$folder_offair" = false ] && [ "$disk_is_archive" = true ]; then
                    if [ $verbose -gt 2 ]; then printf "%b\n" "    ${YELLOW}$disk_name skipped - archive disk reserved for off-air folders.${RESET}"; fi
                    continue
                fi
                if [ "$folder_offair" = true ] && [ "$disk_is_archive" = false ]; then
                    # Not an archive disk, but kept as a fallback candidate (lower priority)
                    # in case no archive disk has room - off-air still gets consolidated.
                    archive_rank=1
                fi
            fi

            local current_folder_on_disk_size=0
            if [ -d "$d_path/$share_component" ]; then
                current_folder_on_disk_size=$(du -s "$d_path/$share_component" 2>/dev/null | cut -f 1)
            fi

            local REQUIRED_SPACE=$((TOTAL_FOLDER_SIZE - ${current_folder_on_disk_size:-0}))
            if [ "$REQUIRED_SPACE" -lt 0 ]; then REQUIRED_SPACE=0; fi

            local DFREE="${DISK_FREE[$disk_name]}"
            local margin_spec="$SAFETY_BUFFER_GB"
            if [ "$disk_is_archive" = true ]; then margin_spec="${ARCHIVE_SAFETY_BUFFER_GB:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}"; fi
            local margin_kb
            margin_kb=$(resolve_margin_kb "$margin_spec" "$disk_name")

            if [ "$((DFREE - REQUIRED_SPACE))" -lt "$margin_kb" ]; then
                if [ $verbose -gt 2 ]; then printf "%b\n" "    ${YELLOW}$disk_name FAILED safety check.${RESET}"; fi
                continue
            fi

            local CURRENT_FILE_COUNT=0
            if [ -d "$d_path/$share_component" ]; then
                CURRENT_FILE_COUNT=$(find "$d_path/$share_component" -type f 2>/dev/null | wc -l)
            fi

            printf "%s,%s,%s,%s\n" "$archive_rank" "$CURRENT_FILE_COUNT" "$DFREE" "$disk_name" >> "$TEMP_CANDIDATES"

            if [ $verbose -gt 2 ]; then
                printf "%b\n" "    ${GREEN}$disk_name PASSED. Files=$CURRENT_FILE_COUNT, Free=$(numfmt --to=iec --from-unit=1K $DFREE)${RESET}"
            fi
        done

        local BEST_DEST_DISK=""
        if [ -s "$TEMP_CANDIDATES" ]; then
            local TOP_CANDIDATE
            pick_best_candidate "$TEMP_CANDIDATES" TOP_CANDIDATE
            BEST_DEST_DISK=$(echo "$TOP_CANDIDATE" | cut -d, -f4)
            local MAX_FILE_COUNT MAX_FREE_SPACE
            MAX_FILE_COUNT=$(echo "$TOP_CANDIDATE" | cut -d, -f2)
            MAX_FREE_SPACE=$(echo "$TOP_CANDIDATE" | cut -d, -f3)

            # Use | as delimiter in plan array entries — safe even if share_component has spaces
            PLAN_ARRAY+=("$share_component|$BEST_DEST_DISK")
            PLAN_SIZES_KB+=("$TOTAL_FOLDER_SIZE")

            # Project this move's space onto the chosen disk now, so later folders in this
            # same planning pass see it as less free - otherwise every folder independently
            # scores against the same static pre-scan snapshot and all pile onto whichever
            # single disk had the most free space at scan start.
            local dest_current_size_kb=0
            if [ -d "/mnt/$BEST_DEST_DISK/$share_component" ]; then
                dest_current_size_kb=$(du -s "/mnt/$BEST_DEST_DISK/$share_component" 2>/dev/null | cut -f 1)
            fi
            local dest_required_kb=$((TOTAL_FOLDER_SIZE - ${dest_current_size_kb:-0}))
            if [ "$dest_required_kb" -lt 0 ]; then dest_required_kb=0; fi
            DISK_FREE["$BEST_DEST_DISK"]=$((${DISK_FREE["$BEST_DEST_DISK"]:-0} - dest_required_kb))

            if [ "$scan_verbosity_mode" -ne 3 ]; then
                printf "%b\n" "  ${GREEN}[PLAN]: Consolidate '${share_component}' -> ${BLUE}$BEST_DEST_DISK${RESET} (Size: $(numfmt --to=iec --from-unit=1K $TOTAL_FOLDER_SIZE))"
                printf "%b\n" "             Priority: Files=${BLUE}$MAX_FILE_COUNT${RESET}, Free=$(numfmt --to=iec --from-unit=1K $MAX_FREE_SPACE)${RESET}"
            else
                printf "\r%b" "${CYAN}Processing folders: ${BLUE}$FOLDER_COUNTER${RESET}"
            fi
        else
            if [ "$scan_verbosity_mode" -ne 3 ]; then
                printf "%b\n" "${RED}  [SKIP]: '${share_component}' (Size: $(numfmt --to=iec --from-unit=1K $TOTAL_FOLDER_SIZE)) - No disk meets the safety margin.${RESET}"
            else
                printf "\r%b" "${CYAN}Processing folders: ${BLUE}$FOLDER_COUNTER${RESET}"
            fi
        fi

    done < <(find "$BASE_SHARE" -mindepth 1 -maxdepth 1 -type d \
        -not -name '.trash' \
        -not -name '.recycle' \
        -not -name '.Recycle' \
        -print0)

    if [ "$scan_verbosity_mode" -eq 3 ]; then printf "\n"; fi

    rm -f "$TEMP_CANDIDATES"

    echo ""
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    if [ "${#PLAN_ARRAY[@]}" -eq 0 ]; then
        printf "%b\n" "${YELLOW}The plan is empty. No moves required or possible.${RESET}"
        return 0
    fi

    if [ "$dry_run" = true ]; then
        printf "%b\n" "${YELLOW}PLAN COMPLETE. Rerun with -f to execute moves.${RESET}"
        return 0
    fi

    printf "%b\n" "${CYAN}Executing Plan...${RESET}"
    confirm_and_execute_plan "Automatic Mode" "" DISK_FREE
}

# --- Disk Migration Mode (-D): move one share's folders off a specific disk onto one
# or more target disks, round-robin. Each folder still gets fully consolidated (any
# fragments elsewhere get merged into the chosen target too) via the normal
# execute_move(). Archive-disk preference is intentionally NOT applied here - the user
# named the target(s) explicitly, so that choice always wins. Safety margin and
# per-share disk exclusions are still enforced: a target without room, or excluded for
# this share, is skipped in favor of the next one in rotation.
run_drain_mode() {
    local drain_disk_paths=() drain_disk_names=() ddp
    get_disk_paths drain_disk_paths
    for ddp in "${drain_disk_paths[@]}"; do drain_disk_names+=("${ddp#/mnt/}"); done

    local drain_src_idx
    arrow_single_select drain_disk_names "Disk Migration: choose SOURCE disk to drain for ${BASE_SHARE}" drain_src_idx
    DRAIN_SOURCE_DISK="${drain_disk_names[$drain_src_idx]}"

    local drain_target_names=() ddn
    for ddn in "${drain_disk_names[@]}"; do
        if [ "$ddn" != "$DRAIN_SOURCE_DISK" ]; then drain_target_names+=("$ddn"); fi
    done

    local drain_target_result=()
    arrow_multi_select drain_target_names "Choose TARGET disk(s) for ${BASE_SHARE} (Space to toggle, Enter to confirm)" drain_target_result
    if [ ${#drain_target_result[@]} -eq 0 ]; then
        printf "%b\n" "${RED}No target disks selected. Aborting Disk Migration.${RESET}"
        return 1
    fi
    DRAIN_TARGET_DISKS=("${drain_target_result[@]}")

    local share_rel="${BASE_SHARE#/mnt/user/}"
    local src_path="/mnt/$DRAIN_SOURCE_DISK"

    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}     Disk Migration: moving '${BASE_SHARE}' off ${DRAIN_SOURCE_DISK}${RESET}"
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    printf "%b\n" "Targets (round-robin): ${BLUE}${DRAIN_TARGET_DISKS[*]}${RESET}"

    check_unraid_share_config "$BASE_SHARE"

    if [ "$share_set_by_arg" = false ] && [ "$safety_set_by_arg" = false ]; then
        prompt_for_min_free_space
    else
        if [ "$safety_set_by_arg" = true ]; then
            printf "%b\n" "${YELLOW}Using safety margin set by -s: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
        else
            printf "%b\n" "${YELLOW}Using default safety margin: ${BLUE}$(margin_display_string "$SAFETY_BUFFER_GB")${RESET}"
        fi
    fi

    if [ "$letter_filter_set_by_arg" = true ]; then
        parse_letter_filter "$LETTER_FILTER_SPEC"
    elif [ "$share_set_by_arg" = false ]; then
        prompt_for_letter_filter
    else
        parse_letter_filter ""
    fi

    local disk_paths=()
    get_disk_paths disk_paths
    init_disk_state

    echo ""
    printf "%b\n" "Scanning ${BLUE}$DRAIN_SOURCE_DISK${RESET} for ${BLUE}$BASE_SHARE${RESET} folders..."
    print_scan_quip

    local all_folders=()
    while IFS= read -r -d '' folder_name; do
        all_folders+=("$folder_name")
    done < <(find "$BASE_SHARE" -mindepth 1 -maxdepth 1 -type d \
        -not -name '.trash' \
        -not -name '.recycle' \
        -not -name '.Recycle' \
        -printf '%P\0' | sort -z)

    PLAN_ARRAY=()
    PLAN_SIZES_KB=()
    local drain_rr_idx=0
    local n_targets=${#DRAIN_TARGET_DISKS[@]}

    for folder_name in "${all_folders[@]}"; do
        if ! folder_matches_letter_filter "$folder_name"; then continue; fi

        local share_component="${share_rel}/${folder_name}"
        if [ ! -d "$src_path/$share_component" ]; then continue; fi
        if [ -z "$(find "$src_path/$share_component" -mindepth 1 -type f 2>/dev/null | head -n1)" ]; then continue; fi

        local total_size=0 d_path
        for d_path in "${disk_paths[@]}"; do
            if [ -d "$d_path/$share_component" ]; then
                local frag_size
                frag_size=$(du -s "$d_path/$share_component" 2>/dev/null | cut -f 1)
                total_size=$((total_size + ${frag_size:-0}))
            fi
        done
        if [ "$total_size" -eq 0 ]; then continue; fi

        local chosen="" tries=0 candidate
        while [ "$tries" -lt "$n_targets" ]; do
            candidate="${DRAIN_TARGET_DISKS[$(( drain_rr_idx % n_targets ))]}"
            drain_rr_idx=$((drain_rr_idx + 1))
            tries=$((tries + 1))

            if is_disk_excluded_for_share "$candidate" "$BASE_SHARE"; then
                printf "%b\n" "  ${YELLOW}[SKIP TARGET]: ${candidate} is excluded for ${BASE_SHARE} - trying next target.${RESET}"
                continue
            fi

            local cand_current_kb=0
            if [ -d "/mnt/$candidate/$share_component" ]; then
                cand_current_kb=$(du -s "/mnt/$candidate/$share_component" 2>/dev/null | cut -f 1)
            fi
            local required_kb=$((total_size - ${cand_current_kb:-0}))
            if [ "$required_kb" -lt 0 ]; then required_kb=0; fi

            local margin_spec="$SAFETY_BUFFER_GB"
            if is_archive_disk "$candidate" "$BASE_SHARE"; then margin_spec="${ARCHIVE_SAFETY_BUFFER_GB:-$DEFAULT_ARCHIVE_SAFETY_BUFFER_GB}"; fi
            local margin_kb
            margin_kb=$(resolve_margin_kb "$margin_spec" "$candidate")

            local cand_free="${DISK_FREE[$candidate]:-0}"
            if [ "$((cand_free - required_kb))" -lt "$margin_kb" ]; then
                printf "%b\n" "  ${YELLOW}[SKIP TARGET]: ${candidate} doesn't have room for '${folder_name}' - trying next target.${RESET}"
                continue
            fi

            chosen="$candidate"
            DISK_FREE["$chosen"]=$(( ${DISK_FREE["$chosen"]:-0} - required_kb ))
            break
        done

        if [ -z "$chosen" ]; then
            printf "%b\n" "${RED}  [SKIP]: '${share_component}' - none of the target disk(s) have room. Skipping.${RESET}"
            continue
        fi

        PLAN_ARRAY+=("$share_component|$chosen")
        PLAN_SIZES_KB+=("$total_size")
        printf "%b\n" "  ${GREEN}[PLAN]: '${share_component}' -> ${BLUE}${chosen}${RESET} ($(numfmt --to=iec --from-unit=1K $total_size))"
    done

    echo ""
    printf "%b\n" "${CYAN}--------------------------------------------------------${RESET}"
    if [ "${#PLAN_ARRAY[@]}" -eq 0 ]; then
        printf "%b\n" "${YELLOW}Nothing on ${DRAIN_SOURCE_DISK} for ${BASE_SHARE} (or no target disk had room). Nothing to do.${RESET}"
        return 0
    fi

    if [ "$dry_run" = true ]; then
        printf "%b\n" "${YELLOW}DRY RUN: ${#PLAN_ARRAY[@]} move(s) planned. Rerun with -f to execute.${RESET}"
        return 0
    fi

    confirm_and_execute_plan "Disk Migration" "Proceed moving these folders off ${DRAIN_SOURCE_DISK}? (Y/n) [Enter = Yes]: " DISK_FREE
}

# --- Main Execution Flow ---
if [ "$run_setup_wizard" = true ]; then
    configure_notifications
    exit 0
fi

if [ "$run_tmdb_refresh" = false ] && [ "$mode_set_by_arg" = false ] && [ "$share_set_by_arg" = false ]; then
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"
    printf "%b\n" "${CYAN}      UnRAID Consolidation Mode Selection      ${RESET}"
    printf "%b\n" "${CYAN}------------------------------------------------${RESET}"
    echo "No operation mode (-a or -I) was specified. Please select a mode to proceed."
    printf "%b\n" "  ${GREEN}1${RESET}) Interactive Mode: Toggle-select folders; auto-picks best destination disk."
    printf "%b\n" "  ${GREEN}2${RESET}) Automatic Mode: Scan all shares, plan, and execute optimized moves."
    echo ""
    main_prompt_str=""
    printf -v main_prompt_str "Select mode (%b or %b): " "${GREEN}1${RESET}" "${GREEN}2${RESET}"
    while true; do
        read -r -p "$main_prompt_str" MODE_SELECTION
        case "$MODE_SELECTION" in
            1) auto_mode=false; break ;;
            2) auto_mode=true;  break ;;
            *) printf "%b\n" "${RED}Invalid selection. Please enter 1 for Interactive or 2 for Automatic.${RESET}" ;;
        esac
    done < /dev/tty
    echo ""
fi

if [ "$share_set_by_arg" = false ]; then
    select_base_share
else
    printf "%b\n" "${CYAN}Base Share set non-interactively: ${BLUE}$BASE_SHARE${RESET}"
fi

if [ "$run_tmdb_refresh" = true ]; then
    refresh_tmdb_cache "$BASE_SHARE"
    exit 0
fi

if [ "$drain_mode" = true ]; then
    run_drain_mode
elif [ "$auto_mode" = true ]; then
    auto_plan_and_execute
else
    interactive_consolidation
fi
