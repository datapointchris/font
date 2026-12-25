#!/usr/bin/env bash
# Font sync layer - transparent GitHub Gist synchronization
# Keeps history synced across machines without user intervention

set -euo pipefail

_SYNC_APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# storage.sh resolves FONT_STATE_DIR, the one place the state directory is
# decided. It is guarded, so bin/font sourcing it too is free.
source "$_SYNC_APP_DIR/lib/storage.sh"

# The gist id and whether sync is on. Only init, on and off write it. A push
# runs in the background, so one that wrote here could undo a `font sync off`
# typed while it ran.
FONT_SYNC_STATE_FILE="$FONT_STATE_DIR/sync-state.json"
# When this machine last synced, written by every pull and push.
FONT_SYNC_TIME_FILE="$FONT_STATE_DIR/last-sync"
FONT_GIST_DESCRIPTION="font-preferences"

# The one door to GitHub. Every gh call in font goes through here, so a deadline,
# a retry or a test stub is added once rather than at each call site.
font_gh() {
  font_gh_within 30 "$@"
}

# font_gh with a deadline of its own, for a call that moves a large file. gh
# waits for as long as GitHub holds the connection open. The schedule's check
# waits on gh, so without a deadline it would never end.
#
# --foreground keeps gh in the terminal's process group, so Ctrl-C reaches it.
# macOS has no timeout of its own, and Homebrew may install it as gtimeout.
#
# Args: <seconds> <gh arguments...>
font_gh_within() {
  local seconds="$1" timeout_command status=0
  shift

  if ! timeout_command=$(command -v timeout || command -v gtimeout); then
    echo "Error: timeout not found, and font bounds each call to GitHub with it" >&2
    echo "Install with: brew install coreutils" >&2
    return 1
  fi

  "$timeout_command" --foreground "$seconds" gh "$@" || status=$?
  if [[ "$status" -eq 124 ]]; then
    echo "Error: GitHub did not finish answering gh $1 within $seconds seconds" >&2
  fi
  return "$status"
}

# Check if gh CLI is installed and authenticated. gh's own words follow a
# failure, because a login that is missing and a GitHub that does not answer
# both fail here.
_sync_check_gh() {
  if ! command -v gh &>/dev/null; then
    echo "Error: GitHub CLI (gh) not installed" >&2
    echo "Install with: brew install gh" >&2
    return 1
  fi

  local reason
  if ! reason=$(font_gh auth status 2>&1); then
    echo "Error: gh could not confirm that you are logged in to GitHub" >&2
    echo "$reason" >&2
    return 1
  fi

  return 0
}

# Check if sync is enabled (disabled in dev mode)
is_sync_enabled() {
  _is_dev_mode && return 1
  [[ -f "$FONT_SYNC_STATE_FILE" ]] \
    && jq -e '.enabled == true' "$FONT_SYNC_STATE_FILE" &>/dev/null
}

# Why is_sync_enabled said no, on stderr, for the commands a person types. The
# automatic callers check is_sync_enabled first and stay quiet.
_sync_explain_disabled() {
  if _is_dev_mode; then
    echo "Error: sync is disabled in dev mode" >&2
  elif [[ ! -f "$FONT_SYNC_STATE_FILE" ]]; then
    echo "Error: sync is not set up. Run 'font sync init'." >&2
  else
    echo "Error: sync is off. Run 'font sync on' to resume it." >&2
  fi
}

# Get gist ID from state
_sync_get_gist_id() {
  if [[ -f "$FONT_SYNC_STATE_FILE" ]]; then
    jq -r '.gist_id // empty' "$FONT_SYNC_STATE_FILE"
  fi
}

# Replaces a file whole. The content goes to a temp file beside it, which is then
# renamed into place, so a reader never sees half of it and a failed write
# leaves the old file. A link is followed, because the rename would replace it.
#
# Args: <file> <content>
_sync_replace_file() {
  local file="$1" content="$2" partial
  if [[ -L "$file" ]]; then
    file=$(readlink -f "$file") || return 1
  fi

  partial=$(mktemp "$file.XXXXXX") || return 1
  if ! printf '%s\n' "$content" >"$partial" || ! mv -f "$partial" "$file"; then
    rm -f "$partial"
    return 1
  fi
}

# Saves the gist this machine syncs with, and turns sync on.
_sync_save_gist_id() {
  local state
  state=$(jq -n --arg gist_id "$1" '{gist_id: $gist_id, enabled: true}') || return 1
  _sync_replace_file "$FONT_SYNC_STATE_FILE" "$state"
}

# Turns sync on or off. Fails on a state file that holds no gist id, rather than
# writing back a state no sync can use.
# Args: <true|false>
_sync_set_enabled() {
  local state
  state=$(jq --argjson enabled "$1" 'select(.gist_id) | .enabled = $enabled' "$FONT_SYNC_STATE_FILE") || state=""
  if [[ -z "$state" ]]; then
    echo "Error: no gist id in $FONT_SYNC_STATE_FILE. Run 'font sync init'." >&2
    return 1
  fi
  _sync_replace_file "$FONT_SYNC_STATE_FILE" "$state"
}

_sync_record_time() {
  _sync_replace_file "$FONT_SYNC_TIME_FILE" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

# Prints the sync gist's id, or nothing when the account holds none.
#
# Fails when the gists cannot be listed, because sync_init creates a gist when
# this prints nothing, and a second one would split the history. Every page is
# read, so a gist older than the first page still counts. gh's own error reaches
# stderr as the reason.
_sync_find_gist() {
  local ids
  if ! ids=$(font_gh api --paginate "gists?per_page=100" \
    --jq ".[] | select(.description == \"$FONT_GIST_DESCRIPTION\") | .id"); then
    echo "Error: could not list your gists to look for $FONT_GIST_DESCRIPTION" >&2
    return 1
  fi
  printf '%s\n' "${ids%%$'\n'*}"
}

# The gist holds one file per machine, and a machine writes only its own.
#
# A union merge cannot express a deletion: every machine may assert every row, so
# a row removed here is put back by the next machine to sync from a copy that
# still holds it. One writer per file makes removing a row you wrote an ordinary
# edit, and no other machine has standing to undo it.
_sync_history_filename() {
  echo "history-$(get_machine_id).jsonl"
}

# The whole gist as the API's JSON. One response holds every file's name and
# content, so a sync reads it once and answers each question from it.
#
# Fails when the gist cannot be read, so an unreachable gist is never mistaken
# for one that holds no machine's file yet.
_sync_read_gist() {
  local gist_id="$1"
  local gist

  if ! gist=$(font_gh api "gists/$gist_id"); then
    echo "Error: could not read gist $gist_id. 'font sync status' checks gh." >&2
    return 1
  fi
  printf '%s\n' "$gist"
}

# Every other machine's rows, out of the per-machine files and never the gist's
# "history.jsonl". That name holds every machine's rows merged, so reading it
# would re-assert rows another machine deleted.
#
# The API cuts a large file short and marks it truncated, and its raw_url holds
# the whole of it. Fails when any file cannot be read, because merging without
# it would drop that machine's rows from the local history.
#
# Args: <gist_json> <own_filename>
_sync_peer_records() {
  local gist="$1" own_file="$2"
  local peers raw_urls raw_url

  peers=$(jq -c --arg own "$own_file" '
    [.files[] | select(.filename != $own and (.filename | test("^history-.+\\.jsonl$")))]
  ' <<<"$gist") || return 1
  jq -r '.[] | select(.truncated | not) | .content' <<<"$peers" || return 1
  raw_urls=$(jq -r '.[] | select(.truncated) | .raw_url' <<<"$peers") || return 1

  while IFS= read -r raw_url; do
    [[ -z "$raw_url" ]] && continue
    font_gh api "$raw_url" || return 1
    echo ""
  done <<<"$raw_urls"
}

# This machine's rows, normalized and sorted — what its file in the gist holds.
_sync_own_records() {
  local machine_id="$1"

  get_history_raw | jq -c --arg me "$machine_id" 'select(.machine == $me)'
}

# Create new gist seeded with this machine's file. Fails when the local history
# cannot be read, so the gist never starts empty beside rows that exist.
_sync_create_gist() {
  local tmpdir seed
  tmpdir=$(mktemp -d)
  seed="$tmpdir/$(_sync_history_filename)"

  if ! _sync_own_records "$(get_machine_id)" >"$seed"; then
    rm -rf "$tmpdir"
    echo "Error: could not read $FONT_HISTORY_FILE" >&2
    return 1
  fi
  [[ -s "$seed" ]] || echo "{}" >"$seed"

  local gist_url
  if ! gist_url=$(font_gh gist create "$seed" --desc "$FONT_GIST_DESCRIPTION" 2>"$tmpdir/gh-error"); then
    echo "Error: could not create a gist: $(<"$tmpdir/gh-error")" >&2
    rm -rf "$tmpdir"
    return 1
  fi

  # Extract gist ID from URL
  echo "$gist_url" | grep -oE '[a-f0-9]{32}' | head -1

  rm -rf "$tmpdir"
}

# Every other machine's file as it stands in the gist, plus this machine's own
# rows from the local file.
#
# Taking the remote as authoritative for the others is what lets a deletion made
# on another machine arrive here. Keeping local for this machine is what lets one
# made here survive until the next push.
#
# The machine normalizer runs on both sides. Ownership is decided by .machine, so
# a legacy "macos-laptop" record would otherwise belong to no machine at all.
#
# Fails when either side does not parse. The caller writes the result over the
# local history, so a side read as empty would delete its rows.
#
# Args: <local_file> <machine_id> [remote_content]
_sync_merge_histories() {
  local local_file="$1"
  local machine_id="$2"
  local remote_content="${3:-}"
  local own_rows="" peer_rows=""

  if [[ -f "$local_file" ]]; then
    own_rows=$(jq -s -c --arg me "$machine_id" "
      map($_JQ_NORMALIZE_FONT_NAMES | $_JQ_NORMALIZE_MACHINE) |
      map(select(.machine == \$me)) | .[]
    " "$local_file") || return 1
  fi

  if [[ -n "$remote_content" ]]; then
    peer_rows=$(jq -s -c --arg me "$machine_id" "
      flatten |
      map(select(. != null and . != {} and type == \"object\")) |
      map($_JQ_NORMALIZE_FONT_NAMES | $_JQ_NORMALIZE_MACHINE) |
      map(select(.machine != \$me)) | .[]
    " <<<"$remote_content") || return 1
  fi

  # unique_by survives the split. A machine whose id drifts writes a second
  # file, and both then carry the same rows under one normalized name.
  #
  # Reversed first, because unique_by keeps the first row of each key. Two
  # size-ups can land in one second, and the later one is the size on screen.
  printf '%s\n' "$own_rows" "$peer_rows" \
    | jq -s -c 'reverse | unique_by([.ts, .machine, .font, .action]) | sort_by(.ts) | .[]'
}

# Initialize sync - set up gist and do initial sync
sync_init() {
  if _is_dev_mode; then
    echo "✗ Sync is disabled in dev mode" >&2
    return 1
  fi

  echo "Initializing font sync..."

  if ! _sync_check_gh; then
    return 1
  fi

  # Check for existing gist
  local gist_id
  gist_id=$(_sync_find_gist) || return 1

  if [[ -n "$gist_id" ]]; then
    echo "Found existing gist: $gist_id"

    # Saved before the pull, which reads the gist id from the state file and
    # does nothing while sync is not enabled.
    _sync_save_gist_id "$gist_id"

    echo "Merging with local history..."
    if sync_pull; then
      echo "✓ Merged remote history"
    else
      echo "✗ Could not merge remote history. Sync is on, and the next pull retries." >&2
      return 1
    fi
  else
    echo "Creating new gist..."
    gist_id=$(_sync_create_gist) || return 1

    if [[ -z "$gist_id" ]]; then
      echo "Error: Failed to create gist" >&2
      return 1
    fi

    echo "Created gist: $gist_id"
    _sync_save_gist_id "$gist_id"
    _sync_record_time
  fi

  echo ""
  echo "✓ Sync initialized!"
  echo "  Gist ID: $gist_id"
  echo "  History will sync automatically."
}

# Pull from gist and merge. Fails, leaving the local history as it was, when
# sync is off or any machine's file cannot be read.
sync_pull() {
  if ! is_sync_enabled; then
    _sync_explain_disabled
    return 1
  fi

  local gist_id
  gist_id=$(_sync_get_gist_id)

  if [[ -z "$gist_id" ]]; then
    echo "Error: no gist id in $FONT_SYNC_STATE_FILE. Run 'font sync init'." >&2
    return 1
  fi

  local gist
  gist=$(_sync_read_gist "$gist_id") || return 1
  _sync_merge_gist "$gist_id" "$gist"
}

# Merges a gist already read into the local history.
# Args: <gist_id> <gist_json>
_sync_merge_gist() {
  local gist_id="$1" gist="$2"

  # Every machine's file but this one's. This machine's rows come from local,
  # which is what lets a row written since the last push survive a pull.
  local remote_content
  if ! remote_content=$(_sync_peer_records "$gist" "$(_sync_history_filename)"); then
    echo "Error: could not read every machine's file in gist $gist_id" >&2
    return 1
  fi

  local merged
  if ! merged=$(_sync_merge_histories "$FONT_HISTORY_FILE" "$(get_machine_id)" "$remote_content"); then
    echo "Error: could not merge gist $gist_id into $FONT_HISTORY_FILE" >&2
    return 1
  fi

  # Written only when the merge holds rows, so no failure that leaves it empty
  # can truncate the history.
  if [[ -n "$merged" ]] && ! _sync_replace_file "$FONT_HISTORY_FILE" "$merged"; then
    echo "Error: could not write $FONT_HISTORY_FILE" >&2
    return 1
  fi

  _sync_record_time
}

# Pull, then upload this machine's rows to its own file in the gist. Fails when
# sync is off, the gist cannot be read, or the upload is refused.
sync_push() {
  if ! is_sync_enabled; then
    _sync_explain_disabled
    return 1
  fi

  local gist_id
  gist_id=$(_sync_get_gist_id)

  if [[ -z "$gist_id" ]]; then
    echo "Error: no gist id in $FONT_SYNC_STATE_FILE. Run 'font sync init'." >&2
    return 1
  fi

  if [[ ! -f "$FONT_HISTORY_FILE" ]] || [[ ! -s "$FONT_HISTORY_FILE" ]]; then
    return 0
  fi

  local gist
  gist=$(_sync_read_gist "$gist_id") || return 1
  _sync_merge_gist "$gist_id" "$gist" || return 1

  local own_file tmpdir slice
  own_file=$(_sync_history_filename)
  tmpdir=$(mktemp -d)
  slice="$tmpdir/$own_file"
  _sync_own_records "$(get_machine_id)" >"$slice"

  if [[ ! -s "$slice" ]]; then
    rm -rf "$tmpdir"
    return 0
  fi

  # --filename replaces a file the gist already has; --add is the only way to
  # create one, and it names it after the local file's basename.
  local -a edit_args
  if jq -e --arg own "$own_file" '.files | has($own)' <<<"$gist" >/dev/null; then
    edit_args=(--filename "$own_file" "$slice")
  else
    edit_args=(--add "$slice")
  fi

  local gh_error
  if ! gh_error=$(font_gh gist edit "$gist_id" "${edit_args[@]}" 2>&1 >/dev/null); then
    rm -rf "$tmpdir"
    echo "Error: could not write $own_file to gist $gist_id: $gh_error" >&2
    return 1
  fi
  rm -rf "$tmpdir"

  _sync_record_time
}

# What `font sync status --json` prints, as schemas/sync-status.schema.json
# describes. It reads the state files and reaches no network.
sync_status_json() {
  local development=false initialized=false state='{}' last_sync=null
  _is_dev_mode && development=true
  if [[ -f "$FONT_SYNC_STATE_FILE" ]]; then
    initialized=true
    state=$(cat "$FONT_SYNC_STATE_FILE")
  fi
  [[ -s "$FONT_SYNC_TIME_FILE" ]] && last_sync=$(jq -Rn --arg at "$(<"$FONT_SYNC_TIME_FILE")" '$at')
  jq -n --argjson development "$development" --argjson initialized "$initialized" \
    --argjson state "$state" --argjson last_sync "$last_sync" \
    '{schema_version: 1, initialized: $initialized,
      enabled: ($initialized and ($development | not) and ($state.enabled == true)),
      development: $development, gist_id: ($state.gist_id // null), last_sync: $last_sync}'
}

# Show sync status
sync_status() {
  case "${1:-}" in
    "") ;;
    --json)
      [[ $# -le 1 ]] || refuse_argument "sync status" "$2"
      sync_status_json
      return
      ;;
    *) refuse_argument "sync status" "$1" ;;
  esac

  echo ""
  echo "Font Sync Status"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo ""

  if _is_dev_mode; then
    echo "Status: Disabled (dev mode)"
    echo ""
    echo "Sync is disabled in development mode to prevent"
    echo "test data from polluting production history."
    return
  fi

  if [[ ! -f "$FONT_SYNC_STATE_FILE" ]]; then
    echo "Status: Not initialized"
    echo ""
    echo "Run 'font sync init' to set up sync."
    return
  fi

  local state
  state=$(cat "$FONT_SYNC_STATE_FILE")

  local enabled
  enabled=$(echo "$state" | jq -r '.enabled // false')

  local gist_id
  gist_id=$(echo "$state" | jq -r '.gist_id // "none"')

  local last_sync="none recorded"
  [[ -s "$FONT_SYNC_TIME_FILE" ]] && last_sync=$(<"$FONT_SYNC_TIME_FILE")

  if [[ "$enabled" == "true" ]]; then
    echo "Status: Enabled ✓"
  else
    echo "Status: Disabled"
  fi

  echo "Gist ID: $gist_id"
  echo "Last sync: $last_sync"
  echo ""

  # Check gh status
  local reason
  if reason=$(_sync_check_gh 2>&1); then
    echo "GitHub CLI: Authenticated ✓"
  else
    echo "GitHub CLI: Not ready"
    echo "  ${reason//$'\n'/$'\n'  }"
  fi

  # Show local history stats
  if [[ -f "$FONT_HISTORY_FILE" ]]; then
    local entry_count
    entry_count=$(wc -l <"$FONT_HISTORY_FILE" | xargs)
    echo "Local entries: $entry_count"
  fi
}

# Disable sync
sync_off() {
  if [[ -f "$FONT_SYNC_STATE_FILE" ]]; then
    _sync_set_enabled false || return 1
    echo "✓ Sync disabled"
    echo ""
    echo "Run 'font sync on' to resume it."
  else
    echo "Sync was not initialized."
  fi
}

# Re-enable sync
sync_on() {
  if [[ -f "$FONT_SYNC_STATE_FILE" ]]; then
    _sync_set_enabled true || return 1
    echo "✓ Sync enabled"

    if ! sync_pull || ! sync_push; then
      echo "✗ The first sync failed. Sync stays on, and the next action retries." >&2
      return 1
    fi
  else
    echo "Sync was not initialized."
    echo "Run 'font sync init' first."
  fi
}

# Auto-sync wrapper for commands that modify history, called after log_action.
# The push runs in the background, so its result is never known here and the
# line says it started rather than that it succeeded.
sync_after_action() {
  if is_sync_enabled; then
    echo "Syncing to GitHub Gist in the background"
    sync_push &>/dev/null &
    disown 2>/dev/null || true
  fi
}

# Auto-sync wrapper for the pickers, called before they read history. A failed
# pull leaves the local history as it was, and the picker opens on that.
sync_before_read() {
  if is_sync_enabled; then
    if sync_pull &>/dev/null; then
      echo "✓ Synced via GitHub Gist"
    else
      echo "✗ Could not sync with GitHub Gist; showing local history" >&2
    fi
  fi
}
