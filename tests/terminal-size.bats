#!/usr/bin/env bats
# size-up and size-down move the size of the font on screen, and each font draws
# its own size, or the machine's default, scaled to its digit height. Reading a
# scaled size back as the choice would compound it on every apply.

load "$HOME/.local/lib/bats-support/load.bash"
load "$HOME/.local/lib/bats-assert/load.bash"

setup() {
  load "$BATS_TEST_DIRNAME/helpers.bash"
  isolate_font_state
  # The font on screen is the one Ghostty's sandbox file names.
  export GHOSTTY_RESOURCES_DIR="$BATS_TEST_TMPDIR"
  export FONT_REGISTRY_FILE="$BATS_TEST_TMPDIR/font-registry.json"
  jq -n '{
    "Half Height": {managed: true, digit_height: 0.37},
    "Reference Height": {managed: true, digit_height: 0.74}
  }' >"$FONT_REGISTRY_FILE"
  source_font_libs
}

# Apply and size-up reload every running Ghostty and kitty, which here would be
# the developer's own. ghostty_reload asks pgrep first.
pgrep() { return 1; }
pkill() { :; }

ghostty_written_size() {
  font_trim "$(grep '^font-size' "$GHOSTTY_CONFIG_FILE" | cut -d= -f2)"
}

@test "the first run keeps the size each terminal's own config states, and records it as the default" {
  rm "$GHOSTTY_CONFIG_FILE" "$KITTY_CONFIG_FILE"
  printf 'font-size = 9\nfont-size = 13.5\n# font-size = 20\n' >"$XDG_CONFIG_HOME/ghostty/config"
  printf 'font_size 11\ninclude fonts/current.conf\n' >"$XDG_CONFIG_HOME/kitty/kitty.conf"

  init_terminal_configs
  assert_equal "$(kitty_get_size)" 11
  assert_equal "$(get_terminal_base_size)" 13.5
}

@test "a size-up stays with the font on screen, and other fonts keep the default" {
  ghostty_set_font "Half Height"
  assert_equal "$(ghostty_written_size)" 34

  run change_font_size 1
  assert_success
  assert_equal "$(get_font_own_size "Half Height")" 18
  assert_equal "$(ghostty_written_size)" 36

  ghostty_set_font "Reference Height"
  assert_equal "$(ghostty_written_size)" 17
  ghostty_set_font "Half Height"
  assert_equal "$(ghostty_written_size)" 36
}
