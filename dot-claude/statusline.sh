#!/usr/bin/env bash
# Claude Code status line: model, context use, and plan limits.
# Reads the status line JSON on stdin. See https://code.claude.com/docs/en/statusline
# Inside a Herdr pane, it also reports the sidebar tokens $ctx and $lim.
set -uo pipefail

# A missing field prints "-": rate_limits exists only on Pro/Max plans,
# and only after the first API response.
IFS=$'\t' read -r model ctx five week < <(jq -r '
  def pct: if . == null then "-" else "\(floor)%" end;
  [ .model.display_name // "?",
    (.context_window.used_percentage | pct),
    (.rate_limits.five_hour.used_percentage | pct),
    (.rate_limits.seven_day.used_percentage | pct) ] | @tsv')

printf '%s · ctx %s · 5h %s · 7d %s\n' "$model" "$ctx" "$five" "$week"

if [[ -n ${HERDR_PANE_ID:-} ]]; then
  herdr pane report-metadata "$HERDR_PANE_ID" --source claude-statusline \
    --token "ctx=ctx $ctx" --token "lim=5h $five 7d $week" >/dev/null 2>&1 || true
fi
