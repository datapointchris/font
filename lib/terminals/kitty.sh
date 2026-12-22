#!/usr/bin/env bash
# Kitty terminal backend
# Config format: key value (space-separated)

KITTY_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/kitty/fonts"
KITTY_CONFIG_FILE="$KITTY_CONFIG_DIR/current.conf"
# The user's own config, which font reads and never writes.
KITTY_USER_CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/kitty/kitty.conf"

kitty_get_font() {
  if [[ -f "$KITTY_CONFIG_FILE" ]]; then
    font_trim "$(grep "^font_family" "$KITTY_CONFIG_FILE" 2>/dev/null | sed 's/^font_family //')"
  else
    echo ""
  fi
}

kitty_get_size() {
  if [[ -f "$KITTY_CONFIG_FILE" ]]; then
    font_trim "$(grep "^font_size" "$KITTY_CONFIG_FILE" 2>/dev/null | sed 's/^font_size //')"
  else
    echo ""
  fi
}

# The one writer of the file. Setting the font, setting the size and the
# first-run default all go through it.
kitty_write_config() {
  local font="$1"
  local size="$2"

  mkdir -p "$KITTY_CONFIG_DIR"

  cat >"$KITTY_CONFIG_FILE" <<EOF
font_family ${font}
font_size ${size}
EOF
}

# Kitty is configured on every platform it runs on.
kitty_available() {
  return 0
}

# The size the user's own kitty.conf states, or 17. Kitty keeps the last of several.
kitty_user_size() {
  local size=""
  if [[ -f "$KITTY_USER_CONFIG_FILE" ]]; then
    size=$(sed -nE 's/^[[:space:]]*font_size[[:space:]]+([0-9]+(\.[0-9]+)?)[[:space:]]*$/\1/p' \
      "$KITTY_USER_CONFIG_FILE" | tail -1) || true
  fi
  printf '%s' "${size:-17}"
}

# A file to read on first run, before any font has been applied. It keeps the
# user's own size, because the config's include line puts this file in effect.
kitty_init() {
  [[ -f "$KITTY_CONFIG_FILE" ]] || kitty_write_config "monospace" "$(kitty_user_size)"
}

kitty_set_font() {
  local font="$1"
  kitty_write_config "$font" "$(calibrate_font_size "$font" "$(get_font_chosen_size "$font")")"
}

kitty_set_size() {
  local size="$1"
  local font
  font=$(kitty_get_font)
  [[ -z "$font" ]] && font="monospace"

  kitty_write_config "$font" "$size"

  # Reload kitty config
  pkill -USR1 kitty 2>/dev/null || true
}

kitty_apply() {
  local font="$1"
  kitty_set_font "$font"
  # Reload kitty config
  pkill -USR1 kitty 2>/dev/null || true
}
