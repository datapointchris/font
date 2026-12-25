#!/usr/bin/env bats
# `font install --check --json`, which a machine's setup reads to decide
# whether to run `font install`.

load "$HOME/.local/lib/bats-support/load.bash"
load "$HOME/.local/lib/bats-assert/load.bash"

bats_require_minimum_version 1.5.0

setup() {
  load "$BATS_TEST_DIRNAME/helpers.bash"
  isolate_font_state
  source_font_libs
  use_fixture_font_registry "Absent Mono" "Elsewhere Mono"
}

@test "install --check --json counts each curated family no file or fontconfig holds" {
  run "$FONT_ROOT/bin/font" install --check --json
  assert_success
  assert_equal "$(jq -c '[.missing, [.fonts[].family]]' <<<"$output")" '[2,["Absent Mono","Elsewhere Mono"]]'
  jq -e --slurpfile schema "$FONT_ROOT/schemas/install-check.schema.json" \
    '(keys | sort) == ($schema[0].required | sort)' <<<"$output" >/dev/null \
    || fail "printed keys differ from the schema's required keys: $output"

  run "$FONT_ROOT/bin/font" install --check --yaml
  assert_failure 2
}
