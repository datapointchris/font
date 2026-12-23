# Font - Claude Code Instructions

## Dev vs Prod Data (CRITICAL)

**A local `.envrc` sets `FONT_ENV=development` in this repo directory through direnv.** Git ignores `.envrc`, so a fresh clone has none: create it with the line `export FONT_ENV=development`, then run `direnv allow`. With it loaded, any `font` command run from here (or by Claude Code whose cwd is this repo) reads/writes `.dev-data/`, NOT the real history at `~/.local/state/font/`.

- To test against **prod data**: run `FONT_ENV= font <command>` or run from outside this directory
- To test against **dev data**: just run normally from this directory
- `.dev-data/` is gitignored. Regenerate a realistic fixture (managed font names, months of history for the sparkline/discovery, both divergence cases, a rejected font) with `scripts/seed-dev-data.sh`
- The installed prod binary is at `~/.local/bin/font` -> `~/.local/share/font/bin/font`
- The prod checkout sits on a local `release` branch at the newest release tag, not on main. `install.sh` moves it with `bashselfupdate_checkout_latest` (`git checkout -B`), and `font update` moves it with `bashselfupdate_update`. Both leave HEAD on that branch rather than detached, and `font update` refuses a checkout not on a release tag, so it only gets tagged releases

If rank/history/current looks wrong, check which data directory you're hitting first.

## The Gist holds one history file per machine

A union merge cannot express a deletion. Every machine may assert every row, so a row removed here is put back by the next machine to sync from a copy that still holds it.

Each machine writes only `history-<machine>.jsonl`. `_sync_merge_histories` takes every other machine's file as authoritative and keeps only this machine's rows from the local file, so removing a row you wrote is an ordinary edit no peer can undo. The machine normalizer runs on both sides, because ownership is decided by `.machine` and older records spell it in the legacy `platform-Host` form, such as `macos-Laptop` for a machine whose current records say `laptop`.

The Gist's merged `history.jsonl` stays in place and is never read. A machine on a release without per-machine files writes the whole merged set there, and its rows arrive in its own file the first time it pushes after updating. `scripts/split-gist-history.sh` is the one-time split, and it seeds *every* machine's file rather than only the one it runs on — an unseeded machine would vanish from the others' rankings until it updated.

The local `history.jsonl` does not change shape. It stays one merged file and `lib/storage.sh` never learns the Gist holds more than one.

## Every GitHub call goes through `font_gh`

`font_gh` in `lib/sync.sh` is the one door to GitHub: the gist sync, `font install`'s release download and `scripts/split-gist-history.sh` all call it, never `gh` directly. It ends a call that GitHub does not answer in time, and `font_gh_within` takes a longer deadline for a call that moves a large file. A retry or a test stub belongs there too. Let its stderr through, because that is where it names a call that ran out of time. The `command -v gh` probes only ask whether gh is installed, and stay as they are.

## A value that starts with a dash is read as a flag

A font name, a config value and a rating message can each start with a dash, and each of the three places below reads one.

- **Never `| xargs` to trim.** With no command `xargs` runs `echo`, so a ghostty `font-family` of `--help` reads back as `Usage: echo [SHORT-OPTION]... [STRING]...`, and the rating verbs would record that string as a font name. It also strips quotes and fails on an unmatched one. `font_trim` in `lib/lib.sh` trims instead, and `lib/terminal.sh` sources `lib.sh` to get it. The surviving `wc -l | xargs` calls trim a count and are safe.
- **`grep -F -- "$pattern"`.** Without the separator `grep -Fxq --help` prints grep's help and exits 0 on GNU grep, so `font apply --help` validated and applied a font named `--help`.
- **Every verb answers `--help` before dispatch.** The rating verbs read their message as `"$*"`, so the flag became the reason and `font reject --help` hid a real font.

`tests/flag-arguments.bats` pins the first two, and `tests/help.bats` walks every verb's `--help`.

## The schedule reads only this machine's apply rows

`font schedule` decides from this machine's latest apply and its `trigger`. Turns start at fixed local hours, `FONT_SCHEDULE_FIRST_TURN_HOUR` and every `FONT_SCHEDULE_TURN_HOURS` after, all in `lib/schedule.sh`. `schedule` leads to the next turn, and `manual` or no trigger to the first after `FONT_SCHEDULE_HOLD_HOURS`. A turn is taken at the first check within `FONT_SCHEDULE_WINDOW_MINUTES` that finds the user present, and skipped otherwise. A turn timed from the last apply and caught up on return landed every overdue change at the same moment, so another tool changing the desktop on its own timer changed with this one all day. Fixed hours, placed between that tool's, keep the two apart. A check's outcome is read off the history row the apply wrote, never its exit status.

A timer run has no terminal. Its row carries machine and platform and no terminal fields, so the per-font page's terminal and size modes count only applies typed in a terminal. `get_font_on_screen` is the one answer to which font is showing: the terminal's own file, else this machine's latest apply. `random_font`, `font last`, size-up and the usage-time queries all ask it, so a timer run still knows the font on screen. Everything the apply restarts must leave the unit's cgroup, so waybar goes through `start_session_daemon` and the push runs in the foreground.

`get_schedule_turns` ends a turn at the next apply of another font, because a re-apply of one font is not a new session. Another tool restarting waybar on the five-minute marks would race this one, and two restarts at one moment can leave two bars, so checks run two minutes later.

A timer turned on in dev mode is its own unit, `font-schedule-dev`, so it never replaces or removes the installed copy's. It carries `FONT_ENV=development`, so it reads and writes `.dev-data`. Like any dev-mode apply, it still writes the real terminal configs.

On WSL the schedule never calls into Windows. A systemd unit there has no `WSL_INTEROP`, so it cannot start `cmd.exe` or `powershell.exe` (microsoft/WSL#8846, closed stale, not fixed). Presence is therefore the newest access time on the user's `/dev/pts` terminals, which moves when a terminal reads a keystroke and not when it is written to. `_windows_terminal_find_settings` globs `/mnt/c/Users` for the same reason rather than asking `cmd.exe` for the username. Do not reach for Windows' own idle time through PowerShell either. Endpoint monitoring on a managed laptop reads a Linux process starting Windows ones on a fixed interval as a pattern rather than an event. A timer run skips the terminal context, so it never reaches the `wmic.exe` resolution lookup either.

## Each font keeps its own size on each machine

Digit height brings fonts close, and some still read a size off. `size-up` and `size-down` therefore move only the font on screen: `change_font_size` writes a `size` history row naming the font, the machine and the chosen size before its digit scale. `get_font_chosen_size` reads this machine's latest row for the font. Each terminal's `*_set_font` draws that size through `calibrate_font_size`. `terminal-size.json` is the default for a font never sized here, and only moves when no font is known. A row syncs like any other. Every reader matches on `.machine`, so another screen's choice never applies here.

## Tests are bats, at the top of `tests/`

CI runs `bats tests/`, which reads the `.bats` files at the top of `tests/` and does not recurse, so a suite belongs there and loads `tests/helpers.bash`.

## `font random` weights by recency, and every managed font stays reachable

`compute_font_weights` scores each candidate from days since its last apply, and `weighted_random_choice` samples that distribution. Apply count is the wrong axis: in a real history the managed fonts' apply counts bunch together, with most of them level on the same count, while days since last use spread across the whole range.

Narrowing the draw to the minimum-count set makes a newly added font the only thing `random` can return until it catches the pack up. `list_fonts_active` is what the draw reads, and it goes through `get_history` — every font in `_JQ_NORMALIZE_FONT_NAMES` is named one way in the registry and another in the history, so a raw read compares `Fira Code Nerd Font` against a rejection filed as `FiraCode Nerd Font` and finds nothing.
