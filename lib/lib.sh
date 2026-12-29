#!/usr/bin/env bash
# The registry listing, the weighted draw, the duration formats and the per-font
# page that `font current`, `font info` and the pickers render.

set -euo pipefail

# terminal.sh sources this for font_trim, and bin/font sources both, so the guard
# stops the assignments below running twice.
[[ -n "${_FONT_LIB_SOURCED:-}" ]] && return 0
_FONT_LIB_SOURCED=1

# Directories and files
FONT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
FONT_APP_DIR="$(cd "$FONT_LIB_DIR/.." && pwd)"

# Strip leading and trailing whitespace from a value read out of a config file.
#
# Never `| xargs` for this. With no command xargs runs `echo`, so a value
# starting with a dash is read as echo's own flags: a ghostty font-family of
# "--help" comes back as "Usage: echo [SHORT-OPTION]... [STRING]...", and the
# rating verbs would record that string as a font name. xargs also strips quotes
# and backslashes and fails outright on an unmatched quote, so a font file path
# containing one takes the lookup down.
font_trim() {
  local value="$*"
  value="${value#"${value%%[![:space:]]*}"}"
  printf '%s' "${value%"${value##*[![:space:]]}"}"
}

# ==============================================================================
# CORE FUNCTIONS - Each can be tested independently
# ==============================================================================

# An exported value wins, which is how a test points font discovery at a fixture
# registry rather than at the curated one. Nothing in the tool sets it.
FONT_REGISTRY_FILE="${FONT_REGISTRY_FILE:-$FONT_APP_DIR/data/font-registry.json}"

# List managed fonts from the registry
# Returns: One font family name per line (only managed: true entries)
list_fonts() {
  jq -r 'to_entries[] | select(.value.managed == true) | .key' "$FONT_REGISTRY_FILE" | sort
}

# One side of the rejection line, read out of the registry. $1 is "rejected" for
# the fonts whose last reject/unreject is a reject, "active" for the rest.
#
# Both halves come from the registry, so `font list --status active` and
# `--status rejected` partition `--status all`. A rejection filed against a font
# outside the registry falls in neither half, because `font list` lists curated
# families and that font is not one.
_list_fonts_by_rejection() {
  local want="$1"

  local rejected
  rejected=$(get_rejected_font_ids)

  declare -A rejected_map
  local font
  while IFS= read -r font; do
    [[ -n "$font" ]] && rejected_map["$font"]=1
  done <<<"$rejected"

  local state
  while IFS= read -r font; do
    state="active"
    [[ -n "${rejected_map[$font]:-}" ]] && state="rejected"
    if [[ "$state" == "$want" ]]; then
      echo "$font"
    fi
  done < <(list_fonts)
}

# The set `font random` draws from. `font reject` promises a font is out of
# rotation, and rejection lives in the history rather than in the registry, so a
# listing taken from the registry alone still offers every rejected font.
list_fonts_active() {
  _list_fonts_by_rejection active
}

# The complement, and what `font list --status rejected` prints.
list_fonts_rejected() {
  _list_fonts_by_rejection rejected
}

# ==============================================================================
# UTILITY FUNCTIONS
# ==============================================================================

# Reads "<name>\t<weight>" lines on stdin and prints one name, chosen with
# probability proportional to its weight. Returns 1 on empty input.
#
# One awk over the whole list, seeded from $RANDOM. awk's bare srand() takes the
# clock in whole seconds, so two picks inside the same second return the same
# name — which a rotation driven by a keybinding hits routinely.
weighted_random_choice() {
  awk -F'\t' -v seed="${RANDOM}$$" '
    {
      name[NR] = $1
      weight[NR] = $2 + 0
      total += weight[NR]
    }
    END {
      if (NR == 0 || total <= 0) exit 1
      srand(seed)
      target = rand() * total
      for (i = 1; i <= NR; i++) {
        cumulative += weight[i]
        if (target <= cumulative) {
          print name[i]
          exit 0
        }
      }
      print name[NR]
    }
  '
}

# Format a duration in seconds as a compact human string (e.g. "2h 15m", "3d").
# Lives here (not bin/font) so fzf preview subshells, which source only the
# libs, can render usage times too.
format_duration() {
  local seconds="$1"

  if [[ "$seconds" -lt 60 ]]; then
    echo "${seconds}s"
  elif [[ "$seconds" -lt 3600 ]]; then
    echo "$((seconds / 60))m"
  elif [[ "$seconds" -lt 86400 ]]; then
    local hours=$((seconds / 3600))
    local mins=$(((seconds % 3600) / 60))
    if [[ "$mins" -gt 0 ]]; then
      echo "${hours}h ${mins}m"
    else
      echo "${hours}h"
    fi
  else
    local days=$((seconds / 86400))
    local hours=$(((seconds % 86400) / 3600))
    if [[ "$hours" -gt 0 ]]; then
      echo "${days}d ${hours}h"
    else
      echo "${days}d"
    fi
  fi
}

# Format an elapsed number of seconds as a coarse "ago" string for recency.
format_relative() {
  local seconds="$1"

  if [[ "$seconds" -lt 3600 ]]; then
    echo "just now"
  elif [[ "$seconds" -lt 86400 ]]; then
    echo "$((seconds / 3600))h ago"
  else
    echo "$((seconds / 86400))d ago"
  fi
}

# Render a trailing-12-month usage sparkline from a {YYYY-MM: seconds} map.
# Prints nothing when the map has no usage. $2 is an optional line prefix.
_render_sparkline() {
  local map="$1"
  local prefix="${2:-usage }"
  local months=12

  # The YYYY-MM keys come from a count of whole months, so no day of the month
  # can skip one, and BSD and GNU date need no separate arithmetic.
  local year month month_count i key keys=""
  IFS=- read -r year month < <(date +%Y-%m)
  month_count=$((year * 12 + 10#$month - 1))
  for ((i = month_count - months + 1; i <= month_count; i++)); do
    printf -v key '%04d-%02d' $((i / 12)) $((i % 12 + 1))
    keys+=" $key"
  done

  local -a values
  read -r -a values < <(jq -r --arg keys "${keys# }" \
    '[.[$keys | split(" ")[]] | . // 0] | join(" ")' <<<"$map")

  local max=0 total=0 v
  for v in "${values[@]}"; do
    [[ "$v" -gt "$max" ]] && max=$v
    total=$((total + v))
  done
  [[ "$total" -le 0 ]] && return 0

  local ramp=("▁" "▂" "▃" "▄" "▅" "▆" "▇" "█")
  local spark=""
  for v in "${values[@]}"; do
    if [[ "$v" -le 0 ]]; then
      spark+="▁"
    else
      local idx=$((v * 7 / max))
      spark+="${ramp[$idx]}"
    fi
  done
  printf "%s%s (12mo)\n" "$prefix" "$spark"
}

# ==============================================================================
# FONT INFO DISPLAY
# ==============================================================================

# Get font information from registry
# Args: $1 - font name
# Returns: JSON object with font info
get_font_info() {
  local font="$1"
  jq -r --arg font "$font" '.[$font] // {}' "$FONT_REGISTRY_FILE"
}

# An app's config states its size for a font whose digits are this many ems tall.
FONT_REFERENCE_DIGIT_HEIGHT=0.74

# The factor that draws this font's digits as tall as the reference's. 1 for a
# font with no digit_height in the registry.
# Args: $1 - font name
# Returns: the factor, to three decimals
font_digit_scale() {
  local font="$1"
  jq -r --arg font "$font" --argjson ref "$FONT_REFERENCE_DIGIT_HEIGHT" \
    '$ref / (.[$font].digit_height // $ref) * 1000 | round / 1000' "$FONT_REGISTRY_FILE"
}

# Scale a size stated for the reference digit height to this font.
# Args: $1 - font name, $2 - size
# Returns: the scaled size, to one decimal
calibrate_font_size() {
  local font="$1" size="$2"
  jq -n --argjson size "$size" --argjson scale "$(font_digit_scale "$font")" \
    '$size * $scale * 10 | round / 10'
}

# Render the "About" block (registry metadata). Shown first: it's the identity
# of the font, independent of usage.
_render_font_about() {
  local font="$1" format="$2"

  local font_info
  font_info=$(get_font_info "$font")
  [[ -z "$font_info" || "$font_info" == "{}" ]] && return 0

  local description known_for creator year url
  IFS=$'\x1f' read -r description known_for creator year url < <(
    jq -r '[.description, .known_for, .creator, .year, .url] | join("\u001f")' <<<"$font_info"
  )

  [[ -z "$description" ]] && return 0

  # Inside a picker the block is drawn in fzf's preview pane, which is narrower
  # than the terminal, and fzf reports its width as FZF_PREVIEW_COLUMNS.
  local width="${FZF_PREVIEW_COLUMNS:-}"
  if [[ ! "$width" =~ ^[0-9]+$ ]] && type -t get_terminal_cols &>/dev/null; then
    width=$(get_terminal_cols)
  fi
  [[ "$width" =~ ^[0-9]+$ && "$width" -gt 0 ]] || width=80

  # fold -s breaks after the space, so each broken line keeps it at its end.
  fold -s -w "$width" <<<"$description" | sed 's/[[:space:]]*$//'

  if [[ "$format" == "full" ]]; then
    [[ -n "$known_for" ]] && echo "  Known for: $known_for"
    [[ -n "$creator" ]] && echo "  Creator: $creator"
    [[ -n "$year" ]] && echo "  Year: $year"
    [[ -n "$url" ]] && echo "  URL: $url"
  else
    [[ -n "$known_for" ]] && echo "Known for: $known_for"
    [[ -n "$creator" ]] && echo "Creator: $creator ($year)"
  fi
}

# Render this font's action history, oldest to newest.
# Args: $1 font, $2 limit (0 = all; N = most recent N entries).
_render_font_history() {
  local font="$1" limit="$2"

  type -t get_history &>/dev/null || return 0

  local total
  total=$(get_history | jq --arg font "$font" '[.[] | select(.font == $font)] | length')
  [[ "$total" -eq 0 ]] && return 0

  local label="History"
  if [[ "$limit" -gt 0 && "$total" -gt "$limit" ]]; then
    label="Recent (last $limit of $total)"
  fi

  echo ""
  echo "$label"
  get_history | jq -r --arg font "$font" --argjson limit "$limit" "$_JQ_LOCAL_TIME_DEFS"'
    ( map(select(.font == $font)) | sort_by(.ts) ) as $all |
    ( if $limit > 0 then $all[-$limit:] else $all end ) |
    .[] |
    .action as $act |
    (.ts | local_clock? // .) as $date |
    .message as $msg |
    if $act == "apply" then (if .trigger == "schedule" then "  \($date)  applied by the schedule" else "  \($date)  applied" end)
    elif $act == "like" then (if $msg then "  \($date)  liked: \($msg)" else "  \($date)  liked" end)
    elif $act == "dislike" then (if $msg then "  \($date)  disliked: \($msg)" else "  \($date)  disliked" end)
    elif $act == "note" then "  \($date)  note: \($msg)"
    elif $act == "reject" then "  \($date)  rejected: \($msg)"
    elif $act == "unreject" then "  \($date)  unrejected"
    else "  \($date)  \($act)"
    end
  ' 2>/dev/null
}

# Render the stats footer. Shown last: the numbers read better as a summary
# after the description and history have set context.
#
# One jq reads each object's fields, joined on the ASCII unit separator. read
# folds a run of tabs into one, so an empty field would shift those after it.
_render_font_stat_footer() {
  local font="$1" format="$2"

  type -t get_font_stats &>/dev/null || return 0

  local stats
  stats=$(get_font_stats "$font" 2>/dev/null)
  [[ -z "$stats" || "$stats" == "null" ]] && return 0

  local score likes dislikes notes applies platforms machines
  IFS=$'\x1f' read -r score likes dislikes notes applies platforms machines < <(
    jq -r '[.score, .likes, .dislikes, .notes, .applies,
      (.platforms | join(", ")), (.machines | join(", "))] | join("\u001f")' <<<"$stats"
  )

  # Usage detail: seconds, sessions, average session, recency.
  local usage_seconds sessions avg_seconds seconds_since
  usage_seconds=0
  sessions=0
  avg_seconds=0
  seconds_since=""
  if type -t get_font_usage_stats &>/dev/null; then
    local usage_stats
    usage_stats=$(get_font_usage_stats "$font" 2>/dev/null)
    if [[ -n "$usage_stats" ]]; then
      IFS=$'\x1f' read -r usage_seconds sessions avg_seconds seconds_since < <(
        jq -r '[.usage_seconds, .sessions, .avg_seconds, .seconds_since] | join("\u001f")' <<<"$usage_stats"
      )
    fi
  fi

  local usage_time="not used"
  [[ "$usage_seconds" -gt 0 ]] && usage_time=$(format_duration "$usage_seconds")
  local recency=""
  [[ -n "$seconds_since" ]] && recency=$(format_relative "$seconds_since")

  # Rank positions among registry-managed fonts (likes list and hours list).
  local likes_pos="" hours_pos="" rank_total=""
  if type -t get_font_rank_positions &>/dev/null; then
    local positions
    positions=$(get_font_rank_positions "$font" 2>/dev/null)
    if [[ -n "$positions" ]]; then
      IFS=$'\x1f' read -r likes_pos hours_pos rank_total < <(
        jq -r '[.likes_pos, .hours_pos, .total] | join("\u001f")' <<<"$positions"
      )
    fi
  fi

  # Most-used context (machine / terminal / size).
  local ctx_machine="" ctx_terminal="" ctx_size=""
  if type -t get_font_context_mode &>/dev/null; then
    local ctx_mode
    ctx_mode=$(get_font_context_mode "$font" 2>/dev/null)
    if [[ -n "$ctx_mode" ]]; then
      IFS=$'\x1f' read -r ctx_machine ctx_terminal ctx_size < <(
        jq -r '[.machine, .terminal, .size] | join("\u001f")' <<<"$ctx_mode"
      )
    fi
  fi

  # Trailing-12-month usage map for the sparkline.
  local monthly_map="{}"
  if type -t get_font_monthly_usage_map &>/dev/null; then
    monthly_map=$(get_font_monthly_usage_map "$font" 2>/dev/null)
    [[ -z "$monthly_map" ]] && monthly_map="{}"
  fi

  echo ""
  if [[ "$format" == "full" ]]; then
    echo "Stats:"
    printf "  Score: %+d (%d likes, %d dislikes)\n" "$score" "$likes" "$dislikes"
    printf "  Usage time: %s\n" "$usage_time"
    if [[ "$sessions" -gt 0 ]]; then
      printf "  Sessions: %d (avg %s)\n" "$sessions" "$(format_duration "$avg_seconds")"
    fi
    [[ -n "$recency" ]] && printf "  Last used: %s\n" "$recency"
    _render_rank_line "  Rank: " "$likes_pos" "$hours_pos" "$rank_total"
    _render_sparkline "$monthly_map" "  Usage trend: "
    printf "  Notes: %d\n" "$notes"
    printf "  Times applied: %d\n" "$applies"
    printf "  Platforms: %s\n" "$platforms"
    printf "  Machines: %s\n" "$machines"

    if type -t get_last_terminal_context &>/dev/null; then
      local ctx
      ctx=$(get_last_terminal_context "$font" 2>/dev/null)
      if [[ -n "$ctx" && "$ctx" != "{}" && "$ctx" != "null" ]]; then
        local terminal in_tmux cols rows resolution font_size
        IFS=$'\x1f' read -r terminal in_tmux cols rows resolution font_size < <(
          jq -r '[.terminal, .in_tmux, .cols, .rows, .resolution, .font_size]
            | map(. // "unknown") | join("\u001f")' <<<"$ctx"
        )

        echo ""
        echo "Last Session:"
        printf "  Terminal: %s\n" "$terminal"
        [[ "$cols" != "null" && "$cols" != "unknown" ]] && printf "  Size: %sx%s (cols x rows)\n" "$cols" "$rows"
        [[ "$font_size" != "null" && "$font_size" != "unknown" ]] && printf "  Font size: %s\n" "$font_size"
        [[ "$resolution" != "null" && "$resolution" != "unknown" ]] && printf "  Resolution: %s\n" "$resolution"
        [[ "$in_tmux" != "null" ]] && printf "  In tmux: %s\n" "$in_tmux"
      fi
    fi
  else
    printf "%+d · %d↑ %d↓" "$score" "$likes" "$dislikes"
    [[ "$usage_seconds" -gt 0 ]] && printf " · %s used" "$usage_time"
    echo ""

    printf "%d× applied" "$applies"
    [[ "$sessions" -gt 0 ]] && printf " · %d sessions · avg %s" "$sessions" "$(format_duration "$avg_seconds")"
    [[ -n "$recency" ]] && printf " · %s" "$recency"
    echo ""

    _render_rank_line "rank: " "$likes_pos" "$hours_pos" "$rank_total"
    _render_context_line "$ctx_machine" "$ctx_terminal" "$ctx_size"
    _render_sparkline "$monthly_map"
  fi
}

# Print a rank line like "<prefix>likes #2 · hours #5 of 11", only if at least
# one position is known. $prefix is the complete label (e.g. "rank: ", "  Rank: ").
_render_rank_line() {
  local prefix="$1" likes_pos="$2" hours_pos="$3" total="$4"
  [[ -z "$likes_pos" && -z "$hours_pos" ]] && return 0

  local line=""
  [[ -n "$likes_pos" ]] && line="likes #${likes_pos}"
  if [[ -n "$hours_pos" ]]; then
    [[ -n "$line" ]] && line="$line · "
    line="${line}hours #${hours_pos}"
  fi
  [[ -n "$total" ]] && line="$line of $total"
  printf "%s%s\n" "$prefix" "$line"
}

# Print a "mostly <machine> / <terminal> @ <size>px" context line, only if at
# least one field is known.
_render_context_line() {
  local machine="$1" terminal="$2" size="$3"
  [[ -z "$machine" && -z "$terminal" && -z "$size" ]] && return 0

  local ctx=""
  if [[ -n "$machine" && -n "$terminal" ]]; then
    ctx="$machine / $terminal"
  else
    ctx="${machine}${terminal}"
  fi
  [[ -n "$size" ]] && ctx="$ctx @ ${size}px"
  printf "mostly %s\n" "$ctx"
}

# Display font details. Order: description (About) -> history (line-capped in
# the compact picker) -> stats footer.
# Args: $1 - font name
#       $2 - format ("full" for 'font current'/'font info', "compact" for the change picker)
display_font_details() {
  local font="$1"
  local format="${2:-full}"

  # Source storage.sh if needed (when invoked from the fzf preview subshell)
  if ! type -t get_font_stats &>/dev/null; then
    source "$FONT_APP_DIR/lib/storage.sh" 2>/dev/null || true
  fi

  local history_limit=0
  if [[ "$format" == "full" ]]; then
    echo ""
    echo "$font"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
  else
    echo "━━━ $font ━━━"
    history_limit=6
  fi

  _render_font_about "$font" "$format"
  _render_font_history "$font" "$history_limit"
  _render_font_stat_footer "$font" "$format"

  if [[ "$format" == "full" ]]; then
    echo ""
  else
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  fi
}
