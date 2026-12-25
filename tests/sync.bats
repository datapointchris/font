#!/usr/bin/env bats
# The merge rule, which is the whole reason the gist holds one file per machine.
#
# A union merge cannot express a deletion. Every machine may assert every row, so
# a row removed on one machine is restored by the next machine to sync from a
# copy that still holds it. One writer per file makes a removal an ordinary edit.
#
# Nothing here reaches the network: _sync_merge_histories takes the remote files'
# contents as a string, which is exactly what a sync assembles from them.

load "$HOME/.local/lib/bats-support/load.bash"
load "$HOME/.local/lib/bats-assert/load.bash"

setup() {
  load "$BATS_TEST_DIRNAME/helpers.bash"
  isolate_font_state
  source_font_libs
}

record() {
  local ts="$1" machine="$2" font="$3" action="$4"
  printf '{"ts":"%s","machine":"%s","terminal":"ghostty","font":"%s","action":"%s"}' \
    "$ts" "$machine" "$font" "$action"
}

@test "a row this machine deleted stays deleted when another machine still has it" {
  # The failure the split exists to prevent. Under a union merge the peer's copy
  # re-asserts the row on every sync, forever.
  add_history_record "2025-01-01T00:00:00Z" "Fira Code" apply "" archlinux

  local peer
  peer="$(record 2025-01-02T00:00:00Z laptop "Iosevka" apply)
$(record 2025-01-03T00:00:00Z laptop "Fira Code" reject)"

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux "$peer"
  assert_success
  assert_equal "${#lines[@]}" 3

  : >"$FONT_HISTORY_FILE"
  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux "$peer"
  assert_success
  assert_equal "${#lines[@]}" 2
  refute_output --partial '"font":"Fira Code","action":"apply"'
}

@test "a row another machine deleted disappears from here too" {
  add_history_record "2025-01-01T00:00:00Z" "Fira Code" apply "" archlinux
  add_history_record "2025-01-02T00:00:00Z" "Iosevka" apply "" laptop

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux "$(record 2025-01-05T00:00:00Z laptop "Monaspice Ne Nerd Font" apply)"
  assert_success
  assert_equal "${#lines[@]}" 2
  refute_output --partial '"font":"Iosevka"'
  assert_output --partial '"font":"Monaspice Ne Nerd Font"'
}

@test "this machine's own rows come from local, never from its remote file" {
  # sync_pull skips this machine's own file for exactly this reason. A row
  # written since the last push lives only in the local file.
  add_history_record "2025-01-09T00:00:00Z" "Fira Code" apply "" archlinux

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux ""
  assert_success
  assert_equal "${#lines[@]}" 1
  assert_output --partial '"font":"Fira Code"'
}

@test "a row in a peer's file claiming this machine is ignored" {
  : >"$FONT_HISTORY_FILE"

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux "$(record 2025-01-02T00:00:00Z archlinux "Fira Code" reject)"
  assert_success
  assert_output ""
}

@test "the merge normalizes the machine before deciding whose row it is" {
  # A legacy record spells its machine "macos-Laptop". Without normalization it
  # belongs to no machine and vanishes from every file.
  add_history_record "2025-01-01T00:00:00Z" "Fira Code" apply "" "macos-Laptop"

  run _sync_merge_histories "$FONT_HISTORY_FILE" laptop ""
  assert_success
  assert_equal "${#lines[@]}" 1
  assert_output --partial '"machine":"laptop"'
}

@test "the merge normalizes font names on both sides" {
  add_history_record "2025-01-01T00:00:00Z" "RobotoMono Nerd Font" apply "" archlinux

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux ""
  assert_success
  assert_output --partial '"font":"Roboto Mono Nerd Font"'
}

@test "the merged output is sorted by timestamp and free of duplicates" {
  add_history_record "2025-01-05T00:00:00Z" "Fira Code" apply "" archlinux

  local peer
  peer="$(record 2025-01-01T00:00:00Z laptop "Iosevka" apply)
$(record 2025-01-01T00:00:00Z laptop "Iosevka" apply)"

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux "$peer"
  assert_success
  assert_equal "${#lines[@]}" 2
  assert_line --index 0 --partial '2025-01-01'
  assert_line --index 1 --partial '2025-01-05'
}

@test "a local history that does not parse fails the merge rather than losing its rows" {
  add_history_record "2025-01-01T00:00:00Z" "Fira Code" apply "" archlinux
  printf '{"ts":"2025-01-02T' >>"$FONT_HISTORY_FILE"

  run _sync_merge_histories "$FONT_HISTORY_FILE" archlinux "$(record 2025-01-03T00:00:00Z laptop "Iosevka" apply)"
  assert_failure
}

@test "a pull reads each peer's file whole, and never the merged history.jsonl" {
  # history.jsonl holds every machine's rows merged. The API cuts a large file
  # short, so desktop's content here is half a row and its raw_url is the file.
  font_gh() { [[ "$*" == "api https://raw/desktop" ]] && echo '{"from":"desktop"}'; }

  run _sync_peer_records '{"files": {
    "history.jsonl": {"filename": "history.jsonl", "content": "{\"from\":\"merged\"}"},
    "history-archlinux.jsonl": {"filename": "history-archlinux.jsonl", "content": "{\"from\":\"own\"}"},
    "history-desktop.jsonl": {"filename": "history-desktop.jsonl", "truncated": true,
      "raw_url": "https://raw/desktop", "content": "{\"from\":"},
    "history-laptop.jsonl": {"filename": "history-laptop.jsonl", "truncated": false,
      "content": "{\"from\":\"laptop\"}"}
  }}' history-archlinux.jsonl
  assert_success
  assert_output '{"from":"laptop"}
{"from":"desktop"}'
}

@test "a host named Linux-Box finds the rows it wrote among its own when it pushes" {
  # The normalizer reads linux-box as the legacy platform-Host form and files
  # its rows under "box". An id compared raw would match none of them, and the
  # push would drop every row this machine wrote.
  uname() { echo Linux-Box; }
  log_action apply "Fira Code Nerd Font"

  run _sync_own_records "$(get_machine_id)"
  assert_success
  assert_equal "${#lines[@]}" 1
}

@test "_sync_own_records emits only this machine's rows, sorted" {
  add_history_record "2025-01-03T00:00:00Z" "Fira Code" apply "" archlinux
  add_history_record "2025-01-01T00:00:00Z" "Iosevka" apply "" laptop
  add_history_record "2025-01-02T00:00:00Z" "Monaspice Ne Nerd Font" apply "" archlinux

  run _sync_own_records archlinux
  assert_success
  assert_equal "${#lines[@]}" 2
  assert_line --index 0 --partial '"font":"Monaspice Ne Nerd Font"'
  assert_line --index 1 --partial '"font":"Fira Code"'
}

# storage.sh decides the directory when it is sourced, so this sources it again
# with its guard cleared. `run` calls it in a subshell, so nothing leaks out.
state_paths_under() {
  unset _FONT_STORAGE_SOURCED
  export XDG_STATE_HOME="$1"
  source "$FONT_ROOT/lib/sync.sh"
  printf '%s\n' "$FONT_HISTORY_FILE" "$FONT_SYNC_STATE_FILE"
}

@test "the history and sync state live under XDG_STATE_HOME" {
  local state_home="$BATS_TEST_TMPDIR/elsewhere-state"
  run state_paths_under "$state_home"
  assert_success
  assert_line --index 0 "$state_home/font/history.jsonl"
  assert_line --index 1 "$state_home/font/sync-state.json"
}

@test "sync status --json reads the state file, and reads uninitialized without one" {
  source "$FONT_ROOT/lib/sync.sh"
  run sync_status --json
  assert_success
  assert_equal "$(jq -c '[.initialized, .enabled, .gist_id]' <<<"$output")" '[false,false,null]'

  mkdir -p "$(dirname "$FONT_SYNC_STATE_FILE")"
  printf '{"enabled": true, "gist_id": "fixture"}\n' >"$FONT_SYNC_STATE_FILE"
  run sync_status --json
  assert_equal "$(jq -c '[.initialized, .enabled, .gist_id]' <<<"$output")" '[true,true,"fixture"]'
  jq -e --slurpfile schema "$FONT_ROOT/schemas/sync-status.schema.json" \
    '(keys | sort) == ($schema[0].required | sort)' <<<"$output" >/dev/null \
    || fail "printed keys differ from the schema's required keys: $output"
}
