# Auto-Consolidate-for-Unraid
Fixes user share sub-folders that have been spread across multiple disks back onto one disk.

Inspired by and based on the original unRAID `diskmv` script by trinapicot, now heavily modified from it.
See: https://github.com/trinapicot/unraid-diskmv


### Support the Project

If this script helps you keep your unRAID array tidy, please consider supporting its development!

[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/mrjacobarussell)


![image](https://github.com/mrjacobarussell/Auto-Consolidate-for-Unraid/blob/main/example.png)

# 💾 consld8-auto: UnRAID Share Consolidation Script (v6.0.6)

**A powerful bash script for managing and consolidating fragmented user shares across your unRAID array disks.**

Tested on **unRAID 7.4.1**.

This script automates or facilitates the safe movement of files from fragmented shares (like `TVSHOWS` or `MOVIES`) to a single target disk/cache drive, optimizing disk usage and spin-down efficiency.

---

## ⚠️ Cause: Why Your Shares Keep Getting Fragmented

If a show or movie folder keeps splitting back across multiple disks even after you clean it up, it's not this script's fault — it's your **unRAID share settings**:

* **Allocation method** other than **High-water** lets unRAID spread new files across whichever disk it picks next, instead of filling one disk before moving to the next.
* **Split level 0** (the default) lets unRAID split a single top-level folder — e.g. `TVSHOWS/Breaking Bad/` — across multiple disks on *any* new write, undoing consolidation the moment a new episode lands.

### ✅ The Fix (do this first, before running the script)

For every share you plan to consolidate, go to **unRAID → Shares → (your share) → Settings** and set:

1. **Allocation method:** `High-water`
2. **Split level:** `1` (protects the top-level folder from being split; use `2` if you also want season/album subfolders protected)

This stops the *new* fragmentation. It does nothing about fragmentation that **already happened** before you changed the setting — that's what `consld8-auto` is for. **Fix the share settings above, then run this script** to consolidate what's already scattered.

---

## 💡 About consld8-auto

In an unRAID environment, user shares often become fragmented, with different parts of the same logical folder spread across multiple physical disks. `consld8-auto` solves this by safely moving all file fragments of a selected sub-folder (e.g., a specific TV show or movie folder) to a single, chosen destination disk using `rsync` with the `--remove-source-files` option for maximum safety and efficiency.

### Key Features

* **Three Operation Modes:** **Interactive Mode** for manual control, **Automatic Mode** for fully optimized consolidation planning, or **Disk Migration Mode** (New in v6.0.4, arrow-key driven since v6.0.6) for naming the destination disk(s) yourself — see [Disk Migration](#5-disk-migration-example-draining-a-disk) below.
* **Fully Automated Cron/Scheduler Support:** Use `-L <path>` (or just a trailing positional path) alongside `-a` to bypass all interactive prompts (Share Selection, Safety Margin, Verbosity), making it perfect for scheduling via the User Scripts plugin or cron.
* **Intelligent Planning (Auto Mode):** The script scans fragmented folders and picks the best destination disk for each one:
    1.  **Safety Margin filter:** A disk must have at least the configured minimum free space (default 200 GB, or a percent of each disk's own capacity — New in v6.0.5) left over after the move, or it's not considered at all.
    2.  **Archive preference** (if configured): an archive disk is preferred for off-air folders and ruled out for active ones — see [Archive Disks](#4-off-air-classification--archive-disks-example) below.
    3.  **Most files already there:** among what's left, the disk already holding the most files for that folder wins, reducing the amount of data that actually needs to move.
    4.  **Free space, with round-robin on real ties (New in v6.0.3):** when multiple disks are genuinely tied on everything above, the run rotates through them instead of always picking whichever looks emptiest — so a batch of folders (e.g. several active shows freed off an archive disk at once) spreads out instead of piling onto one disk, which matters for how many can stream from it at the same time.
* **Interactive multi-select:** Toggle folders one at a time, or enter a range/list in one go (`1-6`, `1,3,5`, mixed `1-3,6`) instead of a redraw per selection.
* **Pushover & email reports:** Run `-C` once to configure Pushover push notifications and/or an email recipient. Use `-p` / `-m` on future runs to get a report of every folder moved + destination disk, plus free space before/after, per disk.
* **Letter filter (New in v4.1.0):** Restrict which folders get listed/planned by first letter with `-n` (e.g. `A-C`, `A,B,D`, mixed `A-C,F`, or `#` for names not starting A-Z) — useful for working through a huge share in batches.
* **Per-share disk exclusions (New in v4.1.0):** Configure via `-C`, mirroring unRAID's own per-share Included/Excluded disks — a disk excluded for a share is never chosen as a *new* destination for it, though existing fragments already there still get merged off of it.
* **Live unRAID share config check (New in v4.2.0):** Before scanning, both modes read the share's actual config (read-only) and print its real Allocation Method + Split Level, warning if they're not set to resist re-fragmentation.
* **"Try to consolidate?" confirm (New in v4.2.0):** Interactive Mode asks once, right after you pick folders, before any disk scanning begins.
* **Multi-pool aware (Fixed in v4.2.1):** Discovers every configured pool (e.g. `cache`, plus any additional named pool) read-only from unRAID's own pool config, not just a hardcoded `/mnt/cache` — a second/third pool is scanned and usable as a destination too.
* **Arrow-key folder picker (New in v4.3.0):** Up/Down + Space + Enter to navigate and toggle, or just start typing a number/range/list like before — both work in the same screen. Runs in a scrolling, flicker-free viewport so a 600-folder share never floods your scrollback, with cached sizes/status for instant redraws.
* **Fragmentation stats in the picker (New in v5.6.0):** Each folder shows disk count + % fragmented to the right, e.g. `5 disks, 3% frag` — the % is bytes *not* on the biggest-holding disk, so a folder spread across many disks but mostly consolidated onto one reads as low-fragmentation at a glance.
* **Version banner (New in v4.3.1):** Prints `consld8-auto vX.Y.Z` first, before anything else, in every mode including `-C`.
* **Off-air classification + archive disks (New in v5.1.0, per-share since v6.0.0):** Tag disks as "archive" per share via `-C`, run `-X` to classify folders by real TMDB show status (via their Sonarr-style TVDB tag). Off-air shows route exclusively to that share's archive disks and pack tighter; still-airing shows are excluded from them entirely. Fully opt-in — no behavior change unless configured.
* **Arrow-key setup wizard (New in v6.0.0):** `-C` is an Up/Down + Enter menu now — pick what to change (notifications, TMDB, per-share disks), make the change, land back on the menu. Archive disks and exclusions are configured together per share, with the same arrow-key + Spacebar multi-select the folder picker uses.
* **Ask about unmatched shows (New in v5.7.0):** If `-X` can't resolve a tagged show against TMDB, it asks at the end of the run — mark it Active, Off-air, or skip. A manual answer is remembered and never re-asked.
* **Archive rebalancing (New in v5.4.0, bidirectional since v5.5.0):** An off-air show already sitting on a normal disk gets picked back up and moved onto an archive disk; an active show that ends up on an archive disk (revived after archiving, or just predating the feature) gets freed back off it. Both run proactively on every scan — in practice this only touches the rare folder actually on the wrong side of the boundary. Off-air folders fall back to a normal disk if no archive disk has room, so they're never stuck unconsolidated.
* **Move-time estimate (New in v5.2.0):** Shows the total data size before executing, then times each folder's move and prints a live "Estimated time remaining" calibrated to the actual observed speed on your disks — no blind upfront guessing.
* **Configured Options summary (New in v5.3.0):** Every run prints what's currently loaded from `.consld8.conf` — Pushover/mail/TMDB status, archive disks, every disk exclusion — right after the version banner, before any scanning begins.
* **Dry Run/Test Mode:** Default-enabled safety feature to simulate the entire move process without touching files.
* **Safe Execution:** Uses `rsync -avh --remove-source-files` to ensure the move completes before the source files are deleted.
* **Correct ownership on every move (Fixed in v6.0.2):** The destination folder is explicitly set to `nobody:users` right after creation, regardless of which user invoked the script (root over SSH/screen vs. `nobody` via the User Scripts plugin). If a move fails or gets interrupted partway (e.g. the destination ran out of space), any folder rsync was still populating gets the same ownership/permission cleanup instead of being left `root:700` and invisible to Sonarr/Radarr.

---

## 🛠️ Getting Started

### Prerequisites

This script is written in **Bash** and requires standard Linux tools available on the unRAID OS, including:

* **Bash 4.3+** (the script uses bash namerefs, `local -n`)
* `find`
* `du` and `df`
* `awk`
* `rsync`
* `numfmt` (standard utility for human-readable size formatting)
* `curl` (only needed for `-p` Pushover reports and `-X` TMDB classification)
* `mail`/`mailx` (only needed for `-m` email reports — not installed by default on unRAID)

### Installation

1.  **SSH into your unRAID server.**
2.  **Download the script:**

    ```bash
    wget https://raw.githubusercontent.com/mrjacobarussell/Auto-Consolidate-for-Unraid/refs/heads/main/consld8-auto-v6.sh
    # Note: Always check this repo for the latest version number before downloading.
    ```

3.  **Make the script executable:**

    ```bash
    chmod +x consld8-auto-v6.sh
    ```

4.  *(Optional but Recommended):* Run it using the **User Scripts** plugin on unRAID for easier management.

5.  *(Optional)* **One-time notification setup:**

    ```bash
    ./consld8-auto-v6.sh -C
    ```

    Walks you through configuring Pushover and/or email report settings, with a live test send for each. Settings are saved locally next to the script.

---

## ⌨️ Usage

The script defaults to **Test Mode (Dry Run)** for safety. Use the `-f` flag to enable actual file movement.

### Command Line Options

| Option | Description | Mode |
| :--- | :--- | :--- |
| `-h` | Display the usage information. | Both |
| `-t` | **Test Mode (Dry Run).** This is the **default**. No files will be moved. | Both |
| `-f` | **Force Execution.** Overrides test mode, and files **will be moved**. | Both |
| `-v` | Increase verbosity (recommended for Auto Mode planning). | Both |
| `-a` | **FULL AUTOMATIC PLANNING MODE.** Scans all folders, generates an optimized plan, and executes (if `-f` is also used). | Auto |
| `-I` | **INTERACTIVE MODE.** Prompts you to select one or more folders and a destination disk for each. | Interactive |
| **`-L <path>`** | Sets the base share path (e.g., `/mnt/user/TVSHOWS`) non-interactively. **REQUIRED for fully non-interactive execution with `-a`** (or just pass the path as the last argument, see below). | Auto |
| `-s <GB\|N%>` | Sets the required minimum Safety Buffer, overriding the default (200 GB). A plain number is GB; a number with `%` (New in v6.0.5) is a percent of each disk's own total capacity, e.g. `-s 10%`. | Both |
| `-n <spec>` | Restrict folders by first letter: single letters, ranges, comma lists (`A-C`, `A,B,D`, mixed `A-C,F`), or `#` for names not starting A-Z. Prompted interactively if omitted. | Both |
| `-p` | Send a **Pushover** notification report after a completed (non-dry-run) run. Requires `-C` setup first. | Both |
| `-m` | Send an **email** report after a completed (non-dry-run) run. Requires `-C` setup first. | Both |
| `-C` | One-time setup wizard for Pushover/email report settings, per-share disk exclusions, and/or TMDB off-air classification + archive disks, then exits. | — |
| `-X` | Refresh the off-air classification cache for the base share, then exits. Requires TMDB setup via `-C` first. | — |
| **`-D`** (New in v6.0.4, arrow-key driven since v6.0.6) | **Disk Migration mode.** Arrow-key pick a source disk to drain and one or more target disk(s), then every folder found there moves onto the targets, round-robin. See [Disk Migration](#5-disk-migration-example-draining-a-disk) below. | — |

---

### 1. Interactive Mode Example

Use this mode for granular control. Navigate with Up/Down + Space + Enter, or just type a number/range/list (`1-6`, `1,3,5`, mixed `1-3,6`) — both work in the same screen. The script picks the best destination disk for each folder you select.

```bash
# Run in Interactive Mode and Dry Run (Default)
./consld8-auto-v6.sh -I

# Run in Interactive Mode and EXECUTE the move
./consld8-auto-v6.sh -I -f
```

### 2. Automatic Mode Example

Use this mode for scheduled/unattended consolidation of an entire share. A trailing path argument works the same as `-L`:

```bash
# Dry run plan for the whole share (Default)
./consld8-auto-v6.sh -a /mnt/user/TVSHOWS

# Fully automated, non-interactive, EXECUTE the move,
# and send a Pushover + email report when it's done
./consld8-auto-v6.sh -a -f -p -m /mnt/user/TVSHOWS

# Only consolidate shows/movies starting with A through C
./consld8-auto-v6.sh -a -f -n A-C /mnt/user/TVSHOWS
```

### 3. Setup Wizard (`-C`): Disk Exclusions + Archive Disks

**New in v6.0.0:** `-C` is an arrow-key menu now (Up/Down + Enter) instead of a fixed sequence of prompts. Pick what to change, make the change, land back on the menu, then `Exit` or `Ctrl+C` when done:

```
./consld8-auto-v6.sh -C

  Pushover Notifications        [off]
  Email Reports                 [off]
  TMDB Off-air Classification   [off]
> Per-Share Disks (archive + exclusions)   [TVSHOWS, MOVIES]
  Exit
```

Picking **Per-Share Disks** walks you through, all with the same arrow-key + Spacebar multi-select the folder picker already uses:

1. Choose which share to configure (one entry per top-level `/mnt/user/` share).
2. Select archive disks for that share (Spacebar to toggle, Enter to confirm).
3. Select excluded disks for that share — a disk picked in both steps is treated as excluded (exclusion wins), with a warning.
4. If you picked any archive disks, set their safety margin — a number of GB, or a percent like `10%` of each disk's own total capacity (New in v6.0.5).

**Archive disks and exclusions are per-share**, same as unRAID's own per-share Excluded Disks — `TVSHOWS` and `MOVIES` can each have their own archive disks and exclusion list, configured independently by running this flow again and picking a different share. (Configs from before v6.0.0 had one global archive disk list; it auto-migrates to the `TVSHOWS` share on first run so nothing breaks, and from then on `-C` manages it per share.)

Excluded disks for a share are never picked as a new destination for its folders — existing fragments on them still get merged off onto an allowed disk.

### 4. Off-air Classification + Archive Disks Example

Requires Sonarr-style folder names with a TVDB tag, e.g. `Breaking Bad (2008) {tvdb-81189}`, and a free [TMDB API key or Read Access Token](https://www.themoviedb.org/settings/api) — either the classic v3 key or the newer v4 JWT works, auto-detected.

```bash
./consld8-auto-v6.sh -C
# TMDB Off-air Classification -> TMDB API key: <your key>
# Per-Share Disks -> share: TVSHOWS -> archive disks: disk1,disk2,disk3,disk4,disk5,disk6
# Safety margin for archive disks in GB: 75

# Build/refresh the classification cache (talks to TMDB; run this periodically, e.g. weekly)
./consld8-auto-v6.sh -X /mnt/user/TVSHOWS

# Normal runs read the cache only — no network calls, no slowdown
./consld8-auto-v6.sh -a -f /mnt/user/TVSHOWS
```

**How it routes:** Ended/canceled shows go to that share's archive disks and pack down to the configured safety margin; still-airing shows are excluded from them entirely so they keep room to grow elsewhere. This also runs in reverse on every scan — an off-air show still sitting on a normal disk gets picked up and moved to archive, and an active show that ends up on an archive disk (revived, or just predating this feature) gets freed back off. In practice this only ever touches the rare misplaced folder, not your whole library. If no archive disk has room, an off-air show falls back to a normal disk instead of being skipped — archive disks are a preference, not a hard requirement. Leave archive disks empty for a share in `-C` to turn this off for it.

**How it stays balanced:** each planned move is projected onto its destination disk as soon as it's picked, so a batch of off-air folders spreads across *all* of a share's archive disks instead of piling onto whichever one looked emptiest at the start. Free space is also re-checked live right before each move actually runs (not just once during planning) — if something else ate the margin in the meantime, that one move is skipped instead of running a disk out of space.

**Belt and suspenders:** you can additionally set unRAID's own **Shares → (your share) → Excluded Disks** on an archive disk, so new/active episodes can never land there in the first place, before this script even gets a chance to notice. This script's own archive routing still reaches it directly either way (it writes straight to the physical disk path, not through the share), so the two settings work together rather than conflicting — with the rebalancing above, this is now optional extra protection, not a requirement.

### 5. Disk Migration Example (draining a disk)

Use this when you want direct control over *which* disk(s) a share's folders land on — e.g. clearing a disk before pulling it from the array, or spreading out a pile of shows that ended up concentrated on one disk. Unlike every other mode, you name the destination(s) yourself instead of letting the script score and pick.

`-D` is arrow-key driven (New in v6.0.6) — just run it, no typing required:

```bash
# Dry run first (default) to see the plan
./consld8-auto-v6.sh -D -L /mnt/user/TVSHOWS

# Add -f to actually move once the plan looks right
./consld8-auto-v6.sh -D -f -L /mnt/user/TVSHOWS
```

```
╭─ Disk Migration: choose SOURCE disk to drain for /mnt/user/TVSHOWS ─╮
│ ↑/↓ move   Enter select

   disk1
   disk2
 ▶ disk5
   disk6
   ...

╭─ Choose TARGET disk(s) for /mnt/user/TVSHOWS (Space to toggle, Enter to confirm) ─╮
│ ↑/↓ move  Space toggle  A all/none  Enter confirm

   [x] disk1
   [x] disk2
 ▶ [x] disk3
   ...
```

Pick the source disk to drain, then Space-toggle one or more target disks and press Enter to confirm — folders are then assigned to the targets round-robin (folder 1 → first target, folder 2 → next, etc.).

Each folder is fully consolidated as it moves, same as every other mode — if a folder also has fragments on other disks, those get merged into the chosen target too, not just the piece that was on `disk5`. The safety margin and any configured disk exclusions for the share still apply: if the next disk in rotation doesn't have room, or is excluded for this share, it's skipped in favor of the next one in the list. Archive-disk preference is the one thing intentionally *not* applied here — you named the target(s), so that choice always wins.
