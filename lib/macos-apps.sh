#!/usr/bin/env bash
# macOS application backends (SketchyBar)
# Each writes a file the app's own config sources, so a config kept under
# version control is never edited.

# SketchyBar: sketchybarrc and its plugins source fonts/current.sh, and scale
# the sizes they state by FONT_DIGIT_SCALE, as hyprlock's labels do.
SKETCHYBAR_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/sketchybar"
SKETCHYBAR_FONTS_DIR="$SKETCHYBAR_CONFIG_DIR/fonts"
SKETCHYBAR_FONTS_FILE="$SKETCHYBAR_FONTS_DIR/current.sh"

sketchybar_set_font() {
  local font="$1"
  local scale
  scale=$(font_digit_scale "$font")

  mkdir -p "$SKETCHYBAR_FONTS_DIR"

  cat >"$SKETCHYBAR_FONTS_FILE" <<EOF
# Font configuration - managed by font tool
export FONT_FAMILY="${font}"
export FONT_DIGIT_SCALE=${scale}
EOF

  # sketchybarrc reads the font only as it runs, so the bar runs it again.
  if pgrep -x sketchybar &>/dev/null; then
    sketchybar --reload
  fi
}

# Apply font to all macOS apps
macos_apply_font() {
  local font="$1"
  local applied=()

  if [[ -d "$SKETCHYBAR_CONFIG_DIR" ]]; then
    sketchybar_set_font "$font" && applied+=("sketchybar")
  fi

  if [[ ${#applied[@]} -gt 0 ]]; then
    echo "${applied[*]}"
    return 0
  fi
  return 1
}
