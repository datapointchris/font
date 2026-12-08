#!/usr/bin/env bash
# Kitty terminal backend
# Config format: key value (space-separated)

KITTY_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/kitty/fonts"
KITTY_CONFIG_FILE="$KITTY_CONFIG_DIR/current.conf"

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

kitty_set_font() {
  local font="$1"
  local size
  size=$(calibrate_font_size "$font" "$(get_font_chosen_size "$font")")

  mkdir -p "$KITTY_CONFIG_DIR"

  cat >"$KITTY_CONFIG_FILE" <<EOF
font_family ${font}
font_size ${size}
EOF
}

kitty_set_size() {
  local size="$1"
  local font
  font=$(kitty_get_font)
  [[ -z "$font" ]] && font="monospace"

  mkdir -p "$KITTY_CONFIG_DIR"

  cat >"$KITTY_CONFIG_FILE" <<EOF
font_family ${font}
font_size ${size}
EOF

  # Reload kitty config
  pkill -USR1 kitty 2>/dev/null || true
}

kitty_apply() {
  local font="$1"
  kitty_set_font "$font"
  # Reload kitty config
  pkill -USR1 kitty 2>/dev/null || true
}
