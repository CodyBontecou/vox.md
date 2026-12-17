#!/usr/bin/env bash
# Open, or comment on, the single open issue labelled `ci-nightly` when a
# scheduled CI run fails. Runs in GitHub Actions with GH_TOKEN and GH_REPO set
# (the job needs `issues: write`).
#
# Usage: report-nightly-failure.sh <workflow name> <run URL> <needs JSON>
set -euo pipefail

workflow=$1
run_url=$2
results=$3
label=ci-nightly

jobs=$(jq -r 'to_entries[] | select(.value.result != "success" and .value.result != "skipped") | "- `\(.key)`: \(.value.result)"' <<<"$results")
# shellcheck disable=SC2016 # the backticks are Markdown
body=$(printf '**%s** nightly run failed on `%s` (%s).\n\n%s\n\nRun: %s\n' \
  "$workflow" "${GITHUB_SHA:0:12}" "$(date -u +%Y-%m-%d)" "$jobs" "$run_url")

gh label create "$label" --color B60205 \
  --description "Scheduled (nightly) CI failed" >/dev/null 2>&1 || true

number=$(gh issue list --label "$label" --state open --limit 1 --json number --jq '.[0].number // empty')
if [ -n "$number" ]; then
  gh issue comment "$number" --body "$body"
  echo "Commented on #$number"
else
  gh issue create --label "$label" --title "Nightly CI is failing" --body "$body

Close this issue once the nightly runs pass again; the next failure opens a new one."
fi
