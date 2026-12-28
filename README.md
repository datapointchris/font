# font

`font` sets the terminal font on every terminal on the machine at once. It logs every apply, like,
dislike, note and rejection, and its rankings come out of that log. Which font you prefer is read
from how long you kept each one, not only from what you said about it. Sync shares one history
across machines through a GitHub Gist.

Each terminal keeps its own config. `font` owns one small file per app, holding the font family and
size, and your config includes that file. Nothing else in your config is rewritten.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/datapointchris/font/main/install.sh | bash
```

Or from a clone, which runs the same installer without piping it:

```bash
git clone https://github.com/datapointchris/font.git ~/.local/share/font
bash ~/.local/share/font/install.sh
```

The installer clones font into `$XDG_DATA_HOME/font`, which is `~/.local/share/font` when that
variable is unset. It moves the clone to its newest release tag, and links `~/.local/bin/font`.
`FONT_INSTALL_DIR` and `FONT_BIN_DIR` move either path. It also clones
[`bashselfupdate`](https://github.com/datapointchris/bashselfupdate) into `~/.local/lib`, at the
release tag `install.sh` names, and then moves it to its newest release tag. A failure
there is not fatal: every command still runs, and only `font update` and the update notice need it.
Re-running the installer moves an existing checkout to the newest tag rather than cloning again.

`font update` moves the checkout to the newest release tag. It refuses a checkout that is not
sitting on a tag, because that is a development clone and git is the tool for moving it.

font also checks once a day and prints one line when a newer release exists:

```text
font <newer> available (running <current>) — run `font update`
```

It never installs anything and never prints an error. A failed check is recorded and swallowed,
because an update notice must not break the command you typed. Nothing is printed when either
stream is not a terminal, under CI, from a checkout that is not sitting on a release tag, or within
the interval. Set `NO_AUTO_UPDATE` or `FONT_NO_AUTO_UPDATE` to turn it off, and
`FONT_AUTO_UPDATE_INTERVAL=6h` to change the cadence.

### Requirements

- `bash` 4 or newer. On macOS that means Homebrew's, since the system bash is 3.2.
- `jq` — every read of the history and the registry
- `fzf` — `change`, `info` and `unreject`
- `git` — the installer, version reporting and `font update`
- `gh` — `font install` downloads through it, and `font sync` stores history with it
- `timeout` from GNU coreutils — ends a `gh` call that GitHub never answers. macOS has none of its own:
  `brew install coreutils`
- `bashselfupdate` — `font update` and the daily notice; the installer installs it
- fontconfig — `font install` refreshes the font cache on Linux and WSL. `fc-list` also says which
  families are installed. Without it, font looks for font files named for the family
- `bat` *(optional)* — colorizes `font log`

## Starting from scratch

```bash
curl -fsSL https://raw.githubusercontent.com/datapointchris/font/main/install.sh | bash  # font, at its newest release
gh auth login                  # install downloads through gh, and sync keeps history on your account
font install --check           # which curated families this machine already has; installs nothing
font install                   # unpack the curated archive into your user font directory

echo 'include fonts/current.conf' >>~/.config/kitty/kitty.conf          # kitty reads font's file
echo 'config-file = ?fonts/current.conf' >>~/.config/ghostty/config     # ghostty reads it too
echo 'gtk-custom-css = ?fonts/current.css' >>~/.config/ghostty/config   # and its tab labels, on Linux

font change                    # pick a font in fzf and apply it, each one's record previewed beside it
font current                   # the font this terminal's file names, with its record, to confirm the apply landed
```

`font install` uses `~/fonts.tar.xz` when one exists and downloads nothing. That is the route for a
machine that cannot reach GitHub. Otherwise it downloads `fonts.tar.xz` from this repository's
`fonts-v1` release. Either way, install compares the archive's sha256 with the digest `bin/font`
pins for that release. It refuses an archive that differs, before unpacking anything. It unpacks into `~/Library/Fonts` on macOS and `$XDG_DATA_HOME/fonts` on Linux,
which is `~/.local/share/fonts` when that variable is unset. On WSL it unpacks into the Windows
user's font directory and registers each font with Windows.

The include lines are the one edit your config needs. Any font command creates either file when it
is missing, naming `monospace` at the size `~/.config/ghostty/config` or `kitty.conf` states, or at
17 when that file states none. The leading `?` tells Ghostty that a missing file is not an error.
Waybar, Hyprlock and dunst on Arch, and SketchyBar on macOS, take their own lines, listed under
`apply` below.

`apply` reloads Kitty and Ghostty, so their open windows redraw in the new font. Ghostty on Linux
takes the reload over the session bus. Ghostty on macOS takes it through its AppleScript
dictionary. Setting `macos-applescript = false` in Ghostty's config turns that dictionary off, and
the reload with it. `apply` restarts Waybar, and stops dunst so it reads the drop-in when it next
starts. Waybar is restarted rather than signaled, because Waybar's mpris module can crash on its
reload signal. On macOS `apply` reloads SketchyBar when it is running, so `sketchybarrc` reads
the new font.

Every verb answers `font <verb> --help` with its own synopsis. `font help` lists them all.

`change`, `info` and `unreject` open their fzf picker only when stdin is a terminal. `--no-input`
keeps it closed even on one. Without a terminal each exits 2 and names the form that takes the font
as an argument: `font apply <font>`, `font info <font>` or `font unreject <font>`.

## `apply`, `change`, `random`, `last` — one font written to every app at once, and logged

`apply` takes a curated name. It refuses an unknown one and suggests a few curated names that
contain it, and `font list` prints them all. `change` picks one in fzf. A font that is not installed
is still written to each config, and the command warns that terminals may show another one.

Each apply writes every app below that is present, whichever terminal you typed it in:

| App | font writes | Your config adds |
| --- | --- | --- |
| Ghostty | `~/.config/ghostty/fonts/current.conf`, and `current.css` beside it | `config-file = ?fonts/current.conf` and `gtk-custom-css = ?fonts/current.css` |
| Kitty | `~/.config/kitty/fonts/current.conf` | `include fonts/current.conf` |
| Windows Terminal, on WSL | its `settings.json`, after copying it to `settings.json.backup` | nothing |
| Waybar, on Arch | `~/.config/waybar/fonts/current.css` | `@import "fonts/current.css";` in `style.css`, and its `font-size` in `pt` |
| Hyprlock, on Arch | `~/.config/hypr/fonts/current.conf` | `source = ~/.config/hypr/fonts/current.conf`, then `font_family = $font`, and each label's text in a sized span |
| dunst, on Arch | `~/.config/dunst/dunstrc.d/99-font.conf` | nothing, since it is a drop-in |
| SketchyBar, on macOS | `~/.config/sketchybar/fonts/current.sh` | source it in `sketchybarrc` and its plugins, use `$FONT_FAMILY`, and scale each size by `$FONT_DIGIT_SCALE` |

Each `~/.config` above is `$XDG_CONFIG_HOME` when that variable is set.

The Ghostty and Kitty files are written whether or not either terminal is installed. The Arch apps
and SketchyBar are written only when their config directory exists. An include file keeps a config you track in
version control clean: font rewrites its own file whole and edits nothing around it. Windows
Terminal is the exception, and its `settings.json` is edited in place with a backup beside it.

Every app above draws every font at the same digit height. Fonts at one size do not: Serious
Shanns draws its `0` at 0.662em and Monaspice Ne at 0.743em, so the second looks a size larger.
Each size you choose is read as meant for a font whose digits are 0.74em tall, then scaled by the
registry's `digit_height` for the font applied. A font with no `digit_height` is drawn at the size
as chosen.

Digit height does not settle every font, so `size-up` and `size-down` move the size of the font on
screen and remember it for that font. Every later apply of the font, by hand or by the schedule,
draws it at that size. Until you size a font on this machine, font draws it at the machine's
default. `terminal-size.json` holds that default. It starts as the size your terminal's own config
states. When that config states none, it is 17, or 12 on Windows Terminal. font reads the main
Ghostty or Kitty config only, and none of the files it includes. Each choice is a `size` row in the history, and the row names its machine. It syncs with the rest,
and only the machine that wrote it reads it.

Waybar's scale is the `-gtk-dpi` font writes beside the family. GTK applies it to `pt` sizes and
ignores `px` ones, which is why `style.css` states its size in `pt`. dunst's size is the one on your
`dunstrc`'s own `font` line, or 10 when it has none, and the drop-in carries it scaled.

Hyprlock's scale is `$font_scale`, a plain factor such as `1.118`. A label states its size inside its
text, and hyprlang multiplies it when it reads the config:

```ini
text = <span size="{{$font_scale * 18}}pt">$USER</span>
```

`font_size = {{$font_scale * 18}}` would be simpler and fails: `font_size` is an integer setting, and
hyprlang rejects `20.124` there. A percentage span such as `size="111.8%"` is also out, because
Hyprlock's renderer adds its own scale of 1 over the text, which replaces it. Define `$font = monospace`
and `$font_scale = 1` before the `source` line, so a machine that has never run `font apply` still
parses.

Every action appends one record to the history, carrying the context it happened in:

```json
{"terminal":"ghostty","in_tmux":false,"cols":212,"rows":58,"resolution":"3440x1440","font_size":17,"machine":"laptop","platform":"macos","ts":"2026-01-04T17:24:03Z","font":"Fira Code Nerd Font","action":"apply","trigger":"manual"}
```

An apply's `trigger` says who made it: `manual` for one you typed, `schedule` for one the timer
made. A row with no `trigger` predates the field and was applied by hand. A scheduled apply runs
with no terminal, so its row carries the machine, platform, time, font and trigger and nothing else.

`random` draws from the curated families, minus the rejected ones and the font already on screen.
A font's weight grows with the days since it was last applied, up to a cap, and a font never applied
starts at the cap. Apply count is the wrong axis. Counts bunch together and separate nothing, and a
font added at zero applies would be the only thing a count-based draw returned until it caught up.

`last` toggles between the two fonts most recently applied on this machine.

## `like`, `dislike`, `note`, `reject` — opinions about the font on screen, in the same log

`like` and `dislike` take an optional reason, and `note` and `reject` require one. `unreject` picks
a rejected font in fzf with its history beside it, or takes the name, which is how a script restores
one.

These act on the font of the terminal you type them in, read from that terminal's own file. font
knows Ghostty, Kitty and Windows Terminal by their environment variables. In any other terminal
there is no current font, and these four refuse.

Rejection is a logged action, not a separate list. A font is rejected when `reject` is the later of
its `reject` and `unreject` records, so there is no second file to keep in step. A rejected font
leaves `font random` and both rankings. It stays in `font list`, `change`, `info` and `font apply`,
so it is never unreachable.

`font list --status` takes `active`, `rejected` or `all`, and defaults to `all`. The curated set is
small enough that both halves stay worth seeing. `font apply` accepts every name in it, so a
narrower default would hide a name the tool still takes. Why a font sits where it does reads per
font: `font current` and `font info` render its history, rejection reason included.

## `rank`, `stats`, `current`, `info`, `log` — what you said and what you used, kept apart

`current` shows this terminal's font with its description, history, stats and a 12-month usage
sparkline. `info` shows the same page for any curated font. `log` prints every record with the
machine and terminal it came from.

`current` reads the terminal it runs in, so it fails anywhere else. `current show` answers from
anywhere: this machine's latest apply and that font's size here, read from local files with no sync. A
script or a desktop binding asks it with `--json`, whose shape is
[`schemas/current-show.schema.json`](schemas/current-show.schema.json). Until this machine records
an apply, the family and its apply time are `null`.

font keeps two signals and never blends them:

- **Stated preference** is likes minus dislikes.
- **Revealed preference** is how long each font was active. It is reconstructed from the gap
  between consecutive `apply` records on the same machine, and the font on screen counts up to
  now. Another machine's apply says nothing about this screen, so it ends nothing here. Another
  machine's latest apply counts for nothing until that machine applies again, since nothing here
  knows when it ended.

`font rank` shows the two as separate lists, because a font you keep reaching for is a different
signal from one you liked once. Both lists rank only curated fonts that are not rejected. Under
them, the fonts the schedule has applied show how often each kept the screen until the next
scheduled change.
`font stats` reads the whole history: fonts used more than average but never rated, fonts liked
but used less than average, how many fonts you first tried each month, and the most-used font on
each machine.

`font rank` and `font stats` write color only to a terminal. `NO_COLOR` turns it off there too, and
`FORCE_COLOR` keeps it in a pipe, for a pager such as `less -R`.

## `sync` — one history across machines, each machine writing only its own file

Sync runs by itself once `font sync init` has run on the machine. Every logged action pushes in
the background, and `change` and `info` pull before they open. An apply that the schedule makes
pushes before its check ends. `init` looks for a gist described as `font-preferences`, so a
second machine joins the first one's history rather than starting its own. The gist it creates is
secret: unlisted, but readable by anyone holding its URL. Each record carries a hostname, a terminal
and a screen resolution. `status` shows the gist id, the last sync and whether gh is signed in.
`sync on` resumes syncing after `sync off` and syncs at once.

The gist holds one file per machine, `history-<host>.jsonl`, named for the lowercased short
hostname. Each machine writes only its own file. A pull takes every other machine's file as it
stands, and takes this machine's rows from the local history. A union of every machine's rows
cannot express a deletion: a row removed on one machine comes back from the next one still holding
it. With one writer per file, deleting a row you wrote is an ordinary edit to the local history,
and no other machine can put it back. Merged rows are deduplicated on timestamp, machine, font and
action, then sorted by time.

## `schedule` — a timer changes the font while you are at the machine

`font schedule on` installs the timer, a systemd user timer on Linux and WSL and a launchd agent on
macOS. `status` shows the font on screen, when the next change is due and the last check.

The font changes at fixed local hours, at the first check shortly after each turn that finds you
at the machine. A turn you are away for is skipped, so changes missed overnight never all land on
your return. A font you applied by hand holds for a set span before the next turn. At the machine
on macOS means recent input. On Linux it means logind marks your display session neither idle nor
locked. On WSL it means a recent keystroke in one of your WSL terminals. The draw is
`font random`'s. `font schedule --help` prints the turn hours, how long a turn stays open, the
hold, how often the timer checks and how long without input counts as away.

Every scheduled apply is logged with `"trigger":"schedule"`. So the history shows which fonts you
switched away from and which stayed on until the timer replaced them. `font rank` counts both for
each font under `SCHEDULED TURNS`:

```text
SCHEDULED TURNS
 1. Hack Nerd Font                   1/1 kept   0 switched
 2. Iosevka Term Slab Nerd Font      1/2 kept   1 switched after 1h 30m
 3. JetBrains Mono Nerd Font         0/1 kept   1 switched after 20m
```

A turn starts at a scheduled apply and ends at the next apply of another font on the same machine.
It was kept when the schedule made that apply, and switched when you did. Re-applying the same font
ends nothing, and a turn still running is not counted.

hypridle does not set logind's idle hint by itself. `font schedule --help` prints a `listener`
block for `hypridle.conf` that does, with the idle threshold the schedule uses on macOS and WSL.

On Linux the timer runs in the systemd user manager, which carries only the environment your session
gave it. A change needs `WAYLAND_DISPLAY` or `DISPLAY`, and under Hyprland its
`HYPRLAND_INSTANCE_SIGNATURE`. Without them a check is recorded as blocked and changes nothing. A
session that does not export them runs this at login:

```bash
systemctl --user import-environment WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE
```

`on` writes `~/.config/systemd/user/font-schedule.service` and `.timer`, or
`~/Library/LaunchAgents/com.datapointchris.font-schedule.plist`. Each check records its outcome in
`schedule.json`: waiting, away, blocked, applied or failed. A check counts as applied only when the
history holds the row the apply wrote, whatever the apply's exit status. `status` warns when no
check has run for several check intervals.

A scheduled change redraws open Kitty and Ghostty windows, the same as a font applied by hand.

On WSL the timer needs `systemd=true` under `[boot]` in `/etc/wsl.conf`. A systemd unit there
cannot start Windows programs, so presence is read from the WSL terminals rather than from Windows,
and Windows Terminal's `settings.json` is found under `/mnt/c/Users` without asking Windows for the
username. WSL stops an idle distro once its last terminal closes, and the timer stops with it.

## Where it writes — one history file, merged from every machine

```text
$XDG_STATE_HOME/font/  # ~/.local/state/font/ when XDG_STATE_HOME is unset
├── history.jsonl      # the action log, one JSON record per line, merged from every machine
├── sync-state.json    # gist id, and whether sync is on
├── last-sync          # when this machine last synced
├── schedule.json      # the outcome of the last scheduled check
└── terminal-size.json # this machine's default terminal size, for a font never sized here
```

A deleted history file is recreated empty by the next command. A font name recorded under an older
spelling is read under the name the registry uses.

The curated families and their metadata live in the checkout at `data/font-registry.json`: a
description, creator, year, license and URL for each, and a `digit_height` for each family measured.
`scripts/curate-fonts.sh` builds the release archive from each managed family's `archive_file_prefix`,
the start of its upstream font files' names.
Only families marked `managed` appear in `font list`, the `change` and `info` pickers, the rankings
and `font install --check`. `font list` prints them. The `unreject` picker lists every rejected font,
managed or not, because `reject` records whatever font the terminal shows. After adding a family,
install it and run `scripts/measure-digit-heights.py`. It reads the `0` glyph's outline from the file fontconfig
resolves for each family, and leaves a family this machine lacks as it was.

`FONT_ENV=development` moves all of the state above into a gitignored `.dev-data/` inside the
checkout and turns sync off, so working on font never touches real history. To set it for the
checkout through direnv, create a local `.envrc` holding `export FONT_ENV=development` and run
`direnv allow`. Git ignores `.envrc`, so each clone makes its own. `task setup` fills an empty
`.dev-data/` with a realistic fixture,
and `scripts/seed-dev-data.sh` regenerates it. `task test` runs the suite, and every test points
`HOME` at a temporary directory. `task lint` and `task format` check and apply the shell style, and
`task install` links this checkout's `bin/font` onto `PATH` in place of the release.
