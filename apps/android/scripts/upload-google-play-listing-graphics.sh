#!/usr/bin/env bash
# Sync the Play store listing graphics (icon, feature graphic, phone and tablet screenshots) with the
# files under play-console/graphics. Touches no tracks, bundles or text fields.
#
# en-US (the default listing) uses play-console/graphics itself; every other locale uses
# play-console/graphics/locales/<locale>/ (feature graphic and screenshots; the icon is the default
# listing's). PLAY_LISTING_LOCALE=all syncs en-US and every locale folder in one edit.
#
# Idempotent: each image set is compared by SHA-256 (and order) with what Play already serves, and
# only sets that differ are replaced. When nothing differs the edit is discarded and nothing is
# committed, so the release workflow can run this on every release.
#
#   PLAY_ACCESS_TOKEN=... (or PLAY_CONSOLE_KEY_PATH=/path/to/service-account.json) \
#   PLAY_LISTING_LOCALE=all CONFIRM_PLAY_LISTING_GRAPHICS=md.vox.android:all \
#   apps/android/scripts/upload-google-play-listing-graphics.sh
#
# PLAY_LISTING_DRY_RUN=1 reports what would change and validates the edit without committing it.
set -euo pipefail

script_dir=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
graphics=${PLAY_GRAPHICS_ROOT:-"$script_dir/../play-console/graphics"}
key=${PLAY_CONSOLE_KEY_PATH:-}
token=${PLAY_ACCESS_TOKEN:-}
package=${PLAY_PACKAGE_NAME:-md.vox.android}
locale_spec=${PLAY_LISTING_LOCALE:-en-US}
dry_run=${PLAY_LISTING_DRY_RUN:-}
confirmation=${CONFIRM_PLAY_LISTING_GRAPHICS:-}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}

fail() { printf 'Play listing graphics: %s\n' "$*" >&2; exit 1; }

if [[ "$locale_spec" == all ]]; then
  locales=(en-US)
  if [[ -d "$graphics/locales" ]]; then
    while IFS= read -r dir; do locales+=("${dir##*/}"); done \
      < <(find "$graphics/locales" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort)
  fi
else
  locales=("$locale_spec")
fi

root_for() { if [[ $1 == en-US ]]; then printf '%s' "$graphics"; else printf '%s' "$graphics/locales/$1"; fi; }
# imageTypes per locale, in listing order. Only the default listing carries the icon.
types_for() {
  [[ $1 != en-US ]] || printf '%s\n' icon
  printf '%s\n' featureGraphic phoneScreenshots sevenInchScreenshots tenInchScreenshots
}
# imageType → source files, in listing order.
files_for() { # locale type
  local root; root=$(root_for "$1")
  case $2 in
    icon) printf '%s\n' "$root/app-icon-512.png" ;;
    featureGraphic) printf '%s\n' "$root/feature-graphic-1024x500.png" ;;
    phoneScreenshots) find "$root/screenshots/phone" -maxdepth 1 -name '*.png' 2>/dev/null | LC_ALL=C sort ;;
    sevenInchScreenshots) find "$root/screenshots/tablet-7" -maxdepth 1 -name '*.png' 2>/dev/null | LC_ALL=C sort ;;
    tenInchScreenshots) find "$root/screenshots/tablet-10" -maxdepth 1 -name '*.png' 2>/dev/null | LC_ALL=C sort ;;
  esac
}
sha256_of() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'; }

for locale in "${locales[@]}"; do
  [[ $locale == en-US || -d "$(root_for "$locale")" ]] || fail "no graphics folder for $locale"
  while IFS= read -r type; do
    n=0
    while IFS= read -r f; do [[ -s "$f" ]] || fail "missing $f"; n=$((n + 1)); done < <(files_for "$locale" "$type")
    [[ $n -ge 1 && $n -le 8 ]] || fail "$locale $type needs 1–8 images, found $n"
    [[ $type != phoneScreenshots || $n -ge 2 ]] || fail "$locale: Play requires at least 2 phone screenshots"
  done < <(types_for "$locale")
done

[[ -n "$token" || ( -n "$key" && -r "$key" ) ]] \
  || fail 'PLAY_ACCESS_TOKEN or a readable PLAY_CONSOLE_KEY_PATH is required'
[[ -n "$dry_run" || "$confirmation" == "$package:$locale_spec" ]] \
  || fail "set CONFIRM_PLAY_LISTING_GRAPHICS=$package:$locale_spec (or PLAY_LISTING_DRY_RUN=1)"
for command in curl jq openssl; do command -v "$command" >/dev/null || fail "$command is required"; done

base64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
api="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$package"
upload_api="https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$package"
work=$(mktemp -d)
private_key=''
edit_id=''
committed=false
cleanup() {
  [[ -z "$private_key" ]] || rm -f "$private_key"
  if [[ -n "$edit_id" && "$committed" != true && -n "$token" ]]; then
    curl -fsS -X DELETE -H "Authorization: Bearer $token" "$api/edits/$edit_id" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

if [[ -z "$token" ]]; then
  private_key=$(mktemp)
  jq -er .private_key "$key" >"$private_key"
  chmod 600 "$private_key"
  now=$(date +%s)
  header=$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | base64url)
  claims=$(jq -nc --arg iss "$(jq -er .client_email "$key")" --arg aud "$(jq -er .token_uri "$key")" \
    --argjson iat "$now" \
    '{iss:$iss,scope:"https://www.googleapis.com/auth/androidpublisher",aud:$aud,iat:$iat,exp:($iat+1200)}' \
    | base64url)
  signature=$(printf '%s' "$header.$claims" | openssl dgst -sha256 -sign "$private_key" | base64url)
  curl --fail-with-body -sS --max-time 30 -o "$work/token.json" \
    --data-urlencode "assertion=$header.$claims.$signature" \
    --data-urlencode 'grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer' \
    "$(jq -er .token_uri "$key")" || fail "OAuth token exchange failed: $(cat "$work/token.json" 2>/dev/null)"
  token=$(jq -er .access_token "$work/token.json") || fail 'OAuth response omitted access_token'
fi
auth=(-H "Authorization: Bearer $token")

call() { # method url [curl args...] — prints the body; fails with Play's error message
  local method=$1 url=$2; shift 2
  local out="$work/resp.json" http
  http=$(curl -sS --max-time 120 -X "$method" "${auth[@]}" "$@" "$url" -o "$out" -w '%{http_code}') || true
  if [[ ! "$http" =~ ^2 ]]; then
    fail "$method ${url#"$api"} → HTTP $http: $(jq -r '.error.message // .' "$out" 2>/dev/null | head -c 500)"
  fi
  cat "$out"
}

edit_id=$(call POST "$api/edits" -H 'Content-Type: application/json' -d '{}' | jq -er .id)
printf 'Opened edit %s for %s (%s)\n' "$edit_id" "$package" "${locales[*]}"

changed=() # entries: <locale>/<imageType>
for locale in "${locales[@]}"; do
  while IFS= read -r type; do
    local_hashes=$(while IFS= read -r f; do sha256_of "$f"; done < <(files_for "$locale" "$type"))
    remote_hashes=$(call GET "$api/edits/$edit_id/listings/$locale/$type" | jq -r '.images[]?.sha256 // empty')
    if [[ "$local_hashes" == "$remote_hashes" ]]; then
      printf '  %-6s %-22s unchanged\n' "$locale" "$type"
    else
      printf '  %-6s %-22s differs (Play has %s, repo has %s)\n' "$locale" "$type" \
        "$(grep -c . <<<"$remote_hashes" || true)" "$(grep -c . <<<"$local_hashes")"
      changed+=("$locale/$type")
    fi
  done < <(types_for "$locale")
done

{
  echo "### Play listing graphics ($package, $locale_spec)"
  if [[ ${#changed[@]} -eq 0 ]]; then echo 'Already in sync; nothing committed.'
  else echo "Changed sets: ${changed[*]}"; fi
} >>"$summary"

if [[ ${#changed[@]} -eq 0 ]]; then
  printf 'Listing graphics already match the repo; discarding the edit.\n'
  exit 0
fi

if [[ -n "$dry_run" ]]; then
  printf 'Dry run: would replace %s. Discarding the edit.\n' "${changed[*]}"
  echo 'Dry run: nothing committed.' >>"$summary"
  exit 0
fi

for entry in "${changed[@]}"; do
  locale=${entry%%/*} type=${entry#*/}
  call DELETE "$api/edits/$edit_id/listings/$locale/$type" >/dev/null
  while IFS= read -r f; do
    call POST "$upload_api/edits/$edit_id/listings/$locale/$type?uploadType=media" \
      -H 'Content-Type: image/png' --data-binary "@$f" >/dev/null
    printf '  uploaded %-6s %-22s %s\n' "$locale" "$type" "${f#"$graphics/"}"
  done < <(files_for "$locale" "$type")
done

# Play refuses plain validation while the app has rejected or waiting changes ("set
# changesNotSentForReview to true", a parameter only :commit accepts). On that refusal the commit below,
# which Play checks too, decides.
validate_http=$(curl -sS --max-time 120 -X POST "${auth[@]}" -H 'Content-Type: application/json' -d '' \
  "$api/edits/$edit_id:validate" -o "$work/validate.json" -w '%{http_code}') || true
if [[ ! "$validate_http" =~ ^2 ]] && ! jq -e '(.error.message // "") | contains("query parameter changesNotSentForReview")' "$work/validate.json" >/dev/null 2>&1; then
  fail "POST /edits/$edit_id:validate → HTTP $validate_http: $(jq -r '.error.message // .' "$work/validate.json" 2>/dev/null | head -c 500)"
fi
# Never cancel or disturb a submission that is already in review; fail visibly instead and retry
# later with the Android Play Listing workflow.
# While the app has changes Google rejected, or changes waiting in Publishing overview, Play refuses a
# commit that would send for review on its own and says to set changesNotSentForReview=true. That 400
# committed nothing, so commit again once that way; the change then waits in Publishing overview.
commit_http=$(curl -sS --max-time 120 -X POST "${auth[@]}" -H 'Content-Type: application/json' -d '' \
  "$api/edits/$edit_id:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW" -o "$work/commit.json" -w '%{http_code}') || true
if [[ "$commit_http" == 400 ]] && jq -e '(.error.message // "") | contains("query parameter changesNotSentForReview")' "$work/commit.json" >/dev/null 2>&1; then
  echo "::warning::Play can't send the listing graphics for review automatically; committing them as not sent for review. Send them from Play Console > Publishing overview."
  call POST "$api/edits/$edit_id:commit?changesNotSentForReview=true&changesInReviewBehavior=ERROR_IF_IN_REVIEW" \
    -H 'Content-Type: application/json' -d '' >/dev/null
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    printf '> [!WARNING]\n> Listing graphics were committed to Play but **not sent for review**: send them from Play Console > Publishing overview.\n\n' >>"$GITHUB_STEP_SUMMARY"
  fi
elif [[ ! "$commit_http" =~ ^2 ]]; then
  fail "POST /edits/$edit_id:commit → HTTP $commit_http: $(jq -r '.error.message // .' "$work/commit.json" 2>/dev/null | head -c 500)"
fi
committed=true
printf 'Committed. Replaced %s for %s.\n' "${changed[*]}" "$package"
